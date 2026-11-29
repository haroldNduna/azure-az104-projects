#!/usr/bin/env bash
# =============================================================================
# Project 08 - Azure DNS tests (run AFTER ./deploy.sh)
#
#   1. Public A      (Azure name server)  : www -> 203.0.113.10
#   2. Public CNAME  (Azure name server)  : app -> www.<zone>
#   3. Public TXT    (Azure name server)  : az104-project08-verification
#   4. Public lookup (normal resolver)    : NXDOMAIN - the domain isn't delegated
#   5. Auto-registration                  : vm-hub -> 10.0.1.4
#   6. BEFORE link   spoke1 -> vm-hub     : NOT RESOLVED (spoke1 isn't linked)
#   7. BEFORE link   spoke1 ping 10.0.1.4 : 0% packet loss (peering works)
#   8. Link spoke1 with auto-registration : vm-spoke1 -> 10.10.1.4 appears
#   9. AFTER link    spoke1 -> vm-hub     : 10.0.1.4
#  10. AFTER link    ping vm-hub by NAME  : 0% packet loss
#  11. hub -> vm-spoke1                   : 10.10.1.4
#  12. Manual CNAME  web -> vm-hub        : 10.0.1.4
#  13. Manual A      db                   : 10.20.1.10
#
# Public tests run nslookup from YOUR machine; private tests run inside the VMs
# with 'az vm run-command' (no SSH, no public IPs). Each VM call takes ~30-60 s.
# Saves everything to test-results.txt (the subscription ID is masked in the file).
# Safe to re-run: the pre-check resets spoke1 to the "before" state.
# =============================================================================
set -euo pipefail

RG="rg-az104-project08"
PUBLIC_ZONE="${PUBLIC_ZONE:-haroldnduna-az104lab.com}"
PRIVATE_ZONE="az104.internal"
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project08)

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
[[ "$(az group exists --name "$RG")" == "true" ]] || { echo "Run ./deploy.sh first."; exit 1; }
command -v nslookup >/dev/null || { echo "nslookup missing - run: sudo apt install -y dnsutils"; exit 1; }

SUB_ID=$(az account show --query id -o tsv)
exec > >(tee >(sed "s/$SUB_ID/<subscription-id>/g" > test-results.txt)) 2>&1

# run_on <vm> <script> - prints only the script's stdout
run_on() {
  az vm run-command invoke -g "$RG" -n "$1" --command-id RunShellScript --scripts "$2" \
    --query "value[0].message" -o tsv 2>/dev/null | sed -n '/^\[stdout\]/,/^\[stderr\]/p' | sed '1d;$d' || true
}
# resolve <vm> <name> - the IP the VM's DNS returns, or NOT RESOLVED
resolve() {
  local out ip
  out=$(run_on "$1" "resolvectl flush-caches; resolvectl query $2 2>&1 || true")
  # shellcheck disable=SC2001
  sed 's/^/     /' <<<"$out" >&2
  ip=$(grep -oE "^$2: [0-9.]+" <<<"$out" | awk '{print $2}' | head -1 || true)
  echo "${ip:-NOT RESOLVED}"
}
# loss <vm> <target> - "N% packet loss" from 3 pings
loss() {
  local l
  l=$(run_on "$1" "ping -c 3 -W 2 $2 2>&1 | grep -oE '[0-9]+% packet loss' || echo 'no reply'")
  echo "${l:-no reply}"
}
auto_ip() {  # auto_ip <record> - IP of an A record in the private zone, or none
  az network private-dns record-set a show -g "$RG" -z "$PRIVATE_ZONE" -n "$1" \
    --query "aRecords[0].ipv4Address" -o tsv 2>/dev/null || echo "none"
}

declare -a RESULTS
PASS=0; TOTAL=0
record() {
  local status="CHECK"; TOTAL=$((TOTAL+1))
  if [[ "$3" == "$2" ]]; then status="PASS"; PASS=$((PASS+1)); fi
  RESULTS+=("$(printf '%-40s %-28s %-28s %s' "$1" "$2" "$3" "$status")")
}

# ----------------------------- Pre-check -------------------------------------
echo "================ PRE-CHECK ================"
for VM in vm-hub vm-spoke1; do
  STATE=$(az vm get-instance-view -g "$RG" -n "$VM" \
    --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus | [0]" -o tsv)
  if [[ "$STATE" != "VM running" ]]; then echo ">> Starting $VM (was: $STATE)"; az vm start -g "$RG" -n "$VM" --output none; fi
done
if az network private-dns link vnet show -g "$RG" -z "$PRIVATE_ZONE" -n link-spoke1 --output none 2>/dev/null; then
  echo ">> Resetting to the BEFORE state: removing link-spoke1 and the manual records..."
  az network private-dns link vnet delete -g "$RG" -z "$PRIVATE_ZONE" -n link-spoke1 --yes --output none
  az network private-dns record-set cname delete -g "$RG" -z "$PRIVATE_ZONE" -n web --yes --output none 2>/dev/null || true
  az network private-dns record-set a delete -g "$RG" -z "$PRIVATE_ZONE" -n db --yes --output none 2>/dev/null || true
  for i in $(seq 1 12); do [[ "$(auto_ip vm-spoke1)" == "none" ]] && break; sleep 10; done
fi
NS=$(az network dns zone show -g "$RG" -n "$PUBLIC_ZONE" --query "nameServers[0]" -o tsv)
echo "   Public zone: $PUBLIC_ZONE   Azure name server: $NS"

# ----------------------------- Tests 1-4 -------------------------------------
echo ""
echo "================ TESTS 1-4 - Public zone ================"
A=$(nslookup "www.$PUBLIC_ZONE" "$NS" 2>&1 | sed -n '/^Name:/,$p' | awk '/^Address/{print $2; exit}' || true)
echo "   www   A     via $NS : ${A:-none}";     record "1 Public A www" "203.0.113.10" "${A:-none}"
C=$(nslookup -type=CNAME "app.$PUBLIC_ZONE" "$NS" 2>&1 | grep -oE 'canonical name = [^ ]+' | sed 's/canonical name = //; s/\.$//' || true)
echo "   app   CNAME via $NS : ${C:-none}";     record "2 Public CNAME app" "www.$PUBLIC_ZONE" "${C:-none}"
T=$(nslookup -type=TXT "$PUBLIC_ZONE" "$NS" 2>&1 | grep -oE 'text = "[^"]+"' | sed 's/text = //; s/"//g' || true)
echo "   @     TXT   via $NS : ${T:-none}";     record "3 Public TXT @" "az104-project08-verification" "${T:-none}"
P=$(nslookup "www.$PUBLIC_ZONE" 2>&1 | grep -oE 'NXDOMAIN|SERVFAIL' | head -1 || true)
echo "   www   A     via your normal resolver : ${P:-resolved}  (not delegated)"
record "4 Public lookup, normal resolver" "NXDOMAIN" "${P:-resolved}"

# ----------------------------- Tests 5-7 -------------------------------------
echo ""
echo "================ TESTS 5-7 - BEFORE linking vnet-spoke1 ================"
IP=$(auto_ip vm-hub); echo "   vm-hub record in $PRIVATE_ZONE : $IP (auto-registered)"
record "5 Auto-registration vm-hub" "10.0.1.4" "$IP"
echo "   vm-spoke1: resolvectl query vm-hub.$PRIVATE_ZONE"
R=$(resolve vm-spoke1 "vm-hub.$PRIVATE_ZONE"); echo "   -> $R"
record "6 BEFORE link: spoke1 -> vm-hub" "NOT RESOLVED" "$R"
L=$(loss vm-spoke1 10.0.1.4); echo "   vm-spoke1: ping 10.0.1.4 -> $L"
record "7 BEFORE link: ping 10.0.1.4 by IP" "0% packet loss" "$L"

# ----------------------------- Test 8 ----------------------------------------
echo ""
echo "================ TEST 8 - Link vnet-spoke1 with auto-registration ================"
az network private-dns link vnet create -g "$RG" -z "$PRIVATE_ZONE" -n link-spoke1 \
  --virtual-network vnet-spoke1 --registration-enabled true --tags "${TAGS[@]}" --output none
echo ">> link-spoke1 created - waiting for vm-spoke1 to register..."
IP="none"
for i in $(seq 1 18); do
  IP=$(auto_ip vm-spoke1); [[ "$IP" == "10.10.1.4" ]] && break
  if (( i == 9 )); then echo "   not registered after 90 s - restarting vm-spoke1 (it registers on boot)"
    az vm restart -g "$RG" -n vm-spoke1 --output none; fi
  sleep 10
done
echo "   vm-spoke1 record in $PRIVATE_ZONE : $IP"
record "8 Auto-registration vm-spoke1" "10.10.1.4" "$IP"

# ----------------------------- Tests 9-11 ------------------------------------
echo ""
echo "================ TESTS 9-11 - AFTER linking vnet-spoke1 ================"
echo "   vm-spoke1: resolvectl query vm-hub.$PRIVATE_ZONE"
R=$(resolve vm-spoke1 "vm-hub.$PRIVATE_ZONE"); echo "   -> $R"
record "9 AFTER link: spoke1 -> vm-hub" "10.0.1.4" "$R"
L=$(loss vm-spoke1 "vm-hub.$PRIVATE_ZONE"); echo "   vm-spoke1: ping vm-hub.$PRIVATE_ZONE -> $L"
record "10 AFTER link: ping vm-hub by name" "0% packet loss" "$L"
echo "   vm-hub: resolvectl query vm-spoke1.$PRIVATE_ZONE"
R=$(resolve vm-hub "vm-spoke1.$PRIVATE_ZONE"); echo "   -> $R"
record "11 hub -> vm-spoke1" "10.10.1.4" "$R"

# ----------------------------- Tests 12-13 -----------------------------------
echo ""
echo "================ TESTS 12-13 - Manual records ================"
az network private-dns record-set cname set-record -g "$RG" -z "$PRIVATE_ZONE" -n web \
  -c "vm-hub.$PRIVATE_ZONE" --output none
if [[ "$(auto_ip db)" == "none" ]]; then
  az network private-dns record-set a add-record -g "$RG" -z "$PRIVATE_ZONE" -n db -a 10.20.1.10 --output none
fi
echo ">> Added web CNAME vm-hub.$PRIVATE_ZONE and db A 10.20.1.10"
sleep 15
echo "   vm-spoke1: resolvectl query web.$PRIVATE_ZONE"
R=$(resolve vm-spoke1 "web.$PRIVATE_ZONE"); echo "   -> $R"
record "12 Manual CNAME web -> vm-hub" "10.0.1.4" "$R"
echo "   vm-spoke1: resolvectl query db.$PRIVATE_ZONE"
R=$(resolve vm-spoke1 "db.$PRIVATE_ZONE"); echo "   -> $R"
record "13 Manual A db" "10.20.1.10" "$R"

echo ""
echo ">> Private zone records now:"
az network private-dns record-set list -g "$RG" -z "$PRIVATE_ZONE" \
  --query "[?name!='@'].{Name:name, Type:type, AutoRegistered:isAutoRegistered}" -o table \
  | sed 's|Microsoft.Network/privateDnsZones/||'
echo ""
echo ">> Private zone links now:"
az network private-dns link vnet list -g "$RG" -z "$PRIVATE_ZONE" \
  --query "[].{Link:name, AutoRegistration:registrationEnabled, State:virtualNetworkLinkState}" -o table

# ----------------------------- Summary ---------------------------------------
echo ""
echo "============================================================ SUMMARY ============================================================"
printf '%-40s %-28s %-28s %s\n' "Test" "Expected" "Actual" "Result"
printf '%s\n' "${RESULTS[@]}"
echo ""
echo "Passed $PASS of $TOTAL."
echo "Results saved to test-results.txt (subscription ID masked)."
echo ""
echo "COST: The VMs are charging by the hour - run ./cleanup.sh when your screenshots are done."
