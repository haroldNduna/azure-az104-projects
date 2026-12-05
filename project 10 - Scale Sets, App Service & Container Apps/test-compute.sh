#!/usr/bin/env bash
# =============================================================================
# Project 10 - tests (run AFTER ./deploy.sh)
#
#  Container App
#   1. Running status                    : Running
#   2. HTTPS page (v1)                   : Azure Container Apps
#   3. Scale settings                    : min 0 / max 3
#   4. Revision mode                     : Multiple
#   5. v2 revision URL (0% traffic)      : Welcome to Azure Container Instances!
#   6. Main URL, v2 at 0%                : 30 x v1 (v2 not exposed yet)
#   7. Traffic split 80/20               : v2 gets roughly 20% (2-12 of 30)
#   8. Cut-over to v2 (100%)             : 30 x v2
#   9. Rollback to v1 (100%)             : 30 x v1
#  VM Scale Set
#  10. Orchestration mode                : Flexible
#  11. Public IPs on the scale set       : 0
#  12. Autoscale                         : min 1 / max 3, 2 rules
#  13. CPU load -> scale OUT             : 2 or more instances
#  14. Load stopped -> scale IN          : 1 instance
#
# Tests 13-14 wait for autoscale, so a full run takes 35-50 minutes.
# Saves everything to test-results.txt (subscription ID masked in the file).
# Safe to re-run: the pre-check puts v1 back on 100% and stops any old CPU load.
# =============================================================================
set -euo pipefail

RG="rg-az104-project10"
APP="ca-az104-p10"
V1="$APP--v1"
V2="$APP--v2"
V2_IMAGE="mcr.microsoft.com/azuredocs/aci-helloworld:latest"
VMSS="vmss-az104-p10"
AUTOSCALE="autoscale-vmss-p10"
T1="Azure Container Apps"                    # page title of v1 (quickstart)
T2="Welcome to Azure Container Instances!"   # page title of v2 (aci-helloworld)

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
[[ "$(az group exists --name "$RG")" == "true" ]] || { echo "Run ./deploy.sh first."; exit 1; }

SUB_ID=$(az account show --query id -o tsv)
exec > >(tee >(sed "s/$SUB_ID/<subscription-id>/g" > test-results.txt)) 2>&1

URL="https://$(az containerapp show -g "$RG" -n "$APP" --query properties.configuration.ingress.fqdn -o tsv)"

title() { curl -s -m 30 "$1" | grep -o '<title>[^<]*' | head -1 | sed 's/<title>//' || true; }
count() {  # count <url> - "v1=N v2=N" from 30 requests
  local a=0 b=0 t i
  for i in $(seq 1 30); do
    t=$(title "$1")
    if [[ "$t" == "$T1" ]]; then a=$((a+1)); elif [[ "$t" == "$T2" ]]; then b=$((b+1)); fi
  done
  echo "v1=$a v2=$b"
}
traffic() {  # traffic <v1 %> <v2 %>
  az containerapp ingress traffic set -g "$RG" -n "$APP" --revision-weight "$V1=$1" "$V2=$2" --output none
  sleep 20   # let the new weights reach the ingress
}
capacity() { az vmss show -g "$RG" -n "$VMSS" --query sku.capacity -o tsv; }
first_vm() { az vmss list-instances -g "$RG" -n "$VMSS" --query "[0].name" -o tsv; }

declare -a RESULTS
PASS=0; TOTAL=0
record() {  # record <name> <expected> <actual> [pass-override 1/0]
  local status="CHECK"; TOTAL=$((TOTAL+1))
  if [[ -n "${4:-}" ]]; then [[ "$4" == "1" ]] && status="PASS"
  elif [[ "$3" == "$2" ]]; then status="PASS"; fi
  [[ "$status" == "PASS" ]] && PASS=$((PASS+1))
  RESULTS+=("$(printf '%-38s %-30s %-30s %s' "$1" "$2" "$3" "$status")")
}

# ----------------------------- Pre-check -------------------------------------
echo "================ PRE-CHECK ================"
if az containerapp revision show -g "$RG" -n "$APP" --revision "$V2" --output none 2>/dev/null; then
  echo ">> $V2 exists from an earlier run - putting v1 back on 100%"
  traffic 100 0
fi
echo ">> Waking v1 (it may be scaled to 0 - the first request is a cold start)..."
for i in $(seq 1 6); do [[ "$(title "$URL")" == "$T1" ]] && break; sleep 10; done
VM=$(first_vm)
az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript \
  --scripts "systemctl stop p10-cpuload 2>/dev/null; true" --output none 2>/dev/null || true
echo "   App URL: $URL"
echo "   Scale set instances now: $(capacity)"

# ----------------------------- Tests 1-4 -------------------------------------
echo ""
echo "================ TESTS 1-4 - Container App v1 ================"
S=$(az containerapp show -g "$RG" -n "$APP" --query properties.runningStatus -o tsv)
echo "   Running status : $S";                record "1 Container App status" "Running" "$S"
T=$(title "$URL"); echo "   GET $URL : ${T:-no title}"
record "2 HTTPS page (v1)" "$T1" "${T:-none}"
SC=$(az containerapp show -g "$RG" -n "$APP" \
      --query "join('/', [to_string(properties.template.scale.minReplicas), to_string(properties.template.scale.maxReplicas)])" -o tsv)
echo "   Min/max replicas : $SC";            record "3 Scale settings (min/max)" "0/3" "$SC"
M=$(az containerapp show -g "$RG" -n "$APP" --query properties.configuration.activeRevisionsMode -o tsv)
echo "   Revision mode : $M";                 record "4 Revision mode" "Multiple" "$M"

# ----------------------------- Tests 5-6 -------------------------------------
echo ""
echo "================ TESTS 5-6 - Deploy v2 with 0% traffic ================"
if az containerapp revision show -g "$RG" -n "$APP" --revision "$V2" --output none 2>/dev/null; then
  az containerapp revision activate -g "$RG" -n "$APP" --revision "$V2" --output none 2>/dev/null || true
  echo ">> $V2 already exists - re-activated it"
else
  echo ">> Creating revision $V2 ($V2_IMAGE)..."
  az containerapp update -g "$RG" -n "$APP" --image "$V2_IMAGE" --revision-suffix v2 --output none
fi
az containerapp revision list -g "$RG" -n "$APP" \
  --query "[?properties.active].{Revision:name, Traffic:properties.trafficWeight, Image:properties.template.containers[0].image}" -o table
V2_URL="https://$(az containerapp revision show -g "$RG" -n "$APP" --revision "$V2" --query properties.fqdn -o tsv)"
T=""
for i in $(seq 1 12); do T=$(title "$V2_URL"); [[ "$T" == "$T2" ]] && break; sleep 10; done
echo "   v2's own revision URL : ${T:-no title}"
record "5 v2 revision URL" "$T2" "${T:-none}"
C=$(count "$URL"); echo "   Main URL, 30 requests : $C"
record "6 Main URL, v2 at 0%" "v1=30 v2=0" "$C"

# ----------------------------- Tests 7-9 -------------------------------------
echo ""
echo "================ TESTS 7-9 - Traffic split, cut-over, rollback ================"
echo ">> Traffic v1 80% / v2 20%"
traffic 80 20
C=$(count "$URL"); echo "   30 requests : $C"
B=$(sed -E 's/.*v2=([0-9]+).*/\1/' <<<"$C")
record "7 Split 80/20" "v2 = 2-12 of 30" "$C" "$(( B >= 2 && B <= 12 ? 1 : 0 ))"
echo ">> Cut-over: v2 100%"
traffic 0 100
C=$(count "$URL"); echo "   30 requests : $C";   record "8 Cut-over to v2" "v1=0 v2=30" "$C"
echo ">> Rollback: v1 100%"
traffic 100 0
C=$(count "$URL"); echo "   30 requests : $C";   record "9 Rollback to v1" "v1=30 v2=0" "$C"
az containerapp ingress traffic show -g "$RG" -n "$APP" -o table

# ----------------------------- Tests 10-12 -----------------------------------
echo ""
echo "================ TESTS 10-12 - Scale set and autoscale settings ================"
O=$(az vmss show -g "$RG" -n "$VMSS" --query orchestrationMode -o tsv)
echo "   Orchestration mode : $O";                   record "10 Orchestration mode" "Flexible" "$O"
P=$(az network public-ip list -g "$RG" --query "length(@)" -o tsv)
echo "   Public IPs in the resource group : $P";     record "11 Public IPs on the scale set" "0" "$P"
A=$(az monitor autoscale show -g "$RG" -n "$AUTOSCALE" \
     --query "join('', [to_string(profiles[0].capacity.minimum), '/', to_string(profiles[0].capacity.maximum), ', ', to_string(length(profiles[0].rules)), ' rules'])" -o tsv)
echo "   Autoscale : $A";                            record "12 Autoscale min/max, rules" "1/3, 2 rules" "$A"
az monitor autoscale rule list -g "$RG" --autoscale-name "$AUTOSCALE" \
  --query "[].{Metric:metricTrigger.metricName, Operator:metricTrigger.operator, Threshold:metricTrigger.threshold, Action:scaleAction.direction, By:scaleAction.value}" -o table

# ----------------------------- Test 13 ---------------------------------------
echo ""
echo "================ TEST 13 - CPU load -> scale OUT ================"
VM=$(first_vm)
echo ">> Starting CPU load on $VM for 20 minutes (Run command, no SSH)..."
az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript \
  --scripts "systemd-run --unit=p10-cpuload --collect timeout 1200 sh -c 'yes > /dev/null & yes > /dev/null; wait' && echo started" \
  --query "value[0].message" -o tsv | grep -o "started" | sed 's/^/   load /' || true
echo ">> Waiting for autoscale (CPU > 50% for 5 min, then a new instance; usually 8-15 min)..."
N=$(capacity)
for i in $(seq 1 25); do
  N=$(capacity); [[ "$N" -ge 2 ]] && break
  echo "   $(date +%H:%M) instances: $N ($i/25)"; sleep 60
done
echo "   $(date +%H:%M) instances: $N"
record "13 CPU load -> scale out" "2 or more" "$N" "$(( N >= 2 ? 1 : 0 ))"
az vmss list-instances -g "$RG" -n "$VMSS" --query "[].{Instance:name, State:provisioningState}" -o table

# ----------------------------- Test 14 ---------------------------------------
echo ""
echo "================ TEST 14 - Load stopped -> scale IN ================"
az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript \
  --scripts "systemctl stop p10-cpuload; echo stopped" --output none
echo ">> Load stopped. Waiting for autoscale (CPU < 20% for 5 min, one instance at a time; 10-25 min)..."
for i in $(seq 1 30); do
  N=$(capacity); [[ "$N" -eq 1 ]] && break
  echo "   $(date +%H:%M) instances: $N ($i/30)"; sleep 60
done
echo "   $(date +%H:%M) instances: $N"
record "14 Load stopped -> scale in" "1" "$N"
echo ""
echo ">> Autoscale history (last hour):"
az monitor activity-log list -g "$RG" --offset 1h \
  --query "[?contains(operationName.value, 'Autoscale') || contains(operationName.value, 'autoscale')].{Time:eventTimestamp, Operation:operationName.localizedValue, Status:status.value}" \
  -o table 2>/dev/null | head -15 || true

# ----------------------------- Summary ---------------------------------------
echo ""
echo "============================================================ SUMMARY ============================================================"
printf '%-38s %-30s %-30s %s\n' "Test" "Expected" "Actual" "Result"
printf '%s\n' "${RESULTS[@]}"
echo ""
echo "Passed $PASS of $TOTAL."
echo "Results saved to test-results.txt (subscription ID masked)."
echo ""
echo "COST: the scale set is charging by the hour - run ./cleanup.sh when your screenshots are done."
