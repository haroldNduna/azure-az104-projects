#!/usr/bin/env bash
# =============================================================================
# Project 14 - Application Gateway + WAF tests (run AFTER ./deploy.sh)
#
#   1. Backend health        : both servers Healthy
#   2. GET /                 : default target  -> vm-images
#   3. GET /images/          : path rule       -> vm-images
#   4. GET /api/             : path rule       -> vm-api
#   5. Normal request        : 200 (allowed)
#   6. SQL injection         : 403 (managed rules)
#   7. Cross-site scripting  : 403 (managed rules)
#   8. User-Agent BadBot     : 403 (custom rule BlockBadBot)
#   9. User-Agent GoodBrowser: 200 (custom rule only blocks the bad bot)
#  10. Detection mode        : SQL injection gets through (200) - logged, not blocked
#  11. Back to Prevention    : SQL injection blocked again (403)
#
# Runs curl from YOUR machine against the gateway's public IP.
# Saves everything to test-results.txt (the public IP is masked in the file).
# =============================================================================
set -euo pipefail

RG="rg-az104-project14"
AGW="agw-p14"
POLICY="wafp-p14"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
[[ "$(az group exists --name "$RG")" == "true" ]] || { echo "Run ./deploy.sh first."; exit 1; }

IP=$(az network public-ip show -g "$RG" -n pip-appgw --query ipAddress -o tsv)
MASK="x.x.x.$(cut -d. -f4 <<<"$IP")"
exec > >(tee >(sed "s/$IP/$MASK/g" > test-results.txt)) 2>&1

SQLI="/api/?id=1%27%20OR%20%271%27%3D%271"         # ?id=1' OR '1'='1
XSS="/images/?q=%3Cscript%3Ealert(1)%3C/script%3E"  # ?q=<script>alert(1)</script>

code()   { curl -s -o /dev/null -m 10 -w "%{http_code}" "$@" || echo "000"; }
server() { curl -s -m 10 "http://$IP$1" | grep -oE 'Served by: [a-z0-9-]+' | sed 's/Served by: //' || true; }
set_mode() {
  az network application-gateway waf-policy policy-setting update -g "$RG" --policy-name "$POLICY" \
    --mode "$1" --state Enabled --request-body-check true --output none
}
wait_for() {  # wait_for <expected code> <path> - policy changes take a minute or two to apply
  local i c
  for i in $(seq 1 18); do
    c=$(code "http://$IP$2"); [[ "$c" == "$1" ]] && { echo "$c"; return 0; }
    sleep 10
  done
  echo "$c"
}

declare -a RESULTS
PASS=0; TOTAL=0
record() {
  local status="CHECK"; TOTAL=$((TOTAL+1))
  if [[ "$3" == "$2" ]]; then status="PASS"; PASS=$((PASS+1)); fi
  RESULTS+=("$(printf '%-40s %-12s %-12s %s' "$1" "$2" "$3" "$status")")
}

# ----------------------------- Pre-check -------------------------------------
echo "================ PRE-CHECK ================"
for VM in vm-images vm-api; do
  STATE=$(az vm get-instance-view -g "$RG" -n "$VM" \
    --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus | [0]" -o tsv)
  if [[ "$STATE" != "VM running" ]]; then echo ">> Starting $VM (was: $STATE)"; az vm start -g "$RG" -n "$VM" --output none; fi
done
echo ">> Making sure the WAF is in Prevention mode..."
set_mode Prevention
echo "   Gateway public IP: $IP"

# ----------------------------- Test 1 ----------------------------------------
echo ""
echo "================ TEST 1 - Backend health ================"
for i in $(seq 1 12); do
  HEALTH=$(az network application-gateway show-backend-health -g "$RG" -n "$AGW" \
    --query "backendAddressPools[].backendHttpSettingsCollection[].servers[].[address, health]" -o tsv | sort -u)
  HEALTHY=$(grep -c "Healthy$" <<<"$HEALTH" || true)
  [[ "$HEALTHY" -ge 2 ]] && break
  echo "   waiting for backends to become Healthy ($i/12)..."; sleep 15
done
# shellcheck disable=SC2001
sed 's/^/   /' <<<"$HEALTH"
record "1 Backend health (healthy servers)" "2" "$HEALTHY"

# ----------------------------- Tests 2-4 -------------------------------------
echo ""
echo "================ TESTS 2-4 - Path-based routing ================"
for T in "2|/|vm-images" "3|/images/|vm-images" "4|/api/|vm-api"; do
  IFS='|' read -r N P EXP <<<"$T"
  S=$(server "$P"); echo "   GET $P  ->  Served by: ${S:-?}"
  record "$N GET $P" "$EXP" "${S:-none}"
done

# ----------------------------- Tests 5-9 -------------------------------------
echo ""
echo "================ TESTS 5-9 - WAF (Prevention mode) ================"
C=$(code "http://$IP/api/");                          echo "   Normal request          : $C"; record "5 Normal request" "200" "$C"
C=$(code "http://$IP$SQLI");                          echo "   SQL injection           : $C"; record "6 SQL injection" "403" "$C"
C=$(code "http://$IP$XSS");                           echo "   Cross-site scripting    : $C"; record "7 XSS" "403" "$C"
C=$(code -A "BadBot/1.0" "http://$IP/");              echo "   User-Agent BadBot       : $C"; record "8 User-Agent BadBot" "403" "$C"
C=$(code -A "GoodBrowser/1.0" "http://$IP/");         echo "   User-Agent GoodBrowser  : $C"; record "9 User-Agent GoodBrowser" "200" "$C"

# ----------------------------- Tests 10-11 -----------------------------------
echo ""
echo "================ TEST 10 - Detection mode (log only) ================"
echo ">> Switching $POLICY to Detection (takes 1-3 minutes to apply)..."
set_mode Detection
C=$(wait_for 200 "$SQLI"); echo "   SQL injection in Detection mode: $C  (let through - only logged)"
record "10 SQLi in Detection mode" "200" "$C"

echo ""
echo "================ TEST 11 - Back to Prevention ================"
echo ">> Switching $POLICY back to Prevention..."
set_mode Prevention
C=$(wait_for 403 "$SQLI"); echo "   SQL injection in Prevention mode: $C  (blocked)"
record "11 SQLi back in Prevention mode" "403" "$C"

# ----------------------------- Summary ---------------------------------------
echo ""
echo "======================================== SUMMARY ========================================"
printf '%-40s %-12s %-12s %s\n' "Test" "Expected" "Actual" "Result"
printf '%s\n' "${RESULTS[@]}"
echo ""
echo "Passed $PASS of $TOTAL.  WAF mode is back on: $(az network application-gateway waf-policy show -g "$RG" -n "$POLICY" --query policySettings.mode -o tsv)"
echo "Results saved to test-results.txt (public IP masked)."
echo ""
echo "COST: The Application Gateway is charging by the hour - run ./cleanup.sh when your screenshots are done."
