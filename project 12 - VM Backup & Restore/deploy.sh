#!/usr/bin/env bash
# =============================================================================
# Project 12 - VM Backup & Restore
# Primary deployment method: Azure CLI (Bash) - run on your LAPTOP
#
# Builds (region East US 2, all in rg-az104-project12c):
#   - nsg-p12 (no inbound rules - the VM is reached with Run command only)
#   - vnet-p12 10.50.0.0/16, snet-vm 10.50.1.0/24
#   - vm-p12 10.50.1.4: Ubuntu 22.04 LTS Gen2, Trusted Launch, NO public IP
#       test data ~/data/payroll.csv + project-notes.txt, hashes in ~/data-hashes.txt
#       file-recovery prerequisites (open-iscsi, lshw, acl) pre-installed
#   - rsv-az104-p12c: Recovery Services vault, LRS, soft delete ENABLED (not Always-on)
#       created through ARM so soft delete can be switched off at clean-up
#   - pol-p12-enhanced (backup-policy.json): Enhanced (V2), daily 22:00 UTC,
#       instant restore snapshots 2 days in rg-az104-p12c-rp1, daily retention 7 days
#   - stp12stgNNNN: staging storage account for the VM restore
#   - backup enabled for vm-p12 + "Backup now" - waits until the snapshot restore point exists
#
# COST: VM ~$0.10/hour from step [3/9]; protected instance ~$0.17/day from step [8/9];
#       snapshots / vault storage: cents. Run ./test-backup.sh, then ./cleanup.sh.
#
# Overrides:  VM_SIZE=Standard_D2als_v6 ZONE=1 ./deploy.sh
# Safe to re-run: existing resources are reused.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RG="rg-az104-project12c"
LOCATION="eastus2"
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project12)
VNET="vnet-p12"; SUBNET="snet-vm"; NSG="nsg-p12"
VM="vm-p12"; VM_IP="10.50.1.4"
VAULT="rsv-az104-p12c"
POLICY_NAME="pol-p12-enhanced"
POLICY_FILE="$SCRIPT_DIR/backup-policy.json"
VM_SIZE="${VM_SIZE:-Standard_D2s_v3}"
ZONE="${ZONE:-}"

[[ -f "$POLICY_FILE" ]] || { echo "Missing file: $POLICY_FILE"; exit 1; }

# ----------------------------- Pre-flight ------------------------------------
echo ">> Checking your Azure login..."
if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
echo "   Using subscription: $(az account show --query name --output tsv)"
SUB_ID=$(az account show --query id -o tsv)

run_on() {  # run_on <vm> <script> - prints the script's stdout
  az vm run-command invoke -g "$RG" -n "$1" --command-id RunShellScript --scripts "$2" \
    --query "value[0].message" -o tsv 2>/dev/null | sed -n '/^\[stdout\]/,/^\[stderr\]/p' | sed '1d;$d' || true
}

# ----------------------------- [1/9] Resource group --------------------------
echo ">> [1/9] Resource group $RG"
az group create -n "$RG" -l "$LOCATION" --tags "${TAGS[@]}" --output none

# ----------------------------- [2/9] Network ---------------------------------
echo ">> [2/9] $NSG and $VNET ($SUBNET)"
az network nsg create -g "$RG" -n "$NSG" -l "$LOCATION" --tags "${TAGS[@]}" --output none
if ! az network vnet show -g "$RG" -n "$VNET" --output none 2>/dev/null; then
  az network vnet create -g "$RG" -n "$VNET" -l "$LOCATION" --address-prefixes 10.50.0.0/16 \
    --subnet-name "$SUBNET" --subnet-prefixes 10.50.1.0/24 --tags "${TAGS[@]}" --output none
fi
az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET" \
  --network-security-group "$NSG" --default-outbound-access true --output none 2>/dev/null || \
az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET" \
  --network-security-group "$NSG" --output none
echo "   + $SUBNET 10.50.1.0/24 with $NSG (no inbound rules - Run command only)"

# ----------------------------- [3/9] VM --------------------------------------
echo ">> [3/9] $VM - Ubuntu 22.04, Trusted Launch, no public IP (VM charges start now)"
if ! az vm show -g "$RG" -n "$VM" --output none 2>/dev/null; then
  if [[ -f "$HOME/.ssh/id_rsa.pub" ]]; then KEY=(--ssh-key-values "$HOME/.ssh/id_rsa.pub"); else KEY=(--generate-ssh-keys); fi
  ZONEARG=(); [[ -n "$ZONE" ]] && ZONEARG=(--zone "$ZONE")
  CREATED=""
  for SIZE in "$VM_SIZE" Standard_D2als_v6; do
    echo "   trying size $SIZE..."
    if az vm create -g "$RG" -n "$VM" -l "$LOCATION" --image Ubuntu2204 --size "$SIZE" \
        --security-type TrustedLaunch --enable-secure-boot true --enable-vtpm true \
        --admin-username azureuser "${KEY[@]}" "${ZONEARG[@]}" \
        --vnet-name "$VNET" --subnet "$SUBNET" --private-ip-address "$VM_IP" \
        --public-ip-address "" --nsg "" \
        --storage-sku StandardSSD_LRS --os-disk-delete-option Delete --nic-delete-option Delete \
        --tags "${TAGS[@]}" --output none 2>"/tmp/p12-vm.log"; then CREATED="$SIZE"; break; fi
    grep -m1 -iE "error|message" /tmp/p12-vm.log | cut -c1-150 || true
    [[ -z "$ZONE" ]] && ZONEARG=(--zone 1)   # D2als_v6 usually needs a zone in East US 2
  done
  [[ -n "$CREATED" ]] || { echo "Could not create $VM - check quota (az vm list-usage -l $LOCATION -o table)"; exit 1; }
fi
az vm auto-shutdown -g "$RG" -n "$VM" --time 2100 --output none   # 21:00 UTC = 22:00 Warsaw
echo "   + $VM $VM_IP ($(az vm show -g "$RG" -n "$VM" --query hardwareProfile.vmSize -o tsv)), auto-shutdown 22:00"

# ----------------------------- [4/9] Test data -------------------------------
echo ">> [4/9] Test data + file-recovery prerequisites (Run command, 2-4 min)"
run_on "$VM" '
set -e
H=/home/azureuser
mkdir -p $H/data
printf "employee,amount\nA. Banda,4200\nT. Phiri,3900\n" > $H/data/payroll.csv
printf "Project 12 - created %s\n" "$(date)" > $H/data/project-notes.txt
sha256sum $H/data/* > $H/data-hashes.txt
chown -R azureuser:azureuser $H/data $H/data-hashes.txt
DEBIAN_FRONTEND=noninteractive apt-get -qq update >/dev/null
DEBIAN_FRONTEND=noninteractive apt-get -qq install -y open-iscsi lshw acl >/dev/null
cat $H/data-hashes.txt
echo "python $(python3 --version | cut -d" " -f2)"
' | sed 's/^/   + /'

# ----------------------------- [5/9] Vault -----------------------------------
echo ">> [5/9] Vault $VAULT - LRS, soft delete Enabled (not Always-on)"
if ! az backup vault show -g "$RG" -n "$VAULT" --output none 2>/dev/null; then
  # Created through ARM: 'az backup vault create' always asks for Always-on soft delete.
  az resource create -g "$RG" -n "$VAULT" --resource-type Microsoft.RecoveryServices/vaults \
    --api-version 2024-04-01 --is-full-object --output none --properties "{
      \"location\": \"$LOCATION\",
      \"sku\": {\"name\": \"RS0\", \"tier\": \"Standard\"},
      \"tags\": {\"Environment\": \"Lab\", \"CostCenter\": \"IT-Services\", \"Owner\": \"Harold Nduna\", \"Project\": \"AZ104-Project12\"},
      \"properties\": {
        \"publicNetworkAccess\": \"Enabled\",
        \"redundancySettings\": {\"standardTierStorageRedundancy\": \"LocallyRedundant\", \"crossRegionRestore\": \"Disabled\"},
        \"securitySettings\": {\"softDeleteSettings\": {\"softDeleteState\": \"Enabled\", \"enhancedSecurityState\": \"Enabled\", \"softDeleteRetentionPeriodInDays\": 14}}
      }}" 2>/tmp/p12-vault.log || {
    echo "   ARM create refused ($(grep -m1 -oE 'Code: [A-Za-z]+' /tmp/p12-vault.log || echo error)) - using az backup vault create"
    az backup vault create -g "$RG" -n "$VAULT" -l "$LOCATION" --tags "${TAGS[@]}" --output none
  }
fi
az backup vault backup-properties set -g "$RG" -n "$VAULT" --backup-storage-redundancy LocallyRedundant \
  --output none 2>/dev/null || true
RED=$(az backup vault backup-properties show -g "$RG" -n "$VAULT" --query "[0].properties.storageModelType || [0].properties.storageType" -o tsv 2>/dev/null)
SD=$(az backup vault backup-properties show -g "$RG" -n "$VAULT" --query "[1].properties.softDeleteFeatureState" -o tsv 2>/dev/null)
echo "   + storage: $RED   soft delete: $SD"
[[ "$SD" == "AlwaysON" ]] && echo "   ! Azure forced Always-on soft delete - cleanup.sh will keep the vault for 14 days."

# ----------------------------- [6/9] Policy ----------------------------------
echo ">> [6/9] Enhanced policy $POLICY_NAME (daily, snapshots 2 days, retention 7 days)"
if ! az backup policy show -g "$RG" -v "$VAULT" -n "$POLICY_NAME" --output none 2>/dev/null; then
  az backup policy create -g "$RG" -v "$VAULT" -n "$POLICY_NAME" \
    --backup-management-type AzureIaasVM --policy "@$POLICY_FILE" --output none
fi
echo "   + $(az backup policy show -g "$RG" -v "$VAULT" -n "$POLICY_NAME" \
  --query "join(' ', ['type', properties.policyType, '| snapshots', to_string(properties.instantRpRetentionRangeInDays), 'days | retention', to_string(properties.retentionPolicy.dailySchedule.retentionDuration.count), 'days'])" -o tsv)"

# ----------------------------- [7/9] Staging storage -------------------------
echo ">> [7/9] Staging storage account for the VM restore"
STG=$(az storage account list -g "$RG" --query "[?starts_with(name,'stp12stg')].name | [0]" -o tsv)
if [[ -z "$STG" ]]; then
  STG="stp12stg$((RANDOM % 9000 + 1000))"
  az storage account create -g "$RG" -n "$STG" -l "$LOCATION" --sku Standard_LRS --kind StorageV2 \
    --min-tls-version TLS1_2 --allow-blob-public-access false --tags "${TAGS[@]}" --output none
fi
echo "   + $STG (Standard LRS)"

# ----------------------------- [8/9] Enable backup ---------------------------
echo ">> [8/9] Enable backup for $VM (protected instance fee starts now)"
STATE=$(az backup item list -g "$RG" -v "$VAULT" --backup-management-type AzureIaasVM \
  --query "[?properties.friendlyName=='$VM'].properties.protectionState | [0]" -o tsv 2>/dev/null || true)
if [[ -z "$STATE" ]]; then
  az backup protection enable-for-vm -g "$RG" -v "$VAULT" --vm "$VM" --policy-name "$POLICY_NAME" --output none
fi
echo "   + $VM protected by $VAULT with $POLICY_NAME"

# ----------------------------- [9/9] Backup now ------------------------------
echo ">> [9/9] Backup now - waiting for the snapshot restore point (10-40 min)"
RPS=$(az backup recoverypoint list -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
  --query "length(@)" -o tsv 2>/dev/null || echo 0)
if [[ "${RPS:-0}" == "0" ]]; then
  RUNNING=$(az backup job list -g "$RG" -v "$VAULT" --operation Backup --status InProgress --query "length(@)" -o tsv)
  if [[ "$RUNNING" == "0" ]]; then
    az backup protection backup-now -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
      --retain-until "$(date -d '+7 days' +%d-%m-%Y)" --output none
  fi
  for i in $(seq 1 60); do
    RPS=$(az backup recoverypoint list -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
      --query "length(@)" -o tsv 2>/dev/null || echo 0)
    [[ "${RPS:-0}" != "0" ]] && break
    printf '   waiting for the snapshot... %s min\r' "$i"; sleep 60
  done
  echo ""
fi
echo "   + restore points: ${RPS:-0}"

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================================== VERIFICATION ========================================"
echo "Resource group : $RG"
echo ""
echo "VM:"
az vm list -g "$RG" -d --query "[].{Name:name, Size:hardwareProfile.vmSize, Security:securityProfile.securityType, PrivateIP:privateIps, PublicIP:publicIps, State:powerState}" -o table
echo ""
echo "Vault:"
echo "  $VAULT   storage: $RED   soft delete: $SD"
echo ""
echo "Backup item:"
az backup item list -g "$RG" -v "$VAULT" --backup-management-type AzureIaasVM \
  --query "[].{VM:properties.friendlyName, Policy:properties.policyName, State:properties.protectionState, Health:properties.healthStatus}" -o table
echo ""
echo "Restore points:"
az backup recoverypoint list -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
  --query "[].{Time:properties.recoveryPointTime, Type:properties.recoveryPointType, Tier:properties.recoveryPointTierDetails[0].type}" -o table
echo ""
echo "Backup jobs:"
az backup job list -g "$RG" -v "$VAULT" --query "[].{Operation:properties.operation, Status:properties.status, Start:properties.startTime}" -o table \
  | sed "s/$SUB_ID/<subscription-id>/g"
echo ""
echo "Next: ./test-backup.sh   (the VM and backup are charging - run ./cleanup.sh straight after)"
