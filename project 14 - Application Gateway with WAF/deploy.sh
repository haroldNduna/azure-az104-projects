#!/usr/bin/env bash
# =============================================================================
# Project 14 - Application Gateway with WAF
# Primary deployment method: Azure CLI (Bash)
#
# Builds (region East US 2, ALL in rg-az104-project14):
#   - nsg-web: HTTP (80) only from the gateway subnet 10.14.0.0/24
#   - vnet-p14 10.14.0.0/16
#       snet-appgw 10.14.0.0/24  (dedicated to the Application Gateway, no NSG)
#       snet-web   10.14.1.0/24  (private subnet, nsg-web)
#   - WAF policy wafp-p14: Prevention mode, managed rule set,
#       custom rule BlockBadBot (User-Agent contains "badbot", Lowercase transform)
#   - vm-images 10.14.1.4 and vm-api 10.14.1.5 (no public IPs, cloud-init web server)
#   - pip-appgw (Standard, static, zone-redundant)
#   - agw-p14 (WAF_v2, autoscale 0-2, zones 1-3) with path-based routing:
#       /images/* -> vm-images   /api/* -> vm-api   anything else -> vm-images
#
# COST: VMs ~$0.20/hour together. The Application Gateway WAF_v2 costs
#       ~$0.45/hour + capacity units FROM THE MOMENT IT EXISTS.
#       Run ./test-waf.sh straight after, then ./cleanup.sh.
#
# Overrides:  VM_SIZE=Standard_D2als_v6 ./deploy.sh
# Safe to re-run: existing resources are reused.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

RG="rg-az104-project14"
LOCATION="eastus2"
IMAGE="Ubuntu2404"
ADMIN_USER="azureuser"
VNET="vnet-p14"
POLICY="wafp-p14"
AGW="agw-p14"
PIP="pip-appgw"
SHUTDOWN_UTC="${SHUTDOWN_UTC:-2100}"   # 2100 UTC = 22:00 CET
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project14)

# size[:zone] - tried in order until one works (quota / regional availability)
if [[ -n "${VM_SIZE:-}" ]]; then SIZE_CANDIDATES=("$VM_SIZE"); else
  SIZE_CANDIDATES=(Standard_D2s_v3 Standard_D2als_v6 Standard_D2als_v6:1); fi

CLOUD_INIT="$SCRIPT_DIR/scripts/cloud-init-web.yaml"
[[ -f "$CLOUD_INIT" ]] || { echo "Missing file: $CLOUD_INIT"; exit 1; }
if LC_ALL=C grep -q '[^ -~[:space:]]' "$CLOUD_INIT"; then
  echo "ERROR: $CLOUD_INIT contains non-ASCII characters."; exit 1
fi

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

# ----------------------------- 1. Resource group -----------------------------
echo ">> [1/8] Resource group $RG"
az group create --name "$RG" --location "$LOCATION" --tags "${TAGS[@]}" --output none

# ----------------------------- 2. NSG ----------------------------------------
echo ">> [2/8] nsg-web (HTTP only from the gateway subnet)"
az network nsg create -g "$RG" -n nsg-web -l "$LOCATION" --tags "${TAGS[@]}" --output none
az network nsg rule create -g "$RG" --nsg-name nsg-web -n Allow-HTTP-From-AppGw \
  --priority 100 --direction Inbound --access Allow --protocol Tcp \
  --source-address-prefixes 10.14.0.0/24 --source-port-ranges '*' \
  --destination-address-prefixes '*' --destination-port-ranges 80 --output none
az network nsg rule create -g "$RG" --nsg-name nsg-web -n Deny-VNet-Inbound \
  --priority 4000 --direction Inbound --access Deny --protocol '*' \
  --source-address-prefixes VirtualNetwork --source-port-ranges '*' \
  --destination-address-prefixes '*' --destination-port-ranges '*' --output none
echo "   + [100] Allow TCP 80 from 10.14.0.0/24   [4000] Deny VirtualNetwork"

# ----------------------------- 3. VNet ---------------------------------------
echo ">> [3/8] $VNET with snet-appgw and snet-web"
az network vnet create -g "$RG" -n "$VNET" -l "$LOCATION" --address-prefixes 10.14.0.0/16 \
  --tags "${TAGS[@]}" --output none
az network vnet subnet create -g "$RG" --vnet-name "$VNET" -n snet-appgw \
  --address-prefixes 10.14.0.0/24 --output none
az network vnet subnet create -g "$RG" --vnet-name "$VNET" -n snet-web \
  --address-prefixes 10.14.1.0/24 --network-security-group nsg-web \
  --default-outbound-access false --output none
echo "   + snet-appgw 10.14.0.0/24 (dedicated, no NSG)   snet-web 10.14.1.0/24 (private, nsg-web)"

# ----------------------------- 4. WAF policy ---------------------------------
echo ">> [4/8] WAF policy $POLICY (Prevention + custom rule BlockBadBot)"
if ! az network application-gateway waf-policy show -g "$RG" -n "$POLICY" --output none 2>/dev/null; then
  # Microsoft Default Rule Set 2.1 (the portal default); fall back to OWASP 3.2
  if ! az network application-gateway waf-policy create -g "$RG" -n "$POLICY" -l "$LOCATION" \
      --type Microsoft_DefaultRuleSet --version 2.1 --tags "${TAGS[@]}" --output none 2>"$WORKDIR/waf.log"; then
    az network application-gateway waf-policy create -g "$RG" -n "$POLICY" -l "$LOCATION" \
      --type OWASP --version 3.2 --tags "${TAGS[@]}" --output none
  fi
fi
az network application-gateway waf-policy policy-setting update -g "$RG" --policy-name "$POLICY" \
  --mode Prevention --state Enabled --request-body-check true --output none

if ! az network application-gateway waf-policy custom-rule show -g "$RG" --policy-name "$POLICY" \
    -n BlockBadBot --output none 2>/dev/null; then
  # The CLI syntax for match conditions differs between versions - try each form in turn.
  CONDS=(
    '[{"match-variables":[{"variable-name":"RequestHeaders","selector":"User-Agent"}],"operator":"Contains","match-values":["badbot"],"transforms":["Lowercase"]}]'
    '[{"matchVariables":[{"variableName":"RequestHeaders","selector":"User-Agent"}],"operator":"Contains","matchValues":["badbot"],"transforms":["Lowercase"]}]'
    '[{"variables":[{"variableName":"RequestHeaders","selector":"User-Agent"}],"operator":"Contains","values":["badbot"],"transforms":["Lowercase"]}]'
  )
  CREATED=no
  for C in "${CONDS[@]}"; do
    if az network application-gateway waf-policy custom-rule create -g "$RG" --policy-name "$POLICY" \
        -n BlockBadBot --priority 10 --rule-type MatchRule --action Block \
        --match-conditions "$C" --output none 2>>"$WORKDIR/rule.log"; then CREATED=yes; break; fi
  done
  if [[ "$CREATED" == no ]]; then   # older CLI: create the rule, then add the condition
    az network application-gateway waf-policy custom-rule create -g "$RG" --policy-name "$POLICY" \
      -n BlockBadBot --priority 10 --rule-type MatchRule --action Block --output none
    az network application-gateway waf-policy custom-rule match-condition add -g "$RG" \
      --policy-name "$POLICY" -n BlockBadBot \
      --match-variables RequestHeaders.User-Agent --operator Contains \
      --values badbot --transforms Lowercase --output none
  fi
fi
VALUE=$(az network application-gateway waf-policy custom-rule show -g "$RG" --policy-name "$POLICY" \
  -n BlockBadBot --query "matchConditions[0].matchValues[0]" -o tsv 2>/dev/null || true)
if [[ "$VALUE" != "badbot" ]]; then
  echo "   ! BlockBadBot match value is '$VALUE' (expected 'badbot'). Fix it in the portal:"
  echo "     $POLICY -> Custom rules -> BlockBadBot -> Match values = badbot -> Save"
fi
echo "   + Prevention mode, managed rules, BlockBadBot (priority 10, Block)"

# ----------------------------- 5. VMs ----------------------------------------
vm_exists() { az vm show -g "$RG" -n "$1" --output none 2>/dev/null; }
create_vm() {  # create_vm <name> <ip>
  local name=$1 ip=$2 cand size zone extra
  if vm_exists "$name"; then echo "   $name already exists - reusing it"; return 0; fi
  for cand in "${SIZE_CANDIDATES[@]}"; do
    size=${cand%%:*}; zone=""; [[ "$cand" == *:* ]] && zone=${cand##*:}
    extra=(); [[ "$size" == *_v6 ]] && extra+=(--disk-controller-type NVMe)
    [[ -n "$zone" ]] && extra+=(--zone "$zone")
    echo "   creating $name ($size${zone:+, zone $zone})..."
    if az vm create -g "$RG" -n "$name" -l "$LOCATION" \
        --image "$IMAGE" --size "$size" "${extra[@]}" \
        --security-type TrustedLaunch --enable-secure-boot true --enable-vtpm true \
        --vnet-name "$VNET" --subnet snet-web --private-ip-address "$ip" \
        --public-ip-address "" --nsg "" \
        --admin-username "$ADMIN_USER" --generate-ssh-keys \
        --storage-sku Standard_LRS --os-disk-delete-option Delete --nic-delete-option Delete \
        --custom-data "$CLOUD_INIT" \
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

echo ">> [5/8] Web servers (vm-images first so it gets 10.14.1.4) - 2-3 minutes each"
create_vm vm-images 10.14.1.4
create_vm vm-api    10.14.1.5
for VM in vm-images vm-api; do
  az vm boot-diagnostics enable -g "$RG" -n "$VM" --output none
  az vm auto-shutdown -g "$RG" -n "$VM" --time "$SHUTDOWN_UTC" --output none
done
echo "   + boot diagnostics on, auto-shutdown ${SHUTDOWN_UTC} UTC"

# ----------------------------- 6. Public IP ----------------------------------
echo ">> [6/8] $PIP (Standard, static, zone-redundant 1-2-3)"
az network public-ip create -g "$RG" -n "$PIP" -l "$LOCATION" --sku Standard \
  --allocation-method Static --zone 1 2 3 --tags "${TAGS[@]}" --output none

# ----------------------------- 7. Application Gateway ------------------------
echo ">> [7/8] $AGW (WAF_v2) - COST: CHARGING STARTS NOW. Takes 5-15 minutes..."
POLICY_ID=$(az network application-gateway waf-policy show -g "$RG" -n "$POLICY" --query id -o tsv)
if ! az network application-gateway show -g "$RG" -n "$AGW" --output none 2>/dev/null; then
  if ! az network application-gateway create -g "$RG" -n "$AGW" -l "$LOCATION" \
      --sku WAF_v2 --min-capacity 0 --max-capacity 2 --zones 1 2 3 \
      --vnet-name "$VNET" --subnet snet-appgw --public-ip-address "$PIP" \
      --waf-policy "$POLICY_ID" \
      --frontend-port 80 --http-settings-port 80 --http-settings-protocol Http \
      --servers 10.14.1.4 --priority 100 \
      --tags "${TAGS[@]}" --output none > "$WORKDIR/agw.log" 2>&1; then
    echo "   x $AGW failed:"; show_error "$WORKDIR/agw.log"; exit 1
  fi
fi
echo "   + $AGW created (default pool appGatewayBackendPool = vm-images, listener on port 80, rule1)"

# ----------------------------- 8. Path-based routing -------------------------
# Every change below is a full update of the gateway (1-3 minutes each).
echo ">> [8/8] Path-based routing: /images/* -> vm-images, /api/* -> vm-api"
SETTINGS="appGatewayBackendHttpSettings"
IMG_POOL="appGatewayBackendPool"

if ! az network application-gateway address-pool show -g "$RG" --gateway-name "$AGW" -n pool-api --output none 2>/dev/null; then
  az network application-gateway address-pool create -g "$RG" --gateway-name "$AGW" \
    -n pool-api --servers 10.14.1.5 --output none
fi
echo "   + backend pool pool-api (10.14.1.5)"

if ! az network application-gateway url-path-map show -g "$RG" --gateway-name "$AGW" -n pathmap-p14 --output none 2>/dev/null; then
  az network application-gateway url-path-map create -g "$RG" --gateway-name "$AGW" -n pathmap-p14 \
    --rule-name images --paths "/images/*" --address-pool "$IMG_POOL" --http-settings "$SETTINGS" \
    --default-address-pool "$IMG_POOL" --default-http-settings "$SETTINGS" --output none
fi
if ! az network application-gateway url-path-map rule show -g "$RG" --gateway-name "$AGW" \
    --path-map-name pathmap-p14 -n api --output none 2>/dev/null; then
  az network application-gateway url-path-map rule create -g "$RG" --gateway-name "$AGW" \
    --path-map-name pathmap-p14 -n api --paths "/api/*" \
    --address-pool pool-api --http-settings "$SETTINGS" --output none
fi
echo "   + URL path map pathmap-p14: /images/* -> $IMG_POOL, /api/* -> pool-api, default -> $IMG_POOL"

RULE_TYPE=$(az network application-gateway rule show -g "$RG" --gateway-name "$AGW" -n rule1 --query ruleType -o tsv)
if [[ "$RULE_TYPE" != "PathBasedRouting" ]]; then
  if ! az network application-gateway rule update -g "$RG" --gateway-name "$AGW" -n rule1 \
      --rule-type PathBasedRouting --url-path-map pathmap-p14 --output none 2>"$WORKDIR/rule1.log"; then
    # Some CLI versions keep the old single pool on the rule - remove it explicitly
    az network application-gateway rule update -g "$RG" --gateway-name "$AGW" -n rule1 \
      --rule-type PathBasedRouting --url-path-map pathmap-p14 \
      --remove backendAddressPool --remove backendHttpSettings --output none
  fi
fi
echo "   + rule1 switched from Basic to PathBasedRouting"

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================== VERIFICATION ========================"
echo ">> VNet and subnets:"
az network vnet subnet list -g "$RG" --vnet-name "$VNET" \
  --query "[].{Subnet:name, Prefix:addressPrefix, HasNSG:networkSecurityGroup!=null, DefaultOutbound:defaultOutboundAccess}" -o table
echo ""
echo ">> nsg-web custom rules:"
az network nsg rule list -g "$RG" --nsg-name nsg-web \
  --query "[].{Priority:priority, Name:name, Source:sourceAddressPrefix, Port:destinationPortRange, Access:access}" -o table
echo ""
echo ">> WAF policy:"
az network application-gateway waf-policy show -g "$RG" -n "$POLICY" \
  --query "{Policy:name, State:policySettings.state, Mode:policySettings.mode, RuleSet:join(' ', [managedRules.managedRuleSets[0].ruleSetType, managedRules.managedRuleSets[0].ruleSetVersion]), CustomRules:join(', ', customRules[].name)}" -o table
echo ""
echo ">> Custom rule BlockBadBot:"
az network application-gateway waf-policy custom-rule show -g "$RG" --policy-name "$POLICY" -n BlockBadBot \
  --query "{Priority:priority, Action:action, Header:matchConditions[0].matchVariables[0].selector, Operator:matchConditions[0].operator, Value:join(',', matchConditions[0].matchValues), Transform:join(',', matchConditions[0].transforms)}" -o table
echo ""
echo ">> VMs (no public IPs):"
az vm list -g "$RG" --show-details \
  --query "[].{Name:name, Size:hardwareProfile.vmSize, PrivateIP:privateIps, PublicIP:publicIps, State:powerState}" -o table
echo ""
echo ">> Application Gateway:"
az network application-gateway show -g "$RG" -n "$AGW" \
  --query "{Name:name, Tier:sku.tier, Min:autoscaleConfiguration.minCapacity, Max:autoscaleConfiguration.maxCapacity, Zones:join(',', zones), State:operationalState}" -o table
echo ""
echo ">> Backend pools:"
az network application-gateway address-pool list -g "$RG" --gateway-name "$AGW" \
  --query "[].{Pool:name, Servers:join(', ', backendAddresses[].ipAddress)}" -o table
echo ""
echo ">> Path rules (pathmap-p14):"
printf '%-8s %-12s %s\n' Rule Paths Pool
az network application-gateway url-path-map show -g "$RG" --gateway-name "$AGW" -n pathmap-p14 \
  --query "pathRules[].[name, join(',', paths), backendAddressPool.id]" -o tsv \
  | awk -F'\t' '{n=split($3,a,"/"); printf "%-8s %-12s %s\n", $1, $2, a[n]}'
echo ""
IP=$(az network public-ip show -g "$RG" -n "$PIP" --query ipAddress -o tsv)
echo ">> Gateway public IP: $IP   (blur it in screenshots)"
echo ""
echo "Next:"
echo "  ./test-waf.sh   - backend health, path routing, WAF tests, Detection vs Prevention"
echo "  ./cleanup.sh    - delete everything AS SOON AS the screenshots are done"
