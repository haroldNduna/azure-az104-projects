#!/usr/bin/env bash
# Single-quoted commands are meant to expand INSIDE the VMs, not here.
# shellcheck disable=SC2016,SC2001
# =============================================================================
# Project 07 - Hub-spoke tests (run AFTER ./deploy.sh)
#
#  BEFORE routing (route tables not attached, NIC IP forwarding off):
#   1. spoke1 -> hub router      : WORKS   (peering)
#   2. spoke1 -> spoke2          : FAILS   (peering is not transitive)
#   3. Next hop spoke1 -> spoke2 : None    (system route drops private traffic)
#  Then: attach rt-spoke1 / rt-spoke2, enable IP forwarding on vm-router's NIC
#  AFTER routing:
#   4. spoke1 -> spoke2          : WORKS
#   5. First hop (TTL=1 ping)    : 'Time to live exceeded' from 10.0.1.4
#   6. Effective routes + Next hop: User route -> VirtualAppliance 10.0.1.4
#   7. NIC IP forwarding OFF      : FAILS again, then ON -> WORKS
#
# Uses 'az vm run-command' - no SSH or public IPs. Saves test-results.txt.
# =============================================================================
set -euo pipefail

RG="rg-az104-project07"
HUB_IP="10.0.1.4"; S1_IP="10.10.1.4"; S2_IP="10.20.1.4"

exec > >(tee test-results.txt) 2>&1

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
[[ "$(az group exists --name "$RG")" == "true" ]] || { echo "Run ./deploy.sh first."; exit 1; }

run_on() {  # run_on <vm> <script> -> [stdout]
  local out
  if ! out=$(az vm run-command invoke -g "$RG" -n "$1" --command-id RunShellScript \
      --scripts "$2" --query "value[0].message" -o tsv 2>&1); then echo "RUNCOMMAND_FAILED"; return 0; fi
  sed -n '/\[stdout\]/,/\[stderr\]/p' <<<"$out" | sed '/\[stdout\]/d;/\[stderr\]/d'
}
ping_from() {  # ping_from <vm> <ip> -> prints "<loss>%"
  run_on "$1" "ping -c 3 -W 2 $2 | grep -oE '[0-9]+% packet loss' || echo '100% packet loss'" \
    | grep -oE '^[0-9]+%' | head -1
}
next_hop() {  # prints "<type> <ip>"
  az network watcher show-next-hop -g "$RG" --vm vm-spoke1 \
    --source-ip "$S1_IP" --dest-ip "$S2_IP" --query "[nextHopType, nextHopIpAddress || '-']" -o tsv | tr '\n' ' '
}

declare -a RESULTS
PASS=0; TOTAL=0
record() {
  local status="CHECK"; TOTAL=$((TOTAL+1))
  if [[ "$3" == "$2" ]]; then status="PASS"; PASS=$((PASS+1)); fi
  RESULTS+=("$(printf '%-48s %-20s %-20s %s' "$1" "$2" "$3" "$status")")
}

ROUTER_NIC=$(az vm show -g "$RG" -n vm-router --query "networkProfile.networkInterfaces[0].id" -o tsv)
S1_NIC=$(az vm show -g "$RG" -n vm-spoke1 --query "networkProfile.networkInterfaces[0].id" -o tsv)
set_forwarding() { az network nic update --ids "$ROUTER_NIC" --ip-forwarding "$1" --output none; }
attach_rt()  { az network vnet subnet update -g "$RG" --vnet-name "vnet-spoke$1" -n snet-workload --route-table "rt-spoke$1" --output none; }
detach_rt()  { az network vnet subnet update -g "$RG" --vnet-name "vnet-spoke$1" -n snet-workload --remove routeTable --output none 2>/dev/null || true; }

# ----------------------------- Pre-check -------------------------------------
echo "================ PRE-CHECK ================"
for VM in vm-router vm-spoke1 vm-spoke2; do
  STATE=$(az vm get-instance-view -g "$RG" -n "$VM" \
    --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus | [0]" -o tsv)
  if [[ "$STATE" != "VM running" ]]; then echo ">> Starting $VM (was: $STATE)"; az vm start -g "$RG" -n "$VM" --output none; fi
done
echo ">> Resetting to the 'before' state (route tables detached, NIC IP forwarding off)..."
detach_rt 1; detach_rt 2; set_forwarding false
OSFWD=$(run_on vm-router "sysctl -n net.ipv4.ip_forward" | tr -d '[:space:]')
if [[ "$OSFWD" != "1" ]]; then
  echo "   OS forwarding on vm-router was '$OSFWD' - enabling it (cloud-init should have done this)"
  run_on vm-router 'echo "net.ipv4.ip_forward = 1" > /etc/sysctl.d/99-ip-forward.conf && sysctl --system >/dev/null && sysctl -n net.ipv4.ip_forward' >/dev/null
fi
echo "   vm-router OS forwarding (net.ipv4.ip_forward): $(run_on vm-router 'sysctl -n net.ipv4.ip_forward' | tr -d '[:space:]')"
sleep 30

# ----------------------------- BEFORE ----------------------------------------
echo ""
echo "================ TEST 1 - spoke1 -> hub router (peering) ================"
L=$(ping_from vm-spoke1 "$HUB_IP"); echo "   vm-spoke1 ping $HUB_IP: ${L:-?} packet loss"
record "1 spoke1 -> hub (peering)" "0%" "${L:-ERROR}"

echo ""
echo "================ TEST 2 - spoke1 -> spoke2 (non-transitive) ================"
L=$(ping_from vm-spoke1 "$S2_IP"); echo "   vm-spoke1 ping $S2_IP: ${L:-?} packet loss"
record "2 spoke1 -> spoke2, no routing" "100%" "${L:-ERROR}"

echo ""
echo "================ TEST 3 - Next hop spoke1 -> spoke2 ================"
NH=$(next_hop); echo "   Next hop: $NH"
record "3 Next hop before routing" "None" "$(awk '{print $1}' <<<"$NH")"

# ----------------------------- Route through the hub -------------------------
echo ""
echo "================ ROUTING THROUGH THE HUB ================"
attach_rt 1; attach_rt 2
echo "   + rt-spoke1 attached to vnet-spoke1/snet-workload"
echo "   + rt-spoke2 attached to vnet-spoke2/snet-workload"
set_forwarding true
echo "   + IP forwarding enabled on vm-router's NIC: $(az network nic show --ids "$ROUTER_NIC" --query enableIPForwarding -o tsv)"
echo "   waiting 60 s for the changes to apply..."
sleep 60

# ----------------------------- AFTER -----------------------------------------
echo ""
echo "================ TEST 4 - spoke1 -> spoke2 via the hub ================"
L=$(ping_from vm-spoke1 "$S2_IP"); echo "   vm-spoke1 ping $S2_IP: ${L:-?} packet loss"
record "4 spoke1 -> spoke2 via hub" "0%" "${L:-ERROR}"

echo ""
echo "================ TEST 5 - First hop (path through the hub) ================"
# A ping with TTL=1 is discarded by the FIRST router it reaches, which replies
# "Time to live exceeded" from its own IP - so the reply shows who that router is.
TTL=$(run_on vm-spoke1 "ping -c 1 -t 1 -W 2 $S2_IP 2>&1 | grep -iE 'from|exceeded' | head -2")
sed 's/^/   /' <<<"$TTL"
if grep -qE "From $HUB_IP .*(exceeded|Time to live)" <<<"$TTL"; then T5="$HUB_IP"; else
  # Fallback: tracepath
  TP=$(run_on vm-spoke1 "tracepath -n -m 5 $S2_IP 2>&1 | head -8")
  sed 's/^/   /' <<<"$TP"
  if grep -qE "^ *1\??: +$HUB_IP" <<<"$TP"; then T5="$HUB_IP"; else T5="other"; fi
fi
record "5 First hop spoke1 -> spoke2" "$HUB_IP" "$T5"

echo ""
echo "================ TEST 6 - Effective routes + Next hop ================"
echo "   Effective routes on vm-spoke1's NIC:"
az network nic show-effective-route-table --ids "$S1_NIC" \
  --query "value[].{Source:source, State:state, Prefix:addressPrefix[0], NextHop:nextHopType, NextHopIP:nextHopIpAddress[0]}" \
  -o table 2>/dev/null | sed 's/^/   /' || echo "   (not available - check the portal)"
NH=$(next_hop); echo "   Next hop now: $NH"
record "6 Next hop after routing" "VirtualAppliance" "$(awk '{print $1}' <<<"$NH")"

echo ""
echo "================ TEST 7 - IP forwarding OFF then ON ================"
set_forwarding false; echo "   IP forwarding OFF on vm-router's NIC - waiting 60 s..."; sleep 60
L=$(ping_from vm-spoke1 "$S2_IP"); echo "   forwarding OFF: ${L:-?} packet loss"
record "7a Forwarding OFF -> spoke1 -> spoke2" "100%" "${L:-ERROR}"
set_forwarding true;  echo "   IP forwarding ON again - waiting 60 s...";  sleep 60
L=$(ping_from vm-spoke1 "$S2_IP"); echo "   forwarding ON:  ${L:-?} packet loss"
record "7b Forwarding ON -> spoke1 -> spoke2" "0%" "${L:-ERROR}"

# ----------------------------- Summary ---------------------------------------
echo ""
echo "============================== SUMMARY =============================="
printf '%-48s %-20s %-20s %s\n' "Test" "Expected" "Actual" "Result"
printf '%s\n' "${RESULTS[@]}"
echo "Passed: $PASS / $TOTAL"
echo ""
echo "Results saved to test-results.txt. Routing is left ON (route tables attached, forwarding on)."
echo "Next: ./bastion.sh create  (Test 8 in the portal), then ./bastion.sh delete"
