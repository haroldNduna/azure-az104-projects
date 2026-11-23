#!/usr/bin/env bash
# =============================================================================
# Project 07 - Azure Bastion (Basic) for Test 8
#
#   ./bastion.sh create   - creates pip-bastion + bas-hub in vnet-hub (5-10 min)
#   ./bastion.sh delete   - deletes them again (stops the extra ~$0.20/hour)
#
# Basic is the cheapest tier that reaches VMs in PEERED VNets (Developer can't).
# Bastion and its public IP must use the SAME zone configuration (both zone 1)
# - a mismatch caused "ResourceUsesPublicIPAddressesFromDifferentZones" in the
# portal build.
# =============================================================================
set -euo pipefail

RG="rg-az104-project07"
LOCATION="eastus2"
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project07)

# Install the bastion CLI extension automatically if needed
az config set extension.use_dynamic_install=yes_without_prompt --only-show-errors >/dev/null 2>&1 || true

case "${1:-}" in
  create)
    echo ">> Creating Standard public IP pip-bastion (zone 1)..."
    az network public-ip create -g "$RG" -n pip-bastion -l "$LOCATION" \
      --sku Standard --allocation-method Static --zone 1 --tags "${TAGS[@]}" --output none
    echo ">> Creating Bastion bas-hub (Basic, zone 1) in vnet-hub - this takes 5-10 minutes..."
    az network bastion create -g "$RG" -n bas-hub -l "$LOCATION" --sku Basic \
      --vnet-name vnet-hub --public-ip-address pip-bastion --zones 1 \
      --tags "${TAGS[@]}" --output none
    az network bastion show -g "$RG" -n bas-hub \
      --query "{Name:name, Sku:sku.name, State:provisioningState, Zones:join(',', zones || \`[]\`)}" -o table
    echo ""
    echo "Bastion is ready. Test 8 in the portal:"
    echo "  vm-spoke2 -> Connect -> Connect via Bastion"
    echo "  Authentication: SSH Private Key from Local File, user azureuser, key = your private key"
    echo "  (the CLI build used ~/.ssh/id_rsa - upload that file)"
    echo "  In the browser terminal: hostname; ip -4 addr show | grep inet; ping -c 3 10.10.1.4"
    echo ""
    echo "Then run: ./bastion.sh delete"
    ;;
  delete)
    echo ">> Deleting Bastion bas-hub (a few minutes)..."
    az network bastion delete -g "$RG" -n bas-hub 2>/dev/null || echo "   (bas-hub not found)"
    echo ">> Deleting pip-bastion..."
    az network public-ip delete -g "$RG" -n pip-bastion 2>/dev/null || echo "   (pip-bastion not found)"
    echo "Done - Bastion charges stopped."
    ;;
  *)
    echo "Usage: ./bastion.sh create | delete"; exit 1 ;;
esac
