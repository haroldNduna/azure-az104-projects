#!/usr/bin/env bash
# =============================================================================
# Project 11 - Storage Security
# Primary deployment method: Azure CLI (Bash)
#
# Builds the "BEFORE" state (region East US 2, ALL in rg-az104-project11):
#   - nsg-p11, vnet-p11 10.40.0.0/16: snet-pe 10.40.1.0/24, snet-vm 10.40.2.0/24
#   - storage account stp11hnNNNN: StorageV2, Standard LRS, Hot, HTTPS only, TLS 1.2,
#       no anonymous blob access, no cross-tenant replication, Entra auth by default,
#       soft delete 7 days (blobs, containers, file shares)
#   - YOUR user: Storage Blob Data Contributor + Storage File Data Privileged Contributor
#   - container "documents" (private) with report.txt, invoice-2023.txt, contract-2020.txt
#       uploaded from the "text files" folder next to this script
#   - lifecycle rule hot-cool-archive (lifecycle-policy.json): Cool 30 d, Archive 90 d, delete 365 d
#   - file share share-p11 (5 GiB) with report.txt
#   - private endpoint pe-stp11-file (sub-resource "file") + private DNS zone
#       privatelink.file.core.windows.net linked to vnet-p11
#   - test VM vm-p11 10.40.2.4 (no public IP)
#   Public network access stays ENABLED here - test-storage.sh disables it after the SAS tests.
#
# COST: storage (a few KB) ~$0; private endpoint ~$0.01/hour; DNS zone ~$0.02/day;
#       VM ~$0.10/hour FROM THE MOMENT IT EXISTS. Run ./test-storage.sh, then ./cleanup.sh.
#
# Overrides:  VM_SIZE=Standard_D2als_v6 ./deploy.sh     STORAGE_NAME=stp11hn1234 ./deploy.sh
# Safe to re-run: existing resources are reused.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RG="rg-az104-project11"
LOCATION="eastus2"
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project11)
CONTAINER="documents"
SHARE="share-p11"
PE="pe-stp11-file"
DNS_ZONE="privatelink.file.core.windows.net"
VM="vm-p11"
POLICY="$SCRIPT_DIR/lifecycle-policy.json"
FILES_DIR="$SCRIPT_DIR/text files"                  # your 3 test files
FILES=(report.txt invoice-2023.txt contract-2020.txt)
[[ -f "$POLICY" ]] || { echo "Missing file: $POLICY"; exit 1; }
for F in "${FILES[@]}"; do
  [[ -f "$FILES_DIR/$F" ]] || { echo "Missing file: $FILES_DIR/$F"; exit 1; }
done

if [[ -n "${VM_SIZE:-}" ]]; then SIZE_CANDIDATES=("$VM_SIZE"); else
  SIZE_CANDIDATES=(Standard_D2s_v3 Standard_D2als_v6 Standard_D2als_v6:1); fi

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

retry() {  # retry <tries> <seconds> <command...> - data-plane roles take a few minutes to apply
  local tries=$1 pause=$2 n=1; shift 2
  until "$@" > "$WORKDIR/retry.log" 2>&1; do
    if (( n >= tries )); then cat "$WORKDIR/retry.log"; return 1; fi
    echo "     not ready yet ($n/$tries) - waiting ${pause}s"; sleep "$pause"; n=$((n+1))
  done
}

# ----------------------------- Pre-flight ------------------------------------
echo ">> Checking your Azure login..."
if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
echo "   Using subscription: $(az account show --query name --output tsv)"
ME=$(az ad signed-in-user show --query id -o tsv)

# ----------------------------- 1. Resource group -----------------------------
echo ">> [1/9] Resource group $RG"
az group create --name "$RG" --location "$LOCATION" --tags "${TAGS[@]}" --output none

# ----------------------------- 2. Network ------------------------------------
echo ">> [2/9] nsg-p11 and vnet-p11 (snet-pe, snet-vm)"
az network nsg create -g "$RG" -n nsg-p11 -l "$LOCATION" --tags "${TAGS[@]}" --output none
az network vnet create -g "$RG" -n vnet-p11 -l "$LOCATION" --address-prefixes 10.40.0.0/16 \
  --subnet-name snet-pe --subnet-prefixes 10.40.1.0/24 --tags "${TAGS[@]}" --output none
az network vnet subnet create -g "$RG" --vnet-name vnet-p11 -n snet-vm \
  --address-prefixes 10.40.2.0/24 --network-security-group nsg-p11 --output none 2>/dev/null || true
echo "   + snet-pe 10.40.1.0/24 (private endpoint)   snet-vm 10.40.2.0/24 (nsg-p11)"

# ----------------------------- 3. Storage account ----------------------------
SA=$(az storage account list -g "$RG" --query "[0].name" -o tsv)
SA=${SA:-${STORAGE_NAME:-stp11hn$((RANDOM % 9000 + 1000))}}
echo ">> [3/9] Storage account $SA (secure defaults)"
if ! az storage account show -g "$RG" -n "$SA" --output none 2>/dev/null; then
  az storage account create -g "$RG" -n "$SA" -l "$LOCATION" \
    --kind StorageV2 --sku Standard_LRS --access-tier Hot \
    --https-only true --min-tls-version TLS1_2 \
    --allow-blob-public-access false --allow-cross-tenant-replication false \
    --allow-shared-key-access true \
    --public-network-access Enabled --tags "${TAGS[@]}" --output none
fi
az storage account blob-service-properties update -g "$RG" --account-name "$SA" \
  --enable-delete-retention true --delete-retention-days 7 \
  --enable-container-delete-retention true --container-delete-retention-days 7 --output none
az storage account file-service-properties update -g "$RG" --account-name "$SA" \
  --enable-delete-retention true --delete-retention-days 7 --output none
SA_ID=$(az storage account show -g "$RG" -n "$SA" --query id -o tsv)
# "Default to Microsoft Entra authorization in the Azure portal" - set as an ARM property
# (the --default-to-oauth-authentication flag is missing from some CLI versions)
az resource update --ids "$SA_ID" --set properties.defaultToOAuthAuthentication=true --output none
echo "   + HTTPS only, TLS 1.2, no anonymous access, Entra auth by default, soft delete 7 days"

# ----------------------------- 4. Data roles for you -------------------------
echo ">> [4/9] Data-plane roles for YOUR user (Owner is management plane only)"
for ROLE in "Storage Blob Data Contributor" "Storage File Data Privileged Contributor"; do
  if [[ -z "$(az role assignment list --assignee "$ME" --role "$ROLE" --scope "$SA_ID" --query "[0].id" -o tsv)" ]]; then
    az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
      --role "$ROLE" --scope "$SA_ID" --output none
  fi
  echo "   + $ROLE"
done

# ----------------------------- 5. Container + blobs --------------------------
echo ">> [5/9] Container $CONTAINER (private) + the 3 files in 'text files/' - waits for the roles to apply"
retry 20 15 az storage container create --account-name "$SA" -n "$CONTAINER" --auth-mode login
for F in "${FILES[@]}"; do
  retry 6 10 az storage blob upload --account-name "$SA" -c "$CONTAINER" -n "$F" \
    -f "$FILES_DIR/$F" --auth-mode login --overwrite
done
echo "   + documents: report.txt, invoice-2023.txt, contract-2020.txt (Hot)"

# ----------------------------- 6. Lifecycle management -----------------------
echo ">> [6/9] Lifecycle rule hot-cool-archive"
az storage account management-policy create -g "$RG" --account-name "$SA" --policy "@$POLICY" --output none
echo "   + Cool after 30 days, Archive after 90, delete after 365 (prefix documents/)"

# ----------------------------- 7. File share ---------------------------------
echo ">> [7/9] File share $SHARE (5 GiB) with report.txt"
az storage share-rm create -g "$RG" --storage-account "$SA" -n "$SHARE" --quota 5 \
  --access-tier TransactionOptimized --output none 2>/dev/null || true
retry 12 15 az storage file upload --account-name "$SA" --share-name "$SHARE" \
  --source "$FILES_DIR/report.txt" --auth-mode login --enable-file-backup-request-intent
echo "   + $SHARE/report.txt (uploaded with your Entra identity)"

# ----------------------------- 8. Private endpoint + DNS ---------------------
echo ">> [8/9] Private endpoint $PE (file) + private DNS zone - COST: ~\$0.01/hour from now"
az network private-dns zone create -g "$RG" -n "$DNS_ZONE" --tags "${TAGS[@]}" --output none
az network private-dns link vnet create -g "$RG" -z "$DNS_ZONE" -n link-vnet-p11 \
  --virtual-network vnet-p11 --registration-enabled false --output none 2>/dev/null || true
if ! az network private-endpoint show -g "$RG" -n "$PE" --output none 2>/dev/null; then
  az network private-endpoint create -g "$RG" -n "$PE" -l "$LOCATION" \
    --vnet-name vnet-p11 --subnet snet-pe --private-connection-resource-id "$SA_ID" \
    --group-id file --connection-name pec-stp11-file --tags "${TAGS[@]}" --output none
  az network private-endpoint dns-zone-group create -g "$RG" --endpoint-name "$PE" -n default \
    --private-dns-zone "$DNS_ZONE" --zone-name file --output none
fi
echo "   + $PE in snet-pe, A record in $DNS_ZONE, zone linked to vnet-p11"

# ----------------------------- 9. Test VM ------------------------------------
echo ">> [9/9] $VM (no public IP) - COST: CHARGING STARTS NOW (~\$0.10/hour)"
if ! az vm show -g "$RG" -n "$VM" --output none 2>/dev/null; then
  for cand in "${SIZE_CANDIDATES[@]}"; do
    size=${cand%%:*}; zone=""; [[ "$cand" == *:* ]] && zone=${cand##*:}
    extra=(); [[ "$size" == *_v6 ]] && extra+=(--disk-controller-type NVMe); [[ -n "$zone" ]] && extra+=(--zone "$zone")
    echo "   creating $VM ($size${zone:+, zone $zone})..."
    if az vm create -g "$RG" -n "$VM" -l "$LOCATION" --image Ubuntu2404 --size "$size" "${extra[@]}" \
        --security-type TrustedLaunch --enable-secure-boot true --enable-vtpm true \
        --vnet-name vnet-p11 --subnet snet-vm --private-ip-address 10.40.2.4 \
        --public-ip-address "" --nsg "" --admin-username azureuser --generate-ssh-keys \
        --storage-sku StandardSSD_LRS --os-disk-delete-option Delete --nic-delete-option Delete \
        --tags "${TAGS[@]}" --output none > "$WORKDIR/vm.log" 2>&1; then
      echo "   + $VM 10.40.2.4 ($size)"; break
    fi
    grep -qiE "SkuNotAvailable|QuotaExceeded|OperationNotAllowed|not available|Zonal" "$WORKDIR/vm.log" \
      && { echo "     $cand not available - trying the next option"; continue; }
    echo "   x $VM failed:"; tail -n 5 "$WORKDIR/vm.log"; exit 1
  done
fi

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================== VERIFICATION ========================"
echo ">> Storage account security settings:"
az storage account show -g "$RG" -n "$SA" \
  --query "{Account:name, Sku:sku.name, Tier:accessTier, HttpsOnly:enableHttpsTrafficOnly, MinTls:minimumTlsVersion, AnonymousBlob:allowBlobPublicAccess, EntraDefault:defaultToOAuthAuthentication, PublicNetwork:publicNetworkAccess}" -o table
echo ""
echo ">> Blobs in $CONTAINER:"
az storage blob list --account-name "$SA" -c "$CONTAINER" --auth-mode login \
  --query "[].{Blob:name, Tier:properties.blobTier, Size:properties.contentLength}" -o table
echo ""
echo ">> Lifecycle rule:"
az storage account management-policy show -g "$RG" --account-name "$SA" \
  --query "policy.rules[].{Rule:name, Cool:definition.actions.baseBlob.tierToCool.daysAfterModificationGreaterThan, Archive:definition.actions.baseBlob.tierToArchive.daysAfterModificationGreaterThan, Delete:definition.actions.baseBlob.delete.daysAfterModificationGreaterThan}" -o table
echo ""
echo ">> Your data-plane roles on $SA:"
az role assignment list --assignee "$ME" --scope "$SA_ID" --query "[].roleDefinitionName" -o tsv | sed 's/^/   /'
echo ""
echo ">> Private endpoint and DNS:"
az network private-endpoint show -g "$RG" -n "$PE" \
  --query "{Endpoint:name, Status:privateLinkServiceConnections[0].privateLinkServiceConnectionState.status, SubResource:privateLinkServiceConnections[0].groupIds[0]}" -o table
az network private-dns record-set a list -g "$RG" -z "$DNS_ZONE" --query "[].{Record:name, IP:aRecords[0].ipv4Address}" -o table
echo ""
echo ">> Test VM:"
az vm list -g "$RG" -d --query "[].{VM:name, PrivateIP:privateIps, PublicIP:publicIps, Power:powerState}" -o table
echo ""
echo "Next:"
echo "  ./test-storage.sh   - security settings, tiers, Archive, user delegation SAS, revoke, private endpoint, public access off"
echo "  ./cleanup.sh        - delete everything AS SOON AS the screenshots are done"
