#!/usr/bin/env bash
# =============================================================================
# Project 14 - Cleanup / teardown
# Deletes rg-az104-project14: Application Gateway, public IP, WAF policy,
# VMs, disks, NICs, NSG and VNet.
#
# NetworkWatcherRG is deliberately NOT touched: it's Azure-managed and free.
# =============================================================================
set -euo pipefail

RG="rg-az104-project14"

if [[ "$(az group exists --name "$RG")" != "true" ]]; then
  echo "Resource group $RG does not exist. Nothing to delete."; exit 0
fi

echo "Resources that will be DELETED:"
az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table

read -r -p "Type the resource group name ($RG) to confirm deletion: " CONFIRM
[[ "$CONFIRM" == "$RG" ]] || { echo "Confirmation did not match. Aborting."; exit 1; }

az group delete --name "$RG" --yes --no-wait \
  --force-deletion-types Microsoft.Compute/virtualMachines
echo "Deletion started (10-20 minutes; the Application Gateway is the slowest). Check with:"
echo "  az group exists --name $RG     # 'false' when it's gone"
echo "NetworkWatcherRG has been left in place on purpose."
