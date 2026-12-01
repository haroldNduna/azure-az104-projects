#!/usr/bin/env bash
# =============================================================================
# Project 09 - Cleanup / teardown (the ORDER matters)
#   1. locks                      (otherwise nothing can be deleted)
#   2. role assignments           (otherwise the custom role can't be deleted)
#   3. policy assignments, then the custom definition
#   4. budget and resource group
#   5. subscription back to the Tenant Root Group, then the management groups
#      (children first)
#   6. custom role
#   7. Entra ID group and users (users are also purged from Deleted users)
#
# NetworkWatcherRG is deliberately NOT touched: it's Azure-managed and free.
# =============================================================================
set -euo pipefail

RG="rg-az104-project09"
GROUP="grp-az104-vm-operators"
ROLE_NAME="AZ104 VM Operator"
MG_PARENT="mg-az104-lab"
MG_CHILD="mg-az104-lab-prod"
POLICY_DEF="audit-required-tag"
BUDGET="budget-az104-project09"
PASSWORD_FILE="$HOME/.az104-project09-passwords.txt"

if ! az account get-access-token --output none 2>/dev/null; then az login --output none; fi
SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
RG_ID="/subscriptions/$SUB_ID/resourceGroups/$RG"
SUB_SCOPE="/subscriptions/$SUB_ID"
MG_SCOPE="/providers/Microsoft.Management/managementGroups/$MG_PARENT"
RG_EXISTS=$(az group exists --name "$RG")

echo "Everything from Project 09 that will be DELETED:"
if [[ "$RG_EXISTS" == "true" ]]; then az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table; fi
echo "  + management groups $MG_PARENT / $MG_CHILD (your subscription moves back to the Tenant Root Group)"
echo "  + custom role '$ROLE_NAME', policy definition $POLICY_DEF"
echo "  + Entra ID: $GROUP, az104-user1, az104-user2"
read -r -p "Type the resource group name ($RG) to confirm deletion: " CONFIRM
[[ "$CONFIRM" == "$RG" ]] || { echo "Confirmation did not match. Aborting."; exit 1; }

# ----------------------------- 1. Locks --------------------------------------
echo ">> [1/7] Locks"
if [[ "$RG_EXISTS" == "true" ]]; then
  for L in $(az lock list -g "$RG" --query "[].id" -o tsv); do az lock delete --ids "$L"; echo "   - ${L##*/}"; done
  sleep 20
fi

# ----------------------------- 2. Role assignments ---------------------------
echo ">> [2/7] Role assignments for the test users and group (RG and subscription)"
IDS=()
for U in $(az ad user list --filter "startswith(userPrincipalName,'az104-user')" --query "[].id" -o tsv); do IDS+=("$U"); done
G_ID=$(az ad group list --display-name "$GROUP" --query "[0].id" -o tsv)
[[ -n "$G_ID" ]] && IDS+=("$G_ID")
for P in "${IDS[@]}"; do
  for SCOPE in "$RG_ID" "$SUB_SCOPE"; do
    for A in $(az role assignment list --assignee "$P" --scope "$SCOPE" --query "[?scope=='$SCOPE'].id" -o tsv 2>/dev/null); do
      az role assignment delete --ids "$A" --output none && echo "   - $(az ad user show --id "$P" --query displayName -o tsv 2>/dev/null || echo "$GROUP") @ ${SCOPE##*/}"
    done
  done
done
# Custom role assigned to anyone else? (it can't be deleted while assigned)
for A in $(az role assignment list --all --role "$ROLE_NAME" --query "[].id" -o tsv 2>/dev/null); do
  az role assignment delete --ids "$A" --output none; echo "   - other assignment of $ROLE_NAME"
done

# ----------------------------- 3. Policy -------------------------------------
echo ">> [3/7] Policy assignments and definition"
del_assignment() {
  if az policy assignment show --name "$1" --scope "$2" --output none 2>/dev/null; then
    az policy assignment delete --name "$1" --scope "$2"; echo "   - $1"
  fi
}
del_assignment deny-non-eastus2 "$RG_ID"
del_assignment audit-env-tag   "$MG_SCOPE"
if az policy definition show --name "$POLICY_DEF" --management-group "$MG_PARENT" --output none 2>/dev/null; then
  az policy definition delete --name "$POLICY_DEF" --management-group "$MG_PARENT"; echo "   - $POLICY_DEF"
fi

# ----------------------------- 4. Budget + resource group --------------------
echo ">> [4/7] Budget and resource group"
if [[ "$RG_EXISTS" == "true" ]]; then
  az rest --method delete --output none \
    --url "https://management.azure.com$RG_ID/providers/Microsoft.Consumption/budgets/$BUDGET?api-version=2023-05-01" \
    2>/dev/null && echo "   - $BUDGET" || true
  az group delete --name "$RG" --yes --no-wait
  echo "   - $RG (deletion started, 2-5 minutes)"
fi

# ----------------------------- 5. Management groups --------------------------
echo ">> [5/7] Subscription back to the Tenant Root Group, then the management groups"
az account management-group subscription add --name "$TENANT_ID" --subscription "$SUB_ID" --output none
echo "   + subscription moved to the Tenant Root Group"
for MG in "$MG_CHILD" "$MG_PARENT"; do   # children first
  if az account management-group show --name "$MG" --output none 2>/dev/null; then
    for i in $(seq 1 6); do
      if az account management-group delete --name "$MG" --output none 2>/dev/null; then echo "   - $MG"; break; fi
      echo "     $MG not empty yet ($i/6) - waiting 20 s for the move to apply"; sleep 20
    done
  fi
done

# ----------------------------- 6. Custom role --------------------------------
echo ">> [6/7] Custom role"
ROLE_ID=$(az role definition list --custom-role-only true --name "$ROLE_NAME" --query "[0].name" -o tsv)
if [[ -n "$ROLE_ID" ]]; then
  az role definition delete --name "$ROLE_ID" --scope "$SUB_SCOPE"; echo "   - $ROLE_NAME"
fi

# ----------------------------- 7. Entra ID -----------------------------------
echo ">> [7/7] Entra ID group and users"
[[ -n "$G_ID" ]] && az ad group delete --group "$G_ID" && echo "   - $GROUP"
for U in $(az ad user list --filter "startswith(userPrincipalName,'az104-user')" --query "[].id" -o tsv); do
  NAME=$(az ad user show --id "$U" --query displayName -o tsv)
  az ad user delete --id "$U"; sleep 5
  # Deleted users stay in "Deleted users" for 30 days - purge them
  az rest --method delete --url "https://graph.microsoft.com/v1.0/directory/deletedItems/$U" --output none 2>/dev/null || true
  echo "   - $NAME (deleted and purged)"
done
rm -f "$PASSWORD_FILE"

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================== VERIFICATION ========================"
printf '   %-38s %s\n' "Resource group $RG exists" "$(az group exists --name "$RG")  (may say true for a few minutes while deleting)"
printf '   %-38s %s\n' "Management group $MG_PARENT" "$(az account management-group show --name "$MG_PARENT" --query name -o tsv 2>/dev/null || echo gone)"
printf '   %-38s %s\n' "Custom role '$ROLE_NAME'" "$(az role definition list --custom-role-only true --name "$ROLE_NAME" --query "length(@)" -o tsv) left"
printf '   %-38s %s\n' "az104 users" "$(az ad user list --filter "startswith(userPrincipalName,'az104-user')" --query "length(@)" -o tsv) left"
printf '   %-38s %s\n' "NetworkWatcherRG exists" "$(az group exists --name NetworkWatcherRG)  (left in place on purpose)"
echo ""
echo "Check again in a few minutes with:"
echo "  az group exists --name $RG     # 'false' when it's gone"
