#!/usr/bin/env bash
# =============================================================================
# Project 10 - Scale Sets, App Service & Container Apps
# Primary deployment method: Azure CLI (Bash)
#
# Builds the "BEFORE" state (region East US 2, ALL in rg-az104-project10):
#   - resource providers Microsoft.App and Microsoft.Insights (registered if needed)
#   - nsg-p10 + vnet-p10 10.30.0.0/16 / snet-vmss 10.30.1.0/24
#   - Container Apps environment cae-az104-p10 (Consumption, NO log destination = free)
#   - Container App ca-az104-p10: quickstart image as revision v1, public HTTPS ingress,
#       min 0 / max 3 replicas, HTTP scale rule (10 concurrent requests),
#       MULTIPLE revision mode, traffic pinned to v1
#   - VM Scale Set vmss-az104-p10: Flexible, Ubuntu 24.04, 1 instance,
#       NO public IP, NO load balancer
#   - Autoscale autoscale-vmss-p10: min 1 / max 3 / default 1,
#       +1 when CPU > 50% for 5 min, -1 when CPU < 20% for 5 min
# test-compute.sh then deploys v2, splits traffic and drives autoscale.
#
# No App Service: this subscription has 0 App Service quota (P0v3 and S1), so the
# blue/green lesson uses Container App revisions instead.
#
# COST: Container App inside the monthly free grant ($0).
#       VM Scale Set ~$0.10/hour PER INSTANCE (1-3) FROM THE MOMENT IT EXISTS.
#       Run ./test-compute.sh straight after, then ./cleanup.sh.
#
# Overrides:  VM_SIZE=Standard_D2als_v6 ./deploy.sh
# Safe to re-run: existing resources are reused.
# =============================================================================
set -euo pipefail

RG="rg-az104-project10"
LOCATION="eastus2"
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project10)
ENV_NAME="cae-az104-p10"
APP="ca-az104-p10"
V1_IMAGE="mcr.microsoft.com/k8se/quickstart:latest"
VMSS="vmss-az104-p10"
AUTOSCALE="autoscale-vmss-p10"

# size[:zone] - tried in order until one works (quota / regional availability)
if [[ -n "${VM_SIZE:-}" ]]; then SIZE_CANDIDATES=("$VM_SIZE"); else
  SIZE_CANDIDATES=(Standard_D2s_v3 Standard_D2als_v6 Standard_D2als_v6:1); fi

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

show_error() {
  local found
  found=$(grep -oE '"code": ?"[A-Za-z]+"|"message": ?"[^"]{0,300}|Message: .{0,300}|ERROR: .{0,300}' "$1" \
    | grep -v 'DeploymentFailed\|At least one resource deployment' | sort -u | head -8 || true)
  # shellcheck disable=SC2001
  if [[ -n "$found" ]]; then sed 's/^/     /' <<<"$found"; else tail -n 10 "$1" | sed 's/^/     /'; fi
}

# ----------------------------- Pre-flight ------------------------------------
echo ">> Checking your Azure login..."
if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
echo "   Using subscription: $(az account show --query name --output tsv)"
USED=$(az vm list-usage -l "$LOCATION" --query "[?name.value=='cores'].currentValue | [0]" -o tsv)
LIMIT=$(az vm list-usage -l "$LOCATION" --query "[?name.value=='cores'].limit | [0]" -o tsv)
echo "   Regional vCPUs in $LOCATION: $USED used of $LIMIT (autoscale can use up to 6)"
az extension add --name containerapp --upgrade --yes --only-show-errors --output none

# ----------------------------- 1. Resource group -----------------------------
echo ">> [1/7] Resource group $RG"
az group create --name "$RG" --location "$LOCATION" --tags "${TAGS[@]}" --output none

# ----------------------------- 2. Resource providers -------------------------
echo ">> [2/7] Resource providers (free - a subscription must be registered before first use)"
for NS in Microsoft.App Microsoft.Insights; do
  if [[ "$(az provider show --namespace "$NS" --query registrationState -o tsv)" != "Registered" ]]; then
    az provider register --namespace "$NS" --output none
    for i in $(seq 1 30); do
      [[ "$(az provider show --namespace "$NS" --query registrationState -o tsv)" == "Registered" ]] && break
      echo "   waiting for $NS to register ($i/30)..."; sleep 10
    done
  fi
  echo "   + $NS: $(az provider show --namespace "$NS" --query registrationState -o tsv)"
done

# ----------------------------- 3. Network ------------------------------------
echo ">> [3/7] nsg-p10 and vnet-p10 / snet-vmss"
az network nsg create -g "$RG" -n nsg-p10 -l "$LOCATION" --tags "${TAGS[@]}" --output none
az network vnet create -g "$RG" -n vnet-p10 -l "$LOCATION" --address-prefixes 10.30.0.0/16 \
  --subnet-name snet-vmss --subnet-prefixes 10.30.1.0/24 --network-security-group nsg-p10 \
  --tags "${TAGS[@]}" --output none
echo "   + vnet-p10 10.30.0.0/16 -> snet-vmss 10.30.1.0/24 (nsg-p10, default rules)"

# ----------------------------- 4. Container Apps environment -----------------
echo ">> [4/7] Container Apps environment $ENV_NAME (Consumption, no logs) - 2-4 minutes"
if ! az containerapp env show -g "$RG" -n "$ENV_NAME" --output none 2>/dev/null; then
  az containerapp env create -g "$RG" -n "$ENV_NAME" -l "$LOCATION" \
    --logs-destination none --tags "${TAGS[@]}" --output none
fi
echo "   + $ENV_NAME (no Log Analytics workspace = no ingestion cost)"

# ----------------------------- 5. Container App v1 ---------------------------
echo ">> [5/7] Container App $APP - revision v1 (quickstart image)"
if ! az containerapp show -g "$RG" -n "$APP" --output none 2>/dev/null; then
  az containerapp create -g "$RG" -n "$APP" --environment "$ENV_NAME" \
    --image "$V1_IMAGE" --target-port 80 --ingress external \
    --min-replicas 0 --max-replicas 3 \
    --scale-rule-name http-rule --scale-rule-type http --scale-rule-http-concurrency 10 \
    --revisions-mode multiple --revision-suffix v1 \
    --tags "${TAGS[@]}" --output none
fi
# Pin traffic to the NAMED revision v1, so a new revision gets 0% until we move it
# (with the default "latest revision" traffic, v2 would take 100% the moment it exists)
az containerapp ingress traffic set -g "$RG" -n "$APP" --revision-weight "$APP--v1=100" --output none
echo "   + min 0 / max 3 replicas, HTTP rule 10 concurrent requests, Multiple revision mode"
echo "   + traffic pinned: $APP--v1 = 100%"

# ----------------------------- 6. VM Scale Set -------------------------------
echo ">> [6/7] $VMSS (Flexible, 1 instance, no public IP, no load balancer) - COST: CHARGING STARTS NOW"
if ! az vmss show -g "$RG" -n "$VMSS" --output none 2>/dev/null; then
  CREATED=no
  for cand in "${SIZE_CANDIDATES[@]}"; do
    size=${cand%%:*}; zone=""; [[ "$cand" == *:* ]] && zone=${cand##*:}
    extra=(); [[ -n "$zone" ]] && extra+=(--zones "$zone")
    echo "   creating $VMSS ($size${zone:+, zone $zone})..."
    if az vmss create -g "$RG" -n "$VMSS" -l "$LOCATION" \
        --orchestration-mode Flexible --platform-fault-domain-count 1 \
        --image Ubuntu2404 --vm-sku "$size" "${extra[@]}" --instance-count 1 \
        --security-type TrustedLaunch --enable-secure-boot true --enable-vtpm true \
        --vnet-name vnet-p10 --subnet snet-vmss \
        --lb "" \
        --admin-username azureuser --generate-ssh-keys \
        --storage-sku StandardSSD_LRS --upgrade-policy-mode Manual \
        --tags "${TAGS[@]}" --output none > "$WORKDIR/vmss.log" 2>&1; then
      CREATED=yes; echo "   + $VMSS ($size)"; break
    fi
    if grep -qiE "SkuNotAvailable|QuotaExceeded|OperationNotAllowed|exceeding approved|not available|Zonal" "$WORKDIR/vmss.log"; then
      echo "     $cand not available / over quota - trying the next option"; continue
    fi
    echo "   x $VMSS failed:"; show_error "$WORKDIR/vmss.log"; exit 1
  done
  [[ "$CREATED" == yes ]] || { echo "   x nothing worked (${SIZE_CANDIDATES[*]})"; show_error "$WORKDIR/vmss.log"; exit 1; }
fi

# ----------------------------- 7. Autoscale ----------------------------------
echo ">> [7/7] Autoscale $AUTOSCALE (min 1 / max 3 / default 1)"
if ! az monitor autoscale show -g "$RG" -n "$AUTOSCALE" --output none 2>/dev/null; then
  az monitor autoscale create -g "$RG" --resource "$VMSS" \
    --resource-type Microsoft.Compute/virtualMachineScaleSets \
    --name "$AUTOSCALE" --min-count 1 --max-count 3 --count 1 --output none
  az monitor autoscale rule create -g "$RG" --autoscale-name "$AUTOSCALE" \
    --condition "Percentage CPU > 50 avg 5m" --scale out 1 --cooldown 5 --output none
  az monitor autoscale rule create -g "$RG" --autoscale-name "$AUTOSCALE" \
    --condition "Percentage CPU < 20 avg 5m" --scale in 1 --cooldown 5 --output none
fi
echo "   + scale OUT +1 when CPU > 50% (5 min)   scale IN -1 when CPU < 20% (5 min)   cooldown 5 min"

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================== VERIFICATION ========================"
echo ">> Container App:"
az containerapp show -g "$RG" -n "$APP" \
  --query "{App:name, State:properties.runningStatus, RevisionMode:properties.configuration.activeRevisionsMode, MinReplicas:properties.template.scale.minReplicas, MaxReplicas:properties.template.scale.maxReplicas, Url:properties.configuration.ingress.fqdn}" -o table
echo ""
echo ">> Revisions and traffic:"
az containerapp revision list -g "$RG" -n "$APP" \
  --query "[].{Revision:name, Active:properties.active, Traffic:properties.trafficWeight, Replicas:properties.replicas, Image:properties.template.containers[0].image}" -o table
echo ""
echo ">> Scale set (no public IP, no load balancer):"
az vmss show -g "$RG" -n "$VMSS" \
  --query "{ScaleSet:name, Mode:orchestrationMode, Size:sku.name, Capacity:sku.capacity}" -o table
PIPS=$(az network public-ip list -g "$RG" --query "length(@)" -o tsv)
LBS=$(az network lb list -g "$RG" --query "length(@)" -o tsv)
echo "   Public IPs in $RG: $PIPS   Load balancers in $RG: $LBS"
echo ""
echo ">> Autoscale:"
az monitor autoscale show -g "$RG" -n "$AUTOSCALE" \
  --query "{Setting:name, Enabled:enabled, Min:profiles[0].capacity.minimum, Max:profiles[0].capacity.maximum, Default:profiles[0].capacity.default}" -o table
az monitor autoscale rule list -g "$RG" --autoscale-name "$AUTOSCALE" \
  --query "[].{Metric:metricTrigger.metricName, Operator:metricTrigger.operator, Threshold:metricTrigger.threshold, Window:metricTrigger.timeWindow, Action:scaleAction.direction, By:scaleAction.value, Cooldown:scaleAction.cooldown}" -o table
echo ""
echo "Next:"
echo "  ./test-compute.sh   - v2 revision, traffic split, cut-over/rollback, autoscale out and in (~45 min)"
echo "  ./cleanup.sh        - delete everything AS SOON AS the screenshots are done"
