#!/usr/bin/env bash
# =============================================================================
# Project 12 - Cleanup / teardown (run on your LAPTOP)
#   1. waits for running backup/restore jobs (Stop backup fails while one runs)
#   2. soft delete ENABLED  -> undeletes if needed, switches soft delete OFF,
#      deletes the backup data for good, then deletes rg-az104-project12c and the
#      snapshot group rg-az104-p12c-rp1
#      soft delete ALWAYS-ON -> deletes the backup data (soft deleted 14 days) and
#      everything EXCEPT the vault; prints the date to delete the rest
# NetworkWatcherRG is deliberately NOT touched: it's Azure-managed and free.
# =============================================================================
set -euo pipefail

RG="rg-az104-project12c"
VAULT="rsv-az104-p12c"
VM="vm-p12"
RP_PREFIX="rg-az104-p12c-rp"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
if [[ "$(az group exists --name "$RG")" != "true" ]]; then
  echo "Resource group $RG does not exist. Nothing to delete."; exit 0
fi

echo "Resources that will be DELETED:"
az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table
read -r -p "Type the resource group name ($RG) to confirm deletion: " CONFIRM
[[ "$CONFIRM" == "$RG" ]] || { echo "Confirmation did not match. Aborting."; exit 1; }

item() { az backup item show -g "$RG" -v "$VAULT" -c "$VM" -n "$VM" --backup-management-type AzureIaasVM --query "$1" -o tsv 2>/dev/null || true; }

if az backup vault show -g "$RG" -n "$VAULT" --output none 2>/dev/null; then
  echo ">> Waiting for running backup/restore jobs..."
  for i in $(seq 1 90); do
    N=$(az backup job list -g "$RG" -v "$VAULT" --status InProgress --query "length(@)" -o tsv 2>/dev/null || echo 0)
    [[ "$N" == "0" ]] && break
    printf '   %s job(s) still running... %s min\r' "$N" "$i"; sleep 60
  done
  echo "   none running"

  SD=$(az backup vault backup-properties show -g "$RG" -n "$VAULT" --query "[1].properties.softDeleteFeatureState" -o tsv)
  echo "   Soft delete on $VAULT: $SD"

  if [[ "$SD" != "AlwaysON" ]]; then
    # a soft-deleted item must be undeleted before it can be deleted for good
    if [[ "$(item properties.isScheduledForDeferredDelete)" =~ ^[Tt]rue$ ]]; then
      echo ">> Undeleting the soft-deleted item first..."
      az backup protection undelete -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
        --workload-type VM --output none; sleep 20
    fi
    echo ">> Switching soft delete OFF..."
    az backup vault backup-properties set -g "$RG" -n "$VAULT" --soft-delete-feature-state Disable --output none 2>/dev/null || true
    echo "   Soft delete now: $(az backup vault backup-properties show -g "$RG" -n "$VAULT" --query "[1].properties.softDeleteFeatureState" -o tsv)"
  fi

  if [[ -n "$(item name)" ]]; then
    echo ">> Deleting the backup data of $VM..."
    az backup protection disable -g "$RG" -v "$VAULT" -c "$VM" -i "$VM" --backup-management-type AzureIaasVM \
      --delete-backup-data true --yes --output none
    sleep 30
  fi
  LEFT=$(item properties.protectionState)
  echo "   Backup item now: ${LEFT:-deleted}"
fi

if [[ "${SD:-}" == "AlwaysON" ]]; then
  echo ">> Always-on soft delete: deleting everything EXCEPT the vault..."
  for _ in 1 2; do
    for ID in $(az resource list -g "$RG" --query "[?type!='Microsoft.RecoveryServices/vaults'].id" -o tsv); do
      az resource delete --ids "$ID" --output none 2>/dev/null || true
    done
  done
  az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table
  echo ""
  echo "The vault keeps the soft-deleted backup until $(date -d '+15 days' +%d-%m-%Y). After that run:"
  echo "  az group delete -n $RG --yes"
  echo "  az group delete -n ${RP_PREFIX}1 --yes"
else
  az group delete --name "$RG" --yes --no-wait --force-deletion-types Microsoft.Compute/virtualMachines
  for G in $(az group list --query "[?starts_with(name,'$RP_PREFIX')].name" -o tsv); do
    az group delete --name "$G" --yes --no-wait
  done
  echo "Deletion started (5-10 minutes). Check with:"
  echo "  az group exists --name $RG          # 'false' when it's gone"
  echo "  az group exists --name ${RP_PREFIX}1    # 'false' when it's gone"
fi
echo "NetworkWatcherRG has been left in place on purpose."
