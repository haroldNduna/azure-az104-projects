#!/usr/bin/env bash
# =============================================================================
# Project 08 - Azure DNS (Private & Public Zones)
# Primary deployment method: Azure CLI (Bash)
#
# Builds the "BEFORE" state (region East US 2, ALL in rg-az104-project08):
#   - nsg-p08 (default rules only - AllowVnetInBound also covers peered VNets)
#   - vnet-hub    10.0.0.0/16   snet-shared   10.0.1.0/24
#     vnet-spoke1 10.10.0.0/16  snet-workload 10.10.1.0/24
#     vnet-spoke2 10.20.0.0/16  snet-workload 10.20.1.0/24
#   - peerings hub <-> spoke1, hub <-> spoke2 (allow access, no forwarding)
#   - public zone  haroldnduna-az104lab.com: www (A), app (CNAME), @ (TXT)
#   - private zone az104.internal linked to:
#       vnet-hub    (auto-registration ON)
#       vnet-spoke2 (resolution only)
#       vnet-spoke1 NOT linked - test-dns.sh links it and proves the difference
#   - vm-hub 10.0.1.4 and vm-spoke1 10.10.1.4 (no public IPs)
#
# COST: VNets, NSG and peerings are free (peering bills per GB only).
#       Each DNS zone ~$0.50/month, charged per day (~$0.02/day).
#       VMs ~$0.10/hour each FROM THE MOMENT THEY EXIST.
#       Run ./test-dns.sh straight after, then ./cleanup.sh.
#
# Overrides:  VM_SIZE=Standard_D2als_v6 ./deploy.sh
#             PUBLIC_ZONE=my-made-up-name.com ./deploy.sh
# Safe to re-run: existing resources are reused.
# =============================================================================
set -euo pipefail

RG="rg-az104-project08"
LOCATION="eastus2"
IMAGE="Ubuntu2404"
ADMIN_USER="azureuser"
NSG="nsg-p08"
PUBLIC_ZONE="${PUBLIC_ZONE:-haroldnduna-az104lab.com}"
PRIVATE_ZONE="az104.internal"
SHUTDOWN_UTC="${SHUTDOWN_UTC:-2100}"   # 2100 UTC = 22:00 CET
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project08)

# size[:zone] - tried in order until one works (quota / regional availability)
if [[ -n "${VM_SIZE:-}" ]]; then SIZE_CANDIDATES=("$VM_SIZE"); else
  SIZE_CANDIDATES=(Standard_D2s_v3 Standard_D2als_v6 Standard_D2als_v6:1); fi

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

show_error() {
  local found
  found=$(grep -oE '"code": ?"[A-Za-z]+"|"message": ?"[^"]{0,300}|Message: .{0,300}|ERROR: .{0,300}' "$1" \
    | grep -v 'DeploymentFailed\|At least one resource deployment' | sort -u | head -8 || true)
  # shellcheck disable=SC2001
  if [[ -n "$found" ]]; then sed 's/^/     /' <<<"$found"; else tail -n 10 "$1" | sed 's/^/     /'; fi
}

# ----------------------------- Pre-flight ------------------------------------
echo ">> Checking your Azure login..."
if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
echo "   Using subscription: $(az account show --query name --output tsv)"
USED=$(az vm list-usage -l "$LOCATION" --query "[?name.value=='cores'].currentValue | [0]" -o tsv)
LIMIT=$(az vm list-usage -l "$LOCATION" --query "[?name.value=='cores'].limit | [0]" -o tsv)
echo "   Regional vCPUs in $LOCATION: $USED used of $LIMIT (this project needs 4)"

# ----------------------------- 1. Resource group -----------------------------
echo ">> [1/8] Resource group $RG"
az group create --name "$RG" --location "$LOCATION" --tags "${TAGS[@]}" --output none

# ----------------------------- 2. NSG ----------------------------------------
echo ">> [2/8] $NSG (default rules only)"
az network nsg create -g "$RG" -n "$NSG" -l "$LOCATION" --tags "${TAGS[@]}" --output none
echo "   + AllowVnetInBound (65000) covers the peered VNets, so ping works between them"

# ----------------------------- 3. VNets --------------------------------------
echo ">> [3/8] vnet-hub, vnet-spoke1, vnet-spoke2 (one subnet each, $NSG attached)"
make_vnet() {  # make_vnet <vnet> <space> <subnet> <prefix>
  az network vnet create -g "$RG" -n "$1" -l "$LOCATION" --address-prefixes "$2" \
    --subnet-name "$3" --subnet-prefixes "$4" --network-security-group "$NSG" \
    --tags "${TAGS[@]}" --output none
  echo "   + $1 $2  ->  $3 $4"
}
make_vnet vnet-hub    10.0.0.0/16  snet-shared   10.0.1.0/24
make_vnet vnet-spoke1 10.10.0.0/16 snet-workload 10.10.1.0/24
make_vnet vnet-spoke2 10.20.0.0/16 snet-workload 10.20.1.0/24

# ----------------------------- 4. Peerings -----------------------------------
echo ">> [4/8] Peerings hub <-> spokes (one per direction, allow access)"
peer() {  # peer <name> <from> <to>
  if ! az network vnet peering show -g "$RG" --vnet-name "$2" -n "$1" --output none 2>/dev/null; then
    az network vnet peering create -g "$RG" -n "$1" --vnet-name "$2" --remote-vnet "$3" \
      --allow-vnet-access true --output none
  fi
  echo "   + $1"
}
peer peer-hub-to-spoke1 vnet-hub    vnet-spoke1
peer peer-spoke1-to-hub vnet-spoke1 vnet-hub
peer peer-hub-to-spoke2 vnet-hub    vnet-spoke2
peer peer-spoke2-to-hub vnet-spoke2 vnet-hub

# ----------------------------- 5. Public DNS zone ----------------------------
echo ">> [5/8] Public zone $PUBLIC_ZONE (~\$0.02/day)"
az network dns zone create -g "$RG" -n "$PUBLIC_ZONE" --tags "${TAGS[@]}" --output none
if ! az network dns record-set a show -g "$RG" -z "$PUBLIC_ZONE" -n www --output none 2>/dev/null; then
  az network dns record-set a add-record -g "$RG" -z "$PUBLIC_ZONE" -n www -a 203.0.113.10 --output none
fi
az network dns record-set cname set-record -g "$RG" -z "$PUBLIC_ZONE" -n app -c "www.$PUBLIC_ZONE" --output none
if ! az network dns record-set txt show -g "$RG" -z "$PUBLIC_ZONE" -n @ --output none 2>/dev/null; then
  az network dns record-set txt add-record -g "$RG" -z "$PUBLIC_ZONE" -n @ -v "az104-project08-verification" --output none
fi
echo "   + www A 203.0.113.10   app CNAME www.$PUBLIC_ZONE   @ TXT az104-project08-verification"

# ----------------------------- 6. Private DNS zone ---------------------------
echo ">> [6/8] Private zone $PRIVATE_ZONE (~\$0.02/day)"
az network private-dns zone create -g "$RG" -n "$PRIVATE_ZONE" --tags "${TAGS[@]}" --output none
link() {  # link <name> <vnet> <true|false>
  if ! az network private-dns link vnet show -g "$RG" -z "$PRIVATE_ZONE" -n "$1" --output none 2>/dev/null; then
    az network private-dns link vnet create -g "$RG" -z "$PRIVATE_ZONE" -n "$1" \
      --virtual-network "$2" --registration-enabled "$3" --tags "${TAGS[@]}" --output none
  fi
}
link link-hub    vnet-hub    true
link link-spoke2 vnet-spoke2 false
echo "   + link-hub -> vnet-hub (auto-registration)   link-spoke2 -> vnet-spoke2 (resolution only)"
echo "   + vnet-spoke1 deliberately NOT linked yet"

# ----------------------------- 7. VMs ----------------------------------------
vm_exists() { az vm show -g "$RG" -n "$1" --output none 2>/dev/null; }
create_vm() {  # create_vm <name> <vnet> <subnet> <ip>
  local name=$1 vnet=$2 subnet=$3 ip=$4 cand size zone extra
  if vm_exists "$name"; then echo "   $name already exists - reusing it"; return 0; fi
  for cand in "${SIZE_CANDIDATES[@]}"; do
    size=${cand%%:*}; zone=""; [[ "$cand" == *:* ]] && zone=${cand##*:}
    extra=(); [[ "$size" == *_v6 ]] && extra+=(--disk-controller-type NVMe)
    [[ -n "$zone" ]] && extra+=(--zone "$zone")
    echo "   creating $name ($size${zone:+, zone $zone})..."
    if az vm create -g "$RG" -n "$name" -l "$LOCATION" \
        --image "$IMAGE" --size "$size" "${extra[@]}" \
        --security-type TrustedLaunch --enable-secure-boot true --enable-vtpm true \
        --vnet-name "$vnet" --subnet "$subnet" --private-ip-address "$ip" \
        --public-ip-address "" --nsg "" \
        --admin-username "$ADMIN_USER" --generate-ssh-keys \
        --storage-sku StandardSSD_LRS --os-disk-delete-option Delete --nic-delete-option Delete \
        --tags "${TAGS[@]}" --output none > "$WORKDIR/$name.log" 2>&1; then
      echo "   + $name ($ip, $size)"; return 0
    fi
    if grep -qiE "SkuNotAvailable|QuotaExceeded|OperationNotAllowed|exceeding approved|not available|Zonal" "$WORKDIR/$name.log"; then
      echo "     $cand not available / over quota - trying the next option"; continue
    fi
    echo "   x $name failed:"; show_error "$WORKDIR/$name.log"; exit 1
  done
  echo "   x $name: nothing worked (${SIZE_CANDIDATES[*]})"; show_error "$WORKDIR/$name.log"; exit 1
}

echo ">> [7/8] VMs (vm-hub first so it gets 10.0.1.4) - COST: CHARGING STARTS NOW. 2-3 minutes each"
create_vm vm-hub    vnet-hub    snet-shared   10.0.1.4
create_vm vm-spoke1 vnet-spoke1 snet-workload 10.10.1.4
for VM in vm-hub vm-spoke1; do
  az vm boot-diagnostics enable -g "$RG" -n "$VM" --output none
  az vm auto-shutdown -g "$RG" -n "$VM" --time "$SHUTDOWN_UTC" --output none
done
echo "   + boot diagnostics on, auto-shutdown ${SHUTDOWN_UTC} UTC"

# ----------------------------- 8. Auto-registration --------------------------
echo ">> [8/8] Waiting for vm-hub to auto-register in $PRIVATE_ZONE..."
for i in $(seq 1 12); do
  if az network private-dns record-set a show -g "$RG" -z "$PRIVATE_ZONE" -n vm-hub --output none 2>/dev/null; then
    echo "   + vm-hub registered itself"; break
  fi
  echo "   waiting ($i/12)..."; sleep 10
done

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================== VERIFICATION ========================"
echo ">> VNets and subnets:"
az network vnet list -g "$RG" \
  --query "[].{VNet:name, AddressSpace:addressSpace.addressPrefixes[0], Subnet:subnets[0].name, Prefix:subnets[0].addressPrefix || subnets[0].addressPrefixes[0], NumSubnets:length(subnets)}" -o table
echo ""
echo ">> Peerings on vnet-hub (no spoke-to-spoke peering):"
az network vnet peering list -g "$RG" --vnet-name vnet-hub \
  --query "[].{Peering:name, State:peeringState, Sync:peeringSyncLevel, Access:allowVirtualNetworkAccess, Forwarded:allowForwardedTraffic}" -o table
echo ""
echo ">> Public zone name servers (a registrar would point the domain here = delegation):"
# shellcheck disable=SC2001
az network dns zone show -g "$RG" -n "$PUBLIC_ZONE" --query "nameServers" -o tsv | sed 's/^/   /'
echo ""
echo ">> Public zone records:"
az network dns record-set list -g "$RG" -z "$PUBLIC_ZONE" \
  --query "[].{Name:name, Type:type, TTL:TTL}" -o table | sed 's|Microsoft.Network/dnszones/||'
echo ""
echo ">> Private zone links:"
az network private-dns link vnet list -g "$RG" -z "$PRIVATE_ZONE" \
  --query "[].{Link:name, AutoRegistration:registrationEnabled, State:virtualNetworkLinkState}" -o table
echo ""
echo ">> Private zone A records (vm-spoke1 should NOT be here yet):"
az network private-dns record-set list -g "$RG" -z "$PRIVATE_ZONE" \
  --query "[?type=='Microsoft.Network/privateDnsZones/A'].{Name:name, IP:aRecords[0].ipv4Address, AutoRegistered:isAutoRegistered}" -o table
echo ""
echo ">> VMs (no public IPs):"
az vm list -g "$RG" --show-details \
  --query "[].{Name:name, Size:hardwareProfile.vmSize, PrivateIP:privateIps, PublicIP:publicIps, State:powerState}" -o table
echo ""
echo "Next:"
echo "  ./test-dns.sh   - public lookups, auto-registration, before/after linking spoke1, manual records"
echo "  ./cleanup.sh    - delete everything AS SOON AS the screenshots are done"
