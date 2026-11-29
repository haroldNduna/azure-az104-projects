#!/usr/bin/env bash
# =============================================================================
# Project 08 - Cleanup / teardown
#   1. Deletes the VMs FIRST and shows that their auto-registered DNS records
#      disappear with them (the manual records web and db stay).
#   2. Deletes rg-az104-project08: DNS zones, links, records, VNets, peerings, NSG.
#
# NetworkWatcherRG is deliberately NOT touched: it's Azure-managed and free.
# =============================================================================
set -euo pipefail

RG="rg-az104-project08"
PRIVATE_ZONE="az104.internal"

if [[ "$(az group exists --name "$RG")" != "true" ]]; then
  echo "Resource group $RG does not exist. Nothing to delete."; exit 0
fi

echo "Resources that will be DELETED:"
az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table

read -r -p "Type the resource group name ($RG) to confirm deletion: " CONFIRM
[[ "$CONFIRM" == "$RG" ]] || { echo "Confirmation did not match. Aborting."; exit 1; }

records() {
  az network private-dns record-set list -g "$RG" -z "$PRIVATE_ZONE" \
    --query "[?name!='@'].{Name:name, Type:type, AutoRegistered:isAutoRegistered}" -o table 2>/dev/null \
    | sed 's|Microsoft.Network/privateDnsZones/||' || true
}

echo ""
echo ">> Private zone records BEFORE deleting the VMs:"
records

VMS=$(az vm list -g "$RG" --query "[].id" -o tsv)
if [[ -n "$VMS" ]]; then
  echo ""
  echo ">> Deleting the VMs (OS disks and NICs go with them) - VM charges stop..."
  # shellcheck disable=SC2086
  az vm delete --ids $VMS --yes --force-deletion true --output none
  echo "   + VMs deleted. Disks left: $(az disk list -g "$RG" --query "length(@)" -o tsv)"
  sleep 30
fi

echo ""
echo ">> Private zone records AFTER deleting the VMs (auto-registered records removed by Azure):"
records

echo ""
az group delete --name "$RG" --yes --no-wait
echo "Deletion started (5-10 minutes). Check with:"
echo "  az group exists --name $RG     # 'false' when it's gone"
echo "NetworkWatcherRG has been left in place on purpose."
