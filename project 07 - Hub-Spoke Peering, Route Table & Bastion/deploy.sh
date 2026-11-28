#!/usr/bin/env bash
# =============================================================================
# Project 07 - Hub-Spoke Peering, Route Table & Bastion
# Primary deployment method: Azure CLI (Bash)
#
# Builds (region East US 2, ALL in rg-az104-project07):
#   - NSGs nsg-hub, nsg-spoke1, nsg-spoke2 (ICMP from 10.0.0.0/8, SSH from Bastion subnet)
#   - VNets: vnet-hub 10.0.0.0/16 (snet-shared + AzureBastionSubnet)
#            vnet-spoke1 10.10.0.0/16, vnet-spoke2 10.20.0.0/16 (snet-workload)
#   - Peerings hub<->spoke1 and hub<->spoke2 (allow forwarded traffic) - NO spoke1<->spoke2
#   - Route tables rt-spoke1 / rt-spoke2 (routes via 10.0.1.4) - created but NOT attached
#   - VMs: vm-router 10.0.1.4 (IP forwarding ON inside Linux via cloud-init),
#          vm-spoke1 10.10.1.4, vm-spoke2 10.20.1.4 - no public IPs
#   - Network Watcher enabled in East US 2 (NetworkWatcherRG)
#
# The "before" state is deliberate: test-hubspoke.sh proves spoke-to-spoke fails,
# then attaches the route tables and enables NIC IP forwarding.
#
# COST: ~$0.29/hour for the 3 VMs. Bastion is separate (./bastion.sh).
# Overrides:  VM_SIZE=Standard_D2als_v6 ./deploy.sh
# Safe to re-run: existing resources are reused.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

RG="rg-az104-project07"
LOCATION="eastus2"
IMAGE="Ubuntu2404"
ADMIN_USER="azureuser"
SHUTDOWN_UTC="${SHUTDOWN_UTC:-2100}"   # 2100 UTC = 22:00 CET (late enough to finish)
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project07)

if [[ -n "${VM_SIZE:-}" ]]; then SIZE_CANDIDATES=("$VM_SIZE"); else
  SIZE_CANDIDATES=(Standard_D2s_v3 Standard_D2als_v6); fi

CLOUD_INIT="$SCRIPT_DIR/scripts/cloud-init-router.yaml"
[[ -f "$CLOUD_INIT" ]] || { echo "Missing file: $CLOUD_INIT"; exit 1; }
if LC_ALL=C grep -q '[^ -~[:space:]]' "$CLOUD_INIT"; then
  echo "ERROR: $CLOUD_INIT contains non-ASCII characters."; exit 1
fi

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

# ----------------------------- Pre-flight ------------------------------------
echo ">> Checking your Azure login..."
if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
echo "   Using subscription: $(az account show --query name --output tsv)"

# ----------------------------- 1. Resource group + Network Watcher -----------
echo ">> [1/7] Resource group $RG and Network Watcher"
az group create --name "$RG" --location "$LOCATION" --tags "${TAGS[@]}" --output none
# Network Watcher lives in NetworkWatcherRG (Azure-managed). Recreate it if missing.
if [[ "$(az group exists --name NetworkWatcherRG)" != "true" ]]; then
  az group create --name NetworkWatcherRG --location "$LOCATION" --output none
fi
az network watcher configure --resource-group NetworkWatcherRG \
  --locations "$LOCATION" --enabled true --output none
echo "   + Network Watcher enabled in $LOCATION (NetworkWatcherRG)"

# ----------------------------- 2. NSGs ---------------------------------------
echo ">> [2/7] NSGs"
for NSG in nsg-hub nsg-spoke1 nsg-spoke2; do
  az network nsg create -g "$RG" -n "$NSG" -l "$LOCATION" --tags "${TAGS[@]}" --output none
  az network nsg rule create -g "$RG" --nsg-name "$NSG" -n Allow-ICMP-Internal \
    --priority 100 --direction Inbound --access Allow --protocol Icmp \
    --source-address-prefixes 10.0.0.0/8 --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges '*' --output none
  az network nsg rule create -g "$RG" --nsg-name "$NSG" -n Allow-SSH-Bastion \
    --priority 110 --direction Inbound --access Allow --protocol Tcp \
    --source-address-prefixes 10.0.254.0/26 --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges 22 --output none
  az network nsg rule create -g "$RG" --nsg-name "$NSG" -n Deny-VNet-Inbound \
    --priority 4000 --direction Inbound --access Deny --protocol '*' \
    --source-address-prefixes VirtualNetwork --source-port-ranges '*' \
    --destination-address-prefixes '*' --destination-port-ranges '*' --output none
  echo "   + $NSG: [100] ICMP from 10.0.0.0/8, [110] SSH from Bastion subnet, [4000] Deny VNet"
done

# ----------------------------- 3. VNets --------------------------------------
echo ">> [3/7] VNets (non-overlapping address spaces)"
az network vnet create -g "$RG" -n vnet-hub -l "$LOCATION" --address-prefixes 10.0.0.0/16 \
  --tags "${TAGS[@]}" --output none
az network vnet subnet create -g "$RG" --vnet-name vnet-hub -n snet-shared \
  --address-prefixes 10.0.1.0/24 --network-security-group nsg-hub \
  --default-outbound-access false --output none
az network vnet subnet create -g "$RG" --vnet-name vnet-hub -n AzureBastionSubnet \
  --address-prefixes 10.0.254.0/26 --output none
for N in 1 2; do
  PFX="10.${N}0"
  az network vnet create -g "$RG" -n "vnet-spoke$N" -l "$LOCATION" --address-prefixes "$PFX.0.0/16" \
    --tags "${TAGS[@]}" --output none
  az network vnet subnet create -g "$RG" --vnet-name "vnet-spoke$N" -n snet-workload \
    --address-prefixes "$PFX.1.0/24" --network-security-group "nsg-spoke$N" \
    --default-outbound-access false --output none
done
echo "   + vnet-hub 10.0.0.0/16, vnet-spoke1 10.10.0.0/16, vnet-spoke2 10.20.0.0/16"

# ----------------------------- 4. Peerings -----------------------------------
echo ">> [4/7] Peerings hub<->spoke1 and hub<->spoke2 (none between the spokes)"
peer() {  # peer <local-vnet> <remote-vnet> <name>
  az network vnet peering create -g "$RG" -n "$3" --vnet-name "$1" --remote-vnet "$2" \
    --allow-vnet-access true --allow-forwarded-traffic true --output none
  echo "   + $3"
}
peer vnet-hub    vnet-spoke1 peer-hub-to-spoke1
peer vnet-spoke1 vnet-hub    peer-spoke1-to-hub
peer vnet-hub    vnet-spoke2 peer-hub-to-spoke2
peer vnet-spoke2 vnet-hub    peer-spoke2-to-hub

# ----------------------------- 5. Route tables (NOT attached yet) ------------
echo ">> [5/7] Route tables (created, NOT attached - test-hubspoke.sh attaches them)"
az network route-table create -g "$RG" -n rt-spoke1 -l "$LOCATION" --tags "${TAGS[@]}" --output none
az network route-table route create -g "$RG" --route-table-name rt-spoke1 -n to-spoke2-via-hub \
  --address-prefix 10.20.0.0/16 --next-hop-type VirtualAppliance --next-hop-ip-address 10.0.1.4 --output none
az network route-table create -g "$RG" -n rt-spoke2 -l "$LOCATION" --tags "${TAGS[@]}" --output none
az network route-table route create -g "$RG" --route-table-name rt-spoke2 -n to-spoke1-via-hub \
  --address-prefix 10.10.0.0/16 --next-hop-type VirtualAppliance --next-hop-ip-address 10.0.1.4 --output none
echo "   + rt-spoke1: 10.20.0.0/16 -> VirtualAppliance 10.0.1.4"
echo "   + rt-spoke2: 10.10.0.0/16 -> VirtualAppliance 10.0.1.4"

# ----------------------------- 6. VMs ----------------------------------------
vm_exists() { az vm show -g "$RG" -n "$1" --output none 2>/dev/null; }
show_error() {
  local found
  found=$(grep -oE '"code": ?"[A-Za-z]+"|"message": ?"[^"]{0,300}|Message: .{0,300}' "$1" \
    | grep -v 'DeploymentFailed\|At least one resource deployment' | sort -u | head -8 || true)
  # shellcheck disable=SC2001
  if [[ -n "$found" ]]; then sed 's/^/     /' <<<"$found"; else tail -n 10 "$1" | sed 's/^/     /'; fi
}
create_vm() {  # create_vm <name> <vnet> <subnet> <ip> [extra args]
  local name=$1 vnet=$2 subnet=$3 ip=$4 size disk
  shift 4
  if vm_exists "$name"; then echo "   $name already exists - reusing it"; return 0; fi
  for size in "${SIZE_CANDIDATES[@]}"; do
    disk=(); [[ "$size" == *_v6 ]] && disk=(--disk-controller-type NVMe)
    echo "   creating $name ($size)..."
    if az vm create -g "$RG" -n "$name" -l "$LOCATION" \
        --image "$IMAGE" --size "$size" "${disk[@]}" \
        --security-type TrustedLaunch --enable-secure-boot true --enable-vtpm true \
        --vnet-name "$vnet" --subnet "$subnet" --private-ip-address "$ip" \
        --public-ip-address "" --nsg "" \
        --admin-username "$ADMIN_USER" --generate-ssh-keys \
        --storage-sku Standard_LRS --os-disk-delete-option Delete --nic-delete-option Delete \
        --tags "${TAGS[@]}" "$@" --output none > "$WORKDIR/$name.log" 2>&1; then
      echo "   + $name ($ip, $size)"; return 0
    fi
    if grep -qiE "SkuNotAvailable|QuotaExceeded|OperationNotAllowed|exceeding approved|not available" "$WORKDIR/$name.log"; then
      echo "     $size not available / over quota - trying the next size"; continue
    fi
    echo "   x $name failed:"; show_error "$WORKDIR/$name.log"; exit 1
  done
  echo "   x $name: no size worked (${SIZE_CANDIDATES[*]})"; show_error "$WORKDIR/$name.log"; exit 1
}

echo ">> [6/7] VMs (vm-router first so it gets 10.0.1.4) - 2-3 minutes each"
create_vm vm-router vnet-hub    snet-shared   10.0.1.4  --custom-data "$CLOUD_INIT"
create_vm vm-spoke1 vnet-spoke1 snet-workload 10.10.1.4
create_vm vm-spoke2 vnet-spoke2 snet-workload 10.20.1.4

# ----------------------------- 7. Boot diagnostics + auto-shutdown -----------
echo ">> [7/7] Boot diagnostics and auto-shutdown (${SHUTDOWN_UTC} UTC)"
for VM in vm-router vm-spoke1 vm-spoke2; do
  az vm boot-diagnostics enable -g "$RG" -n "$VM" --output none
  az vm auto-shutdown -g "$RG" -n "$VM" --time "$SHUTDOWN_UTC" --output none
done

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================== VERIFICATION ========================"
echo ">> VNets:"
az network vnet list -g "$RG" --query "[].{Name:name, AddressSpace:addressSpace.addressPrefixes[0], Location:location, Subnets:join(', ', subnets[].name)}" -o table
echo ""
echo ">> Peerings (no spoke1<->spoke2 peering - by design):"
for V in vnet-hub vnet-spoke1 vnet-spoke2; do
  az network vnet peering list -g "$RG" --vnet-name "$V" \
    --query "[].{VNet:'$V', Peering:name, State:peeringState, Sync:peeringSyncLevel, Forwarded:allowForwardedTraffic}" -o tsv
done | column -t
echo ""
echo ">> Route tables (routes, and attached subnets - should be NONE yet):"
for RT in rt-spoke1 rt-spoke2; do
  az network route-table route list -g "$RG" --route-table-name "$RT" \
    --query "[].{RouteTable:'$RT', Route:name, Prefix:addressPrefix, NextHop:nextHopType, NextHopIP:nextHopIpAddress}" -o tsv
  N=$(az network route-table show -g "$RG" -n "$RT" --query "length(subnets || \`[]\`)" -o tsv)
  echo "    $RT attached to $N subnet(s)"
done | column -t
echo ""
echo ">> VMs (no public IPs):"
az vm list -g "$RG" --show-details \
  --query "[].{Name:name, Size:hardwareProfile.vmSize, PrivateIP:privateIps, PublicIP:publicIps, State:powerState}" -o table
echo ""
ROUTER_NIC=$(az vm show -g "$RG" -n vm-router --query "networkProfile.networkInterfaces[0].id" -o tsv)
echo ">> vm-router NIC IP forwarding (Azure setting): $(az network nic show --ids "$ROUTER_NIC" --query enableIPForwarding -o tsv)  (false = deliberate 'before' state)"
echo ""
echo "Next:"
echo "  ./test-hubspoke.sh   - Tests 1-7 (before/after routing)"
echo "  ./bastion.sh create  - Test 8 via the portal, then ./bastion.sh delete"
echo "  ./cleanup.sh         - delete everything"
