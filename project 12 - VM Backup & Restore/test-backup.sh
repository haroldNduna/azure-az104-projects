#!/usr/bin/env bash
# =============================================================================
# Project 12 - VM Backup & Restore tests (run on your LAPTOP, AFTER ./deploy.sh)
#
#   1. Vault storage redundancy           : LocallyRedundant
#   2. Vault soft delete                  : Enabled
#   3. Backup policy type                 : V2 (Enhanced)
#   4. Instant restore snapshot retention : 2 days
#   5. Daily retention                    : 7 days
#   6. VM security type                   : TrustedLaunch
#   7. VM protection state                : Protected
#   8. Restore points                     : 1 or more
#   9. Simulated data loss on vm-p12      : deleted
#  10. File recovery script (mount-rp)    : downloaded
#  11. Script mounts the restore point    : mounted
#  12. Files copied back, SHA-256         : 2/2 OK
#  13. Unmount the restore point          : unmounted
#  14. Restore VM -> vm-p12-restored      : Completed
#  15. Restored VM private IP             : 10.50.1.x
#  16. Restored VM public IP              : none
#  17. Restored VM data, SHA-256          : 2/2 OK
#  18. Delete backup data                 : soft deleted
#  19. Undelete                           : ProtectionStopped
#
# The subscription ID and the file-recovery password are masked on screen AND in test-results.txt.
# Takes 45-75 min (the VM restore is the long part). Everything runs from the laptop:
# commands on the VMs go through Run command - no SSH, no public IP.
# =============================================================================
set -euo pipefail

RG="rg-az104-project12c"
VAULT="rsv-az104-p12c"
POLICY_NAME="pol-p12-enhanced"
VM="vm-p12"; RVM="vm-p12-restored"
VNET="vnet-p12"; SUBNET="snet-vm"
WORK="$(mktemp -d)"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
[[ "$(az group exists --name "$RG")" == "true" ]] || { echo "Run ./deploy.sh first."; exit 1; }
SUB_ID=$(az account show --query id -o tsv)

# mask the subscription ID and the recovery password everywhere
exec > >(sed -u -e "s/$SUB_ID/<subscription-id>/g" -e 's/[Pp]assword [0-9a-f]\{15\}/password <masked>/g' | tee test-results.txt) 2>&1
MASK_PID=$!
trap 'rm -rf "$WORK"; exec 1>&- 2>&-; wait "$MASK_PID" 2>/dev/null || sleep 2' EXIT

declare -a RESULTS
PASS=0; TOTAL=0
record() {  # record <name> <expected> <actual> [pass-override 1/0]
  local status="CHECK"; TOTAL=$((TOTAL+1))
  if [[ -n "${4:-}" ]]; then [[ "$4" == "1" ]] && status="PASS"
  elif [[ "$3" == "$2" ]]; then status="PASS"; fi
  [[ "$status" == "PASS" ]] && PASS=$((PASS+1))
  RESULTS+=("$(printf '%-38s %-22s %-22s %s' "$1" "$2" "$3" "$status")")
}
run_on() {  # run_on <vm> <script> - prints the script's stdout
  az vm run-command invoke -g "$RG" -n "$1" --command-id RunShellScript --scripts "$2" \
    --query "value[0].message" -o tsv 2>/dev/null | sed -n '/^\[stdout\]/,/^\[stderr\]/p' | sed '1d;$d' || true
}
item() { az backup item show -g "$RG" -v "$VAULT" -c "$VM" -n "$VM" --backup-management-type AzureIaasVM --query "$1" -o tsv 2>/dev/null || true; }
wait_jobs() {  # wait until no backup job is running (Stop backup fails while one runs)
  for i in $(seq 1 90); do
    local n; n=$(az backup job list -g "$RG" -v "$VAULT" --status InProgress --query "length(@)" -o tsv 2>/dev/null || echo 0)
    [[ "$n" == "0" ]] && { echo ""; return 0; }
    printf '   a backup job is still running (Transfer data to vault)... %s min\r' "$i"; sleep 60
  done
  echo ""
}

# ----------------------------- Pre-check -------------------------------------
echo "================ PRE-CHECK ================"
VMSTATE=$(az vm get-instance-view -g "$RG" -n "$VM" \
  --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus | [0]" -o tsv)
if [[ "$VMSTATE" != "VM running" ]]; then echo ">> Starting $VM (was: $VMSTATE)"; az vm start -g "$RG" -n "$VM" --output none; fi
RP=$(az backup recoverypoint list -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
  --query "sort_by(@, &properties.recoveryPointTime)[-1].name" -o tsv 2>/dev/null || true)
[[ -n "$RP" ]] || { echo "No restore point yet - wait for the snapshot (or re-run ./deploy.sh)."; exit 1; }
echo "   $VM running, latest restore point: $RP"

# ----------------------------- Tests 1-8 -------------------------------------
echo ""
echo "================ TESTS 1-8 - Vault, policy and protection ================"
RED=$(az backup vault backup-properties show -g "$RG" -n "$VAULT" --query "[0].properties.storageModelType || [0].properties.storageType" -o tsv)
SD=$(az backup vault backup-properties show -g "$RG" -n "$VAULT" --query "[1].properties.softDeleteFeatureState" -o tsv)
echo "   Storage redundancy        : $RED"
echo "   Soft delete               : $SD"
record "1 Vault storage redundancy" "LocallyRedundant" "$RED"
record "2 Vault soft delete" "Enabled" "$SD" "$([[ "$SD" == Enabled || "$SD" == AlwaysON ]] && echo 1 || echo 0)"
read -r PT SNAP KEEP < <(az backup policy show -g "$RG" -v "$VAULT" -n "$POLICY_NAME" \
  --query "[properties.policyType, properties.instantRpRetentionRangeInDays, properties.retentionPolicy.dailySchedule.retentionDuration.count]" -o tsv | tr '\n' ' '; echo) || true
echo "   Policy $POLICY_NAME : type $PT, snapshots $SNAP days, daily retention $KEEP days"
record "3 Backup policy type" "V2" "$PT"
record "4 Snapshot retention (days)" "2" "$SNAP"
record "5 Daily retention (days)" "7" "$KEEP"
SEC=$(az vm show -g "$RG" -n "$VM" --query securityProfile.securityType -o tsv)
echo "   $VM security type     : $SEC   (Trusted Launch needs the Enhanced policy)"
record "6 VM security type" "TrustedLaunch" "$SEC"
PS=$(item properties.protectionState)
echo "   Protection state          : $PS   health: $(item properties.healthStatus)"
record "7 VM protection state" "Protected" "$PS" "$([[ "$PS" == Protected || "$PS" == IRPending ]] && echo 1 || echo 0)"
az backup recoverypoint list -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
  --query "[].{Time:properties.recoveryPointTime, Consistency:properties.recoveryPointType, Tier:properties.recoveryPointTierDetails[0].type}" -o table | sed 's/^/   /'
N=$(az backup recoverypoint list -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM --query "length(@)" -o tsv)
record "8 Restore points" "1 or more" "$N" "$([[ "$N" -ge 1 ]] && echo 1 || echo 0)"

# ----------------------------- Tests 9-13 ------------------------------------
echo ""
echo "================ TESTS 9-13 - File-level restore (recovery script) ================"
OUT=$(run_on "$VM" 'rm -rf /home/azureuser/data; ls /home/azureuser/data >/dev/null 2>&1 && echo DATA=present || echo DATA=deleted')
echo "   rm -rf ~/data on $VM  ->  ${OUT}"
record "9 Simulated data loss" "deleted" "${OUT#DATA=}"

echo ">> Downloading the recovery script (az backup restore files mount-rp)..."
( cd "$WORK" && az backup restore files mount-rp -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" -r "$RP" \
    --output none > mount.log 2>&1 ) || true
SCRIPT=$(ls "$WORK"/*.py 2>/dev/null | head -1 || true)
PW=$(grep -oE 'password [0-9a-f]{15}' "$WORK/mount.log" | awk '{print $2}' | head -1 || true)
echo "   Script: $(basename "${SCRIPT:-none}")   password: <masked>"
record "10 Recovery script downloaded" "downloaded" "$([[ -n "$SCRIPT" && -n "$PW" ]] && echo downloaded || echo missing)"

M="failed"; H="0/2 OK"
if [[ -n "$SCRIPT" && -n "$PW" ]]; then
  echo ">> Running the script on $VM (it mounts the restore point over iSCSI, 2-5 min)..."
  B64=$(gzip -c "$SCRIPT" | base64 -w0)
  OUT=$(run_on "$VM" "cd /root && echo '$B64' | base64 -d | gunzip > /root/ilr.py && printf '%s\nq\nq\n' '$PW' | python3 /root/ilr.py 2>&1 | grep -E 'Connection succeeded|Unable to access|volumes mounted|/dev/sd[a-z][0-9]+ +\| +/root' | head -8")
  sed -e 's/^/     /' <<<"$OUT"
  grep -q "Connection succeeded" <<<"$OUT" && M="mounted"
  echo ">> Copying ~/data back from the mounted restore point and checking the hashes..."
  OUT=$(run_on "$VM" 'SRC=$(find /root/vm-p12-* -maxdepth 6 -type d -path "*home/azureuser/data" 2>/dev/null | head -1)
echo "SRC=$SRC"
[ -n "$SRC" ] && cp -a "$SRC" /home/azureuser/ && chown -R azureuser:azureuser /home/azureuser/data
ls -l /home/azureuser/data 2>&1 | tail -n +2
cd /home/azureuser && sha256sum -c data-hashes.txt 2>&1')
  sed -e 's/^/     /' <<<"$OUT"
  H="$(grep -c ': OK$' <<<"$OUT" || true)/2 OK"
fi
record "11 Script mounts restore point" "mounted" "$M"
record "12 Files copied back, SHA-256" "2/2 OK" "$H"

echo ">> Unmounting the restore point (az backup restore files unmount-rp)..."
if az backup restore files unmount-rp -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" -r "$RP" --output none 2>/dev/null; then U="unmounted"; else U="failed"; fi
run_on "$VM" 'cd /root && printf "q\n" | python3 /root/ilr.py clean >/dev/null 2>&1; rm -f /root/ilr.py; echo cleaned' >/dev/null
echo "   Restore point connection: $U   (script removed from the VM)"
record "13 Unmount the restore point" "unmounted" "$U"

# ----------------------------- Tests 14-17 -----------------------------------
echo ""
echo "================ TESTS 14-17 - Restore a new VM from the backup (15-40 min) ================"
STG=$(az storage account list -g "$RG" --query "[?starts_with(name,'stp12stg')].name | [0]" -o tsv)
if ! az vm show -g "$RG" -n "$RVM" --output none 2>/dev/null; then
  echo ">> Restore VM -> $RVM in $VNET/$SUBNET (staging: $STG)"
  JOB=$(az backup restore restore-disks -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" -r "$RP" \
    --storage-account "$STG" --restore-mode AlternateLocation \
    --target-vm-name "$RVM" --target-vnet-name "$VNET" --target-subnet-name "$SUBNET" \
    --target-vnet-resource-group "$RG" --target-resource-group "$RG" --query name -o tsv)
  echo "   job $JOB - waiting..."
  az backup job wait -g "$RG" -v "$VAULT" -n "$JOB" --timeout 3600 --output none 2>/dev/null || true
  JS=$(az backup job show -g "$RG" -v "$VAULT" -n "$JOB" --query properties.status -o tsv)
else
  JS=$(az backup job list -g "$RG" -v "$VAULT" --operation Restore --query "[0].properties.status" -o tsv)
fi
echo "   Restore job: $JS"
record "14 Restore VM job" "Completed" "$JS"
read -r RIP RPIP < <(az vm list -g "$RG" -d --query "[?name=='$RVM'].[privateIps, publicIps]" -o tsv | tr '\t' ' '; echo) || true
RPIP="${RPIP:-none}"; [[ -z "${RPIP// /}" ]] && RPIP="none"
az vm list -g "$RG" -d --query "[].{Name:name, PrivateIP:privateIps, PublicIP:publicIps, State:powerState}" -o table | sed 's/^/   /'
record "15 Restored VM private IP" "10.50.1.x" "${RIP:-none}" "$([[ "${RIP:-}" == 10.50.1.* ]] && echo 1 || echo 0)"
record "16 Restored VM public IP" "none" "$RPIP"
echo ">> Checking the data on $RVM (Run command)..."
OUT=$(run_on "$RVM" 'cd /home/azureuser && ls -l data | tail -n +2 && sha256sum -c data-hashes.txt 2>&1')
sed -e 's/^/     /' <<<"$OUT"
record "17 Restored VM data, SHA-256" "2/2 OK" "$(grep -c ': OK$' <<<"$OUT" || true)/2 OK"

# ----------------------------- Tests 18-19 -----------------------------------
echo ""
echo "================ TESTS 18-19 - Soft delete ================"
wait_jobs
echo ">> Stop backup + delete backup data..."
az backup protection disable -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
  --delete-backup-data true --yes --output none 2>&1 | grep -v "^$" | sed 's/^/   /' || true
sleep 20
DEL=$(item properties.isScheduledForDeferredDelete)
echo "   State: $(item properties.protectionState)   soft deleted: ${DEL:-gone}   purge after: $(item properties.deferredDeleteTimeInUtc)"
record "18 Delete backup data" "soft deleted" "$([[ "$DEL" == "True" || "$DEL" == "true" ]] && echo 'soft deleted' || echo "${DEL:-gone}")"
echo ">> Undelete..."
az backup protection undelete -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
  --workload-type VM --output none 2>&1 | sed 's/^/   /' || true
sleep 20
US=$(item properties.protectionState)
echo "   State after undelete: $US   (restore points kept, no new backups)"
record "19 Undelete" "ProtectionStopped" "$US"

# ----------------------------- Summary ---------------------------------------
echo ""
echo "======================================================= SUMMARY ======================================================="
printf '%-38s %-22s %-22s %s\n' "Test" "Expected" "Actual" "Result"
printf '%s\n' "${RESULTS[@]}"
echo ""
echo "Passed $PASS of $TOTAL."
echo "Results saved to test-results.txt (subscription ID and recovery password masked)."
echo ""
echo "COST: vm-p12 and vm-p12-restored (~\$0.10/hour each) are charging - run ./cleanup.sh now."
