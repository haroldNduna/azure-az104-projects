#!/usr/bin/env bash
# =============================================================================
# Project 09 - Identity & Governance tests (run 10-15 minutes AFTER ./deploy.sh)
#
#   1. az104-user1 department          : IT-Services
#   2. az104-user2 department          : Finance
#   3. az104-user1 in the group        : true
#   4. Custom role write/delete actions: 0   (least privilege)
#   5. Group role on the RG            : AZ104 VM Operator
#   6. az104-user2 role on the RG      : Reader
#   7. Test roles on the SUBSCRIPTION  : 0   (narrowest scope - the portal-build lesson)
#   8. Subscription parent             : mg-az104-lab-prod
#   9. audit-env-tag seen from the RG  : inherited from mg-az104-lab
#  10. Deny  - NSG in West US          : RequestDisallowedByPolicy
#  11. Audit - NSG with no tags        : Succeeded (Audit doesn't block)
#  12. Compliance nsg-p09-untagged     : NonCompliant
#  13. Compliance nsg-p09-app          : Compliant
#  14. CanNotDelete - delete an NSG    : ScopeLocked
#  15. ReadOnly - add a rule           : ScopeLocked
#  16. CanNotDelete - add a rule       : Succeeded (changes are still allowed)
#  17. Budget alerts                   : 3
#
# Adds the two locks before Tests 14-16. Tests 10 and 12-13 wait for Azure Policy,
# so a run takes 15-25 minutes. Saves everything to test-results.txt
# (subscription ID, tenant ID and tenant domain masked in the file).
# Safe to re-run: the pre-check removes the locks and test NSGs first.
# =============================================================================
set -euo pipefail

RG="rg-az104-project09"
LOCATION="eastus2"
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project09)
GROUP="grp-az104-vm-operators"
ROLE_NAME="AZ104 VM Operator"
MG_PARENT="mg-az104-lab"
MG_CHILD="mg-az104-lab-prod"
BUDGET="budget-az104-project09"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
[[ "$(az group exists --name "$RG")" == "true" ]] || { echo "Run ./deploy.sh first."; exit 1; }

SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
DOMAIN=$(az rest --method get --url "https://graph.microsoft.com/v1.0/domains" \
          --query "value[?isDefault].id | [0]" -o tsv)
RG_ID="/subscriptions/$SUB_ID/resourceGroups/$RG"
SUB_SCOPE="/subscriptions/$SUB_ID"
USER1="az104-user1@$DOMAIN"
USER2="az104-user2@$DOMAIN"
exec > >(tee >(sed -e "s/$SUB_ID/<subscription-id>/g" -e "s/$TENANT_ID/<tenant-id>/g" \
                    -e "s/$DOMAIN/<tenant-domain>/g" > test-results.txt)) 2>&1

dept() { az rest --method get --url "https://graph.microsoft.com/v1.0/users/$1?\$select=department" \
          --query department -o tsv 2>/dev/null || echo "none"; }
err_code() {  # err_code <command...> - Succeeded, or the error code it failed with
  local out
  if out=$("$@" --output none 2>&1); then echo "Succeeded"; else
    grep -oE 'RequestDisallowedByPolicy|ScopeLocked|AuthorizationFailed|[A-Z][A-Za-z]+Failed' <<<"$out" | head -1 || echo "Failed"
  fi
}
state() {  # state <nsg> - compliance state for audit-env-tag
  az policy state list --resource-group "$RG" --filter "policyAssignmentName eq 'audit-env-tag'" \
    --query "[?ends_with(resourceId, '/$1')].complianceState | [0]" -o tsv 2>/dev/null || true
}

declare -a RESULTS
PASS=0; TOTAL=0
record() {
  local status="CHECK"; TOTAL=$((TOTAL+1))
  if [[ "$3" == "$2" ]]; then status="PASS"; PASS=$((PASS+1)); fi
  RESULTS+=("$(printf '%-40s %-26s %-26s %s' "$1" "$2" "$3" "$status")")
}

# ----------------------------- Pre-check -------------------------------------
echo "================ PRE-CHECK ================"
LOCKS=$(az lock list -g "$RG" --query "[].id" -o tsv)
if [[ -n "$LOCKS" ]]; then
  echo ">> Removing locks from an earlier run..."
  for L in $LOCKS; do az lock delete --ids "$L"; done
  sleep 20
fi
for N in nsg-p09-untagged nsg-p09-westus; do
  if az network nsg show -g "$RG" -n "$N" --output none 2>/dev/null; then
    echo ">> Removing $N from an earlier run..."; az network nsg delete -g "$RG" -n "$N"
  fi
done
echo "   Resource group: $RG"

# ----------------------------- Tests 1-3 -------------------------------------
echo ""
echo "================ TESTS 1-3 - Users and group ================"
D1=$(dept "$USER1"); echo "   az104-user1 department : $D1"; record "1 az104-user1 department" "IT-Services" "$D1"
D2=$(dept "$USER2"); echo "   az104-user2 department : $D2"; record "2 az104-user2 department" "Finance" "$D2"
U1_ID=$(az ad user show --id "$USER1" --query id -o tsv)
U2_ID=$(az ad user show --id "$USER2" --query id -o tsv)
G_ID=$(az ad group list --display-name "$GROUP" --query "[0].id" -o tsv)
M=$(az ad group member check --group "$G_ID" --member-id "$U1_ID" --query value -o tsv); M=${M,,}
echo "   az104-user1 in $GROUP : $M";    record "3 az104-user1 in the group" "true" "$M"

# ----------------------------- Tests 4-7 -------------------------------------
echo ""
echo "================ TESTS 4-7 - Custom role and RBAC scope ================"
WD=$(az role definition list --custom-role-only true --name "$ROLE_NAME" \
      --query "length([0].permissions[0].actions[?contains(@, 'write') || contains(@, 'delete')])" -o tsv)
echo "   '$ROLE_NAME' write/delete actions : $WD"
record "4 Custom role write/delete actions" "0" "$WD"
az role assignment list --scope "$RG_ID" \
  --query "[?scope=='$RG_ID'].{Principal:principalName, Type:principalType, Role:roleDefinitionName}" -o table
R5=$(az role assignment list --scope "$RG_ID" --query "[?scope=='$RG_ID' && principalId=='$G_ID'].roleDefinitionName | [0]" -o tsv)
record "5 Group role on the RG" "$ROLE_NAME" "${R5:-none}"
R6=$(az role assignment list --scope "$RG_ID" --query "[?scope=='$RG_ID' && principalId=='$U2_ID'].roleDefinitionName | [0]" -o tsv)
record "6 az104-user2 role on the RG" "Reader" "${R6:-none}"
R7=$(az role assignment list --scope "$SUB_SCOPE" \
      --query "length([?scope=='$SUB_SCOPE' && (principalId=='$G_ID' || principalId=='$U1_ID' || principalId=='$U2_ID')])" -o tsv)
echo "   Test-user roles on the whole subscription : $R7  (should be 0 - least privilege)"
record "7 Test roles on the subscription" "0" "$R7"

# ----------------------------- Tests 8-9 -------------------------------------
echo ""
echo "================ TESTS 8-9 - Management groups and inheritance ================"
if az account management-group subscription show --name "$MG_CHILD" --subscription "$SUB_ID" --output none 2>/dev/null; then
  P="$MG_CHILD"; else P="not under $MG_CHILD"; fi
echo "   Subscription parent : $P";  record "8 Subscription parent" "$MG_CHILD" "$P"
az policy assignment list --resource-group "$RG" --disable-scope-strict-match \
  --query "[?name=='audit-env-tag' || name=='deny-non-eastus2'].{Assignment:name, AssignedAt:scope}" -o table \
  | sed -E "s|/subscriptions/$SUB_ID/resourceGroups/|RG: |; s|/providers/Microsoft.Management/managementGroups/|MG: |"
I=$(az policy assignment list --resource-group "$RG" --disable-scope-strict-match \
     --query "[?name=='audit-env-tag'].scope | [0]" -o tsv | awk -F/ '{print $NF}')
record "9 audit-env-tag inherited from" "$MG_PARENT" "${I:-none}"

# ----------------------------- Tests 10-13 -----------------------------------
echo ""
echo "================ TESTS 10-13 - Deny vs Audit ================"
echo ">> Test 10: creating an NSG in West US (retries while the policy propagates)..."
C="none"
for i in $(seq 1 10); do
  C=$(err_code az network nsg create -g "$RG" -n nsg-p09-westus -l westus --tags "${TAGS[@]}")
  [[ "$C" == "RequestDisallowedByPolicy" ]] && break
  echo "   attempt $i: $C - policy not active yet, removing it and retrying in 60 s"
  az network nsg delete -g "$RG" -n nsg-p09-westus 2>/dev/null || true; sleep 60
done
echo "   NSG in West US : $C";   record "10 Deny - NSG in West US" "RequestDisallowedByPolicy" "$C"

C=$(err_code az network nsg create -g "$RG" -n nsg-p09-untagged -l "$LOCATION")
echo "   NSG with no tags : $C";  record "11 Audit - NSG with no tags" "Succeeded" "$C"

echo ">> Triggering a compliance scan (normally every 24 h; takes 5-10 minutes)..."
az policy state trigger-scan --resource-group "$RG"
S1=""; S2=""
for i in $(seq 1 10); do
  S1=$(state nsg-p09-untagged); S2=$(state nsg-p09-app)
  [[ "$S1" == "NonCompliant" && "$S2" == "Compliant" ]] && break
  echo "   waiting for compliance results ($i/10)..."; sleep 60
done
az policy state list --resource-group "$RG" --filter "policyAssignmentName eq 'audit-env-tag'" \
  --query "[].{Resource:resourceId, State:complianceState}" -o tsv | awk -F/ '{print "   " $NF}'
record "12 Compliance nsg-p09-untagged" "NonCompliant" "${S1:-none}"
record "13 Compliance nsg-p09-app" "Compliant" "${S2:-none}"

# ----------------------------- Tests 14-16 -----------------------------------
echo ""
echo "================ TESTS 14-16 - Resource locks ================"
az lock create --name lock-rg-nodelete --lock-type CanNotDelete --resource-group "$RG" \
  --notes "Project 09: nothing in this RG can be deleted until the lock is removed." --output none
az lock create --name lock-nsg-readonly --lock-type ReadOnly --resource-group "$RG" \
  --resource nsg-p09-app --resource-type Microsoft.Network/networkSecurityGroups \
  --notes "Project 09: nsg-p09-app cannot be changed or deleted." --output none
echo ">> Added lock-rg-nodelete (CanNotDelete, RG) and lock-nsg-readonly (ReadOnly, nsg-p09-app)"
sleep 30
az lock list -g "$RG" --query "[].{Lock:name, Level:level}" -o table
RULE=(--priority 100 --access Deny --protocol Tcp --destination-port-ranges 23)
C=$(err_code az network nsg delete -g "$RG" -n nsg-p09-untagged)
echo "   Delete nsg-p09-untagged          : $C";  record "14 CanNotDelete - delete an NSG" "ScopeLocked" "$C"
C=$(err_code az network nsg rule create -g "$RG" --nsg-name nsg-p09-app -n Test-Rule "${RULE[@]}")
echo "   Add rule to nsg-p09-app          : $C";  record "15 ReadOnly - add a rule" "ScopeLocked" "$C"
C=$(err_code az network nsg rule create -g "$RG" --nsg-name nsg-p09-untagged -n Test-Rule "${RULE[@]}")
echo "   Add rule to nsg-p09-untagged     : $C";  record "16 CanNotDelete - add a rule" "Succeeded" "$C"

# ----------------------------- Test 17 ---------------------------------------
echo ""
echo "================ TEST 17 - Budget ================"
BURL="https://management.azure.com$RG_ID/providers/Microsoft.Consumption/budgets/$BUDGET?api-version=2023-05-01"
az rest --method get --url "$BURL" --query "properties.notifications.*.{Alert:thresholdType, Percent:threshold}" -o table
N=$(az rest --method get --url "$BURL" --query "length(values(properties.notifications))" -o tsv 2>/dev/null || echo 0)
record "17 Budget alerts" "3" "$N"

# ----------------------------- Summary ---------------------------------------
echo ""
echo "============================================================ SUMMARY ============================================================"
printf '%-40s %-26s %-26s %s\n' "Test" "Expected" "Actual" "Result"
printf '%s\n' "${RESULTS[@]}"
echo ""
echo "Passed $PASS of $TOTAL."
echo "Results saved to test-results.txt (subscription ID, tenant ID and domain masked)."
echo ""
echo "COST: nothing in this project is charged. Still run ./cleanup.sh - it moves your subscription back to the Tenant Root Group."
