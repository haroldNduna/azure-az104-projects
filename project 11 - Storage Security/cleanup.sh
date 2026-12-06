#!/usr/bin/env bash
# =============================================================================
# Project 11 - Cleanup / teardown
#   1. removes YOUR data-plane roles on the storage account (least privilege)
#   2. deletes rg-az104-project11: storage account (blobs incl. Cool/Archive, file
#      share), private endpoint, private DNS zone, VM, VNet and NSG
# Deleting the Cool/Archive blobs early adds a tiny early-deletion charge
# (fractions of a cent for KB-sized files).
# NetworkWatcherRG is deliberately NOT touched: it's Azure-managed and free.
# =============================================================================
set -euo pipefail

RG="rg-az104-project11"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
if [[ "$(az group exists --name "$RG")" != "true" ]]; then
  echo "Resource group $RG does not exist. Nothing to delete."; exit 0
fi

echo "Resources that will be DELETED:"
az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table

read -r -p "Type the resource group name ($RG) to confirm deletion: " CONFIRM
[[ "$CONFIRM" == "$RG" ]] || { echo "Confirmation did not match. Aborting."; exit 1; }

SA=$(az storage account list -g "$RG" --query "[0].name" -o tsv)
if [[ -n "$SA" ]]; then
  ME=$(az ad signed-in-user show --query id -o tsv)
  SA_ID=$(az storage account show -g "$RG" -n "$SA" --query id -o tsv)
  echo ">> Removing your data-plane roles on $SA..."
  for A in $(az role assignment list --assignee "$ME" --scope "$SA_ID" --query "[?scope=='$SA_ID'].id" -o tsv); do
    az role assignment delete --ids "$A" --output none && echo "   - ${A##*/}"
  done
fi

az group delete --name "$RG" --yes --no-wait \
  --force-deletion-types Microsoft.Compute/virtualMachines
echo "Deletion started (5-10 minutes). Check with:"
echo "  az group exists --name $RG     # 'false' when it's gone"
echo "NetworkWatcherRG has been left in place on purpose."
