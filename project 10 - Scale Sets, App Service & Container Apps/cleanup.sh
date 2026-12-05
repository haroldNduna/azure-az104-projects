#!/usr/bin/env bash
# =============================================================================
# Project 10 - Cleanup / teardown
# Deletes rg-az104-project10: VM Scale Set (instances, NICs, disks), autoscale
# setting, Container App, Container Apps environment, VNet and NSG.
#
# The resource provider registrations (Microsoft.App, Microsoft.Insights) are
# left in place - they're free and future projects need them.
# NetworkWatcherRG is deliberately NOT touched: it's Azure-managed and free.
# =============================================================================
set -euo pipefail

RG="rg-az104-project10"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
if [[ "$(az group exists --name "$RG")" != "true" ]]; then
  echo "Resource group $RG does not exist. Nothing to delete."; exit 0
fi

echo "Resources that will be DELETED:"
az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table

read -r -p "Type the resource group name ($RG) to confirm deletion: " CONFIRM
[[ "$CONFIRM" == "$RG" ]] || { echo "Confirmation did not match. Aborting."; exit 1; }

az group delete --name "$RG" --yes --no-wait \
  --force-deletion-types Microsoft.Compute/virtualMachineScaleSets
echo "Deletion started (5-10 minutes). Check with:"
echo "  az group exists --name $RG     # 'false' when it's gone"
echo "NetworkWatcherRG has been left in place on purpose."
