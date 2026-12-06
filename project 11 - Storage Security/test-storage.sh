#!/usr/bin/env bash
# =============================================================================
# Project 11 - Storage Security tests (run AFTER ./deploy.sh)
#
#   1. HTTPS only                         : true
#   2. Minimum TLS                        : TLS1_2
#   3. Anonymous blob access allowed      : false
#   4. Entra authorization by default     : true
#   5. Container documents public access  : private
#   6. Blobs in documents                 : 3
#   7. Lifecycle rule (Cool/Archive/Del)  : 30/90/365
#   8. Tiers after manual change          : Hot/Cool/Archive
#   9. Download an Archive blob           : BlobArchived (offline)
#  10. User delegation SAS (read)         : 200
#  11. Tampered SAS signature             : 403
#  12. Write with the read-only SAS       : 403
#  13. Revoke user delegation keys        : 403 on the old SAS
#  14. File share share-p11 files         : 1
#  15. Private endpoint connection        : Approved
#  16. Private DNS A record               : 10.40.1.x
#  17. Public network access disabled     : data access from here blocked
#  18. VM resolves the file endpoint      : private IP (10.40.1.x)
#  19. VM reaches SMB 445                 : open
#
# SAS signatures and the subscription ID are masked on screen AND in test-results.txt.
# Safe to re-run: the pre-check re-enables public access for Tests 5-14.
# =============================================================================
set -euo pipefail

RG="rg-az104-project11"
CONTAINER="documents"
SHARE="share-p11"
PE="pe-stp11-file"
DNS_ZONE="privatelink.file.core.windows.net"
VM="vm-p11"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
[[ "$(az group exists --name "$RG")" == "true" ]] || { echo "Run ./deploy.sh first."; exit 1; }
SA=$(az storage account list -g "$RG" --query "[0].name" -o tsv)
[[ -n "$SA" ]] || { echo "No storage account in $RG - run ./deploy.sh first."; exit 1; }
SUB_ID=$(az account show --query id -o tsv)

# mask SAS signatures and the subscription ID everywhere
exec > >(sed -u -e "s/$SUB_ID/<subscription-id>/g" -e 's/sig=[^&" ]*/sig=<masked>/g' | tee test-results.txt) 2>&1
MASK_PID=$!
# on exit, wait for the masking pipe to finish printing so the prompt comes back AFTER the summary
trap 'exec 1>&- 2>&-; wait "$MASK_PID" 2>/dev/null || sleep 2' EXIT

declare -a RESULTS
PASS=0; TOTAL=0
record() {  # record <name> <expected> <actual> [pass-override 1/0]
  local status="CHECK"; TOTAL=$((TOTAL+1))
  if [[ -n "${4:-}" ]]; then [[ "$4" == "1" ]] && status="PASS"
  elif [[ "$3" == "$2" ]]; then status="PASS"; fi
  [[ "$status" == "PASS" ]] && PASS=$((PASS+1))
  RESULTS+=("$(printf '%-38s %-26s %-26s %s' "$1" "$2" "$3" "$status")")
}
code() { curl -s -o /dev/null -m 20 -w "%{http_code}" "$@" || echo "000"; }
prop() { az storage account show -g "$RG" -n "$SA" --query "$1" -o tsv; }
run_on() {
  az vm run-command invoke -g "$RG" -n "$VM" --command-id RunShellScript --scripts "$1" \
    --query "value[0].message" -o tsv 2>/dev/null | sed -n '/^\[stdout\]/,/^\[stderr\]/p' | sed '1d;$d' || true
}

# ----------------------------- Pre-check -------------------------------------
echo "================ PRE-CHECK ================"
if [[ "$(prop publicNetworkAccess)" != "Enabled" ]]; then
  echo ">> Public network access is off (earlier run) - enabling it for Tests 5-14..."
  az storage account update -g "$RG" -n "$SA" --public-network-access Enabled --output none
  sleep 60
fi
echo "   Storage account: $SA"
VMSTATE=$(az vm get-instance-view -g "$RG" -n "$VM" \
  --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus | [0]" -o tsv)
if [[ "$VMSTATE" != "VM running" ]]; then echo ">> Starting $VM (was: $VMSTATE)"; az vm start -g "$RG" -n "$VM" --output none; fi

# ----------------------------- Tests 1-4 -------------------------------------
echo ""
echo "================ TESTS 1-4 - Account security settings ================"
V=$(prop enableHttpsTrafficOnly);        echo "   HTTPS only                 : $V"; record "1 HTTPS only" "true" "$V"
V=$(prop minimumTlsVersion);             echo "   Minimum TLS                : $V"; record "2 Minimum TLS" "TLS1_2" "$V"
V=$(prop allowBlobPublicAccess);         echo "   Anonymous blob access      : $V"; record "3 Anonymous blob access" "false" "$V"
V=$(prop defaultToOAuthAuthentication);  echo "   Entra auth by default      : $V"; record "4 Entra auth by default" "true" "$V"

# ----------------------------- Tests 5-9 -------------------------------------
echo ""
echo "================ TESTS 5-9 - Container, lifecycle and access tiers ================"
V=$(az storage container show --account-name "$SA" -n "$CONTAINER" --auth-mode login \
     --query "properties.publicAccess" -o tsv 2>/dev/null || true)
V=${V:-private}; [[ "$V" == "None" ]] && V=private
echo "   Container $CONTAINER public access : $V";   record "5 Container public access" "private" "$V"
N=$(az storage blob list --account-name "$SA" -c "$CONTAINER" --auth-mode login --query "length(@)" -o tsv)
echo "   Blobs in $CONTAINER : $N";                   record "6 Blobs in documents" "3" "$N"
L=$(az storage account management-policy show -g "$RG" --account-name "$SA" \
     --query "join('/', [to_string(policy.rules[0].definition.actions.baseBlob.tierToCool.daysAfterModificationGreaterThan), to_string(policy.rules[0].definition.actions.baseBlob.tierToArchive.daysAfterModificationGreaterThan), to_string(policy.rules[0].definition.actions.baseBlob.delete.daysAfterModificationGreaterThan)])" -o tsv)
L=${L//.0/}   # the API returns 30.0 - show whole days
echo "   Lifecycle rule (Cool/Archive/Delete days) : $L"; record "7 Lifecycle rule" "30/90/365" "$L"
echo ">> Setting invoice-2023.txt -> Cool and contract-2020.txt -> Archive..."
az storage blob set-tier --account-name "$SA" -c "$CONTAINER" -n invoice-2023.txt --tier Cool --auth-mode login --output none
az storage blob set-tier --account-name "$SA" -c "$CONTAINER" -n contract-2020.txt --tier Archive --auth-mode login --output none 2>/dev/null || true
az storage blob list --account-name "$SA" -c "$CONTAINER" --auth-mode login \
  --query "[].{Blob:name, Tier:properties.blobTier}" -o table
T=$(for B in report.txt invoice-2023.txt contract-2020.txt; do
      az storage blob show --account-name "$SA" -c "$CONTAINER" -n "$B" --auth-mode login --query properties.blobTier -o tsv
    done | paste -sd/)
record "8 Tiers report/invoice/contract" "Hot/Cool/Archive" "$T"
E=$(az storage blob download --account-name "$SA" -c "$CONTAINER" -n contract-2020.txt \
     -f /tmp/p11-contract.txt --auth-mode login --output none 2>&1 | grep -oE "BlobArchived" | head -1 || true)
echo "   Download the Archive blob : ${E:-downloaded}"; record "9 Download an Archive blob" "BlobArchived" "${E:-downloaded}"

# ----------------------------- Tests 10-13 -----------------------------------
echo ""
echo "================ TESTS 10-13 - User delegation SAS ================"
EXPIRY=$(date -u -d '+1 hour' '+%Y-%m-%dT%H:%MZ')
TOKEN=$(az storage blob generate-sas --account-name "$SA" -c "$CONTAINER" -n report.txt \
         --permissions r --expiry "$EXPIRY" --https-only --as-user --auth-mode login -o tsv)
URL="https://$SA.blob.core.windows.net/$CONTAINER/report.txt?$TOKEN"
echo "   SAS fields: $(tr '&' '\n' <<<"$TOKEN" | cut -d= -f1 | paste -sd' ')"
echo "   (skoid/sktid/skt/ske/sks/skv = the user delegation key - an account-key SAS doesn't have them)"
C=$(code "$URL"); BODY=$(curl -s -m 20 "$URL" || true)
echo "   GET with SAS             : $C  \"$BODY\"";      record "10 User delegation SAS (read)" "200" "$C"
C=$(code "${URL/sig=/sig=A}")
echo "   GET with tampered sig    : $C";                record "11 Tampered SAS signature" "403" "$C"
C=$(code -X PUT -H "x-ms-blob-type: BlockBlob" --data "overwrite attempt" "$URL")
echo "   PUT with read-only SAS   : $C";                record "12 Write with read-only SAS" "403" "$C"
echo ">> Revoking all user delegation keys for $SA..."
az storage account revoke-delegation-keys -g "$RG" -n "$SA" --output none
C="200"
for _ in $(seq 1 12); do C=$(code "$URL"); [[ "$C" == "403" ]] && break; sleep 15; done
echo "   GET with the old SAS     : $C";                record "13 Revoke delegation keys" "403" "$C"

# ----------------------------- Test 14 ---------------------------------------
echo ""
echo "================ TEST 14 - Azure Files ================"
F=$(az storage file list --account-name "$SA" --share-name "$SHARE" --auth-mode login \
     --enable-file-backup-request-intent --query "length(@)" -o tsv 2>/dev/null || echo 0)
az storage file list --account-name "$SA" --share-name "$SHARE" --auth-mode login \
  --enable-file-backup-request-intent --query "[].{File:name, Size:properties.contentLength}" -o table 2>/dev/null || true
record "14 Files in share-p11" "1" "$F"

# ----------------------------- Tests 15-17 -----------------------------------
echo ""
echo "================ TESTS 15-17 - Private endpoint, DNS, public access off ================"
S=$(az network private-endpoint show -g "$RG" -n "$PE" \
     --query "privateLinkServiceConnections[0].privateLinkServiceConnectionState.status" -o tsv)
echo "   Private endpoint connection : $S";            record "15 Private endpoint connection" "Approved" "$S"
PE_IP=$(az network private-dns record-set a show -g "$RG" -z "$DNS_ZONE" -n "$SA" --query "aRecords[0].ipv4Address" -o tsv 2>/dev/null || echo none)
echo "   $SA.$DNS_ZONE -> $PE_IP"
record "16 Private DNS A record" "10.40.1.x" "$PE_IP" "$([[ "$PE_IP" == 10.40.1.* ]] && echo 1 || echo 0)"
echo ">> Disabling public network access..."
az storage account update -g "$RG" -n "$SA" --public-network-access Disabled --output none
R="allowed"; WHY=""
for _ in $(seq 1 8); do
  if az storage blob list --account-name "$SA" -c "$CONTAINER" --auth-mode login --output none 2>"/tmp/p11-blocked.log"; then
    sleep 15
  else
    # the CLI words a 403 in several ways ("not authorized", "required permissions", AuthorizationFailure)
    if grep -qiE "AuthorizationFailure|not authorized|required permissions|403|forbidden|PublicNetworkAccess" /tmp/p11-blocked.log; then
      R="blocked"; else R="error"; fi
    WHY=$(grep -m1 -v '^[[:space:]]*$' /tmp/p11-blocked.log | cut -c1-110 || true)
    break
  fi
done
echo "   Public network access : $(prop publicNetworkAccess)   Data access from this machine : $R"
[[ -n "$WHY" ]] && echo "   Azure's reply: $WHY"
record "17 Public access blocked here" "blocked" "$R"

# ----------------------------- Tests 18-19 -----------------------------------
echo ""
echo "================ TESTS 18-19 - From the VM inside vnet-p11 ================"
H="$SA.file.core.windows.net"
OUT=$(run_on "resolvectl flush-caches; resolvectl query $H 2>&1; timeout 5 bash -c '</dev/tcp/$H/445' && echo PORT445=open || echo PORT445=closed")
# shellcheck disable=SC2001
sed 's/^/     /' <<<"$OUT"
IP=$(grep -oE "$H: [0-9.]+" <<<"$OUT" | awk '{print $2}' | head -1 || true)
record "18 VM resolves file endpoint" "10.40.1.x" "${IP:-none}" "$([[ "${IP:-}" == 10.40.1.* ]] && echo 1 || echo 0)"
P=$(grep -oE "PORT445=(open|closed)" <<<"$OUT" | cut -d= -f2 | head -1 || true)
record "19 VM reaches SMB 445" "open" "${P:-none}"

# ----------------------------- Summary ---------------------------------------
echo ""
echo "============================================================ SUMMARY ============================================================"
printf '%-38s %-26s %-26s %s\n' "Test" "Expected" "Actual" "Result"
printf '%s\n' "${RESULTS[@]}"
echo ""
echo "Passed $PASS of $TOTAL."
echo "Results saved to test-results.txt (SAS signatures and subscription ID masked)."
echo ""
echo "COST: the VM (~\$0.10/hour) and private endpoint are charging - run ./cleanup.sh when your screenshots are done."
