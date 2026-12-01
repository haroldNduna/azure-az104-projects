#!/usr/bin/env bash
# =============================================================================
# Project 09 - Identity & Governance
# Primary deployment method: Azure CLI (Bash)
#
# Builds (region East US 2):
#   - rg-az104-project09 + nsg-p09-app (free NSG used as the ReadOnly lock target)
#   - Entra ID users az104-user1 (IT-Services) and az104-user2 (Finance)
#   - Assigned security group grp-az104-vm-operators (member: az104-user1)
#     (no dynamic group: dynamic membership needs Entra ID P1/P2)
#   - Custom RBAC role "AZ104 VM Operator" (read + start/stop/restart/deallocate)
#   - Role assignments at the RESOURCE GROUP (least privilege - not the subscription):
#       grp-az104-vm-operators -> AZ104 VM Operator
#       az104-user2            -> Reader
#   - Management groups mg-az104-lab -> mg-az104-lab-prod, subscription moved in
#   - Azure Policy:
#       custom definition audit-required-tag stored at mg-az104-lab
#       audit-env-tag    (Audit, tag Environment)    assigned at mg-az104-lab
#       deny-non-eastus2 (Deny, Allowed locations)   assigned at the RG
#   - Budget budget-az104-project09: 5/month, alerts 50% / 80% actual, 100% forecast
#   Locks are added by test-governance.sh (Tests 14-16).
#
# COST: everything in this project is FREE. No VMs are created.
#
# Needs: Global Administrator in Entra ID + Owner of the subscription.
#   BUDGET_EMAIL=you@example.com ./deploy.sh     (or it asks)
# Safe to re-run: existing resources are reused.
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

RG="rg-az104-project09"
LOCATION="eastus2"
TAGS=(Environment=Lab CostCenter=IT-Services "Owner=Harold Nduna" Project=AZ104-Project09)
GROUP="grp-az104-vm-operators"
ROLE_NAME="AZ104 VM Operator"
READER_ROLE_ID="acdd72a7-3385-48ef-bd42-f606fba81ae7"         # built-in Reader
MG_PARENT="mg-az104-lab"
MG_CHILD="mg-az104-lab-prod"
POLICY_DEF="audit-required-tag"
ALLOWED_LOCATIONS="e56962a6-4747-49cd-b67b-bf8b01975c4c"      # built-in Allowed locations
BUDGET="budget-az104-project09"
PASSWORD_FILE="$HOME/.az104-project09-passwords.txt"          # OUTSIDE the repo

ROLE_JSON="$SCRIPT_DIR/role-vm-operator.json"
RULES_JSON="$SCRIPT_DIR/policies/audit-required-tag.rules.json"
PARAMS_JSON="$SCRIPT_DIR/policies/audit-required-tag.params.json"
for f in "$ROLE_JSON" "$RULES_JSON" "$PARAMS_JSON"; do
  [[ -f "$f" ]] || { echo "Missing file: $f"; exit 1; }
done

WORKDIR=$(mktemp -d)
trap 'rm -rf "$WORKDIR"' EXIT

# retry <tries> <seconds> <command...> - for things that need time to replicate
retry() {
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
SUB_ID=$(az account show --query id -o tsv)
DOMAIN=$(az rest --method get --url "https://graph.microsoft.com/v1.0/domains" \
          --query "value[?isDefault].id | [0]" -o tsv)
RG_ID="/subscriptions/$SUB_ID/resourceGroups/$RG"
MG_SCOPE="/providers/Microsoft.Management/managementGroups/$MG_PARENT"
USER1="az104-user1@$DOMAIN"
USER2="az104-user2@$DOMAIN"
if [[ -z "${BUDGET_EMAIL:-}" ]]; then read -r -p "   Email address for budget alerts: " BUDGET_EMAIL; fi

# ----------------------------- 1. Resource group -----------------------------
echo ">> [1/8] Resource group $RG and nsg-p09-app"
az group create --name "$RG" --location "$LOCATION" --tags "${TAGS[@]}" --output none
az network nsg create -g "$RG" -n nsg-p09-app -l "$LOCATION" --tags "${TAGS[@]}" --output none
echo "   + $RG (tagged)   nsg-p09-app (ReadOnly lock target for Test 15)"

# ----------------------------- 2. Users --------------------------------------
echo ">> [2/8] Entra ID users"
create_user() {  # create_user <upn> <display> <department> <job title>
  local upn=$1 id pw
  id=$(az ad user list --filter "userPrincipalName eq '$upn'" --query "[0].id" -o tsv)
  if [[ -z "$id" ]]; then
    pw="P9-$(openssl rand -hex 6)-Az!"
    id=$(az ad user create --display-name "$2" --user-principal-name "$upn" --password "$pw" \
          --force-change-password-next-sign-in true --query id -o tsv)
    printf '%s  %s\n' "$upn" "$pw" >> "$PASSWORD_FILE"; chmod 600 "$PASSWORD_FILE"
  fi
  # department / jobTitle / usageLocation aren't 'az ad user create' flags - set them through Microsoft Graph
  retry 6 10 az rest --method patch --url "https://graph.microsoft.com/v1.0/users/$id" \
    --body "{\"department\":\"$3\",\"jobTitle\":\"$4\",\"usageLocation\":\"PL\"}"
  echo "   + ${upn%@*}  department=$3  jobTitle=$4"
}
create_user "$USER1" "AZ104 Lab User 1" "IT-Services" "Cloud Operator"
create_user "$USER2" "AZ104 Lab User 2" "Finance"     "Finance Analyst"
USER1_ID=$(az ad user show --id "$USER1" --query id -o tsv)
USER2_ID=$(az ad user show --id "$USER2" --query id -o tsv)
echo "   + temporary passwords saved to $PASSWORD_FILE (outside the repo)"

# ----------------------------- 3. Group --------------------------------------
echo ">> [3/8] Assigned security group $GROUP"
GROUP_ID=$(az ad group list --display-name "$GROUP" --query "[0].id" -o tsv)
if [[ -z "$GROUP_ID" ]]; then
  GROUP_ID=$(az ad group create --display-name "$GROUP" --mail-nickname "$GROUP" \
    --description "Project 09 - gets the custom VM Operator role" --query id -o tsv)
fi
IS_MEMBER=$(az ad group member check --group "$GROUP_ID" --member-id "$USER1_ID" --query value -o tsv)
if [[ "${IS_MEMBER,,}" != "true" ]]; then
  retry 6 10 az ad group member add --group "$GROUP_ID" --member-id "$USER1_ID"
fi
echo "   + $GROUP (Assigned) with member az104-user1"
echo "   - dynamic group skipped: dynamic membership needs Entra ID P1/P2"

# ----------------------------- 4. Custom role --------------------------------
echo ">> [4/8] Custom role '$ROLE_NAME'"
sed "s|{subscriptionId}|$SUB_ID|" "$ROLE_JSON" > "$WORKDIR/role.json"
if [[ -z "$(az role definition list --custom-role-only true --name "$ROLE_NAME" --query "[0].id" -o tsv)" ]]; then
  az role definition create --role-definition "$WORKDIR/role.json" --output none
else
  az role definition update --role-definition "$WORKDIR/role.json" --output none
fi
role_visible() { [[ -n "$(az role definition list --custom-role-only true --name "$ROLE_NAME" --query "[0].id" -o tsv)" ]]; }
retry 12 10 role_visible
ROLE_ID=$(az role definition list --custom-role-only true --name "$ROLE_NAME" --query "[0].id" -o tsv)
echo "   + $(grep -c '"Microsoft\.' "$ROLE_JSON") actions, no write / delete, assignable at the subscription"

# ----------------------------- 5. Role assignments ---------------------------
echo ">> [5/8] Role assignments at the RESOURCE GROUP (not the subscription)"
assign() {  # assign <principal-id> <type> <role-id> <label>
  if [[ -z "$(az role assignment list --assignee "$1" --role "$3" --scope "$RG_ID" --query "[0].id" -o tsv)" ]]; then
    retry 12 10 az role assignment create --assignee-object-id "$1" --assignee-principal-type "$2" \
      --role "$3" --scope "$RG_ID" --output none
  fi
  echo "   + $4"
}
assign "$GROUP_ID" Group "$ROLE_ID"        "$GROUP -> $ROLE_NAME @ $RG"
assign "$USER2_ID" User  "$READER_ROLE_ID" "az104-user2 -> Reader @ $RG"

# ----------------------------- 6. Management groups --------------------------
echo ">> [6/8] Management groups $MG_PARENT -> $MG_CHILD"
az account management-group show --name "$MG_PARENT" --output none 2>/dev/null \
  || az account management-group create --name "$MG_PARENT" --display-name "AZ104 Lab" --output none
az account management-group show --name "$MG_CHILD" --output none 2>/dev/null \
  || az account management-group create --name "$MG_CHILD" --display-name "AZ104 Lab - Prod" \
       --parent "$MG_PARENT" --output none
retry 6 20 az account management-group subscription add --name "$MG_CHILD" --subscription "$SUB_ID"
echo "   + Tenant Root Group -> $MG_PARENT -> $MG_CHILD -> your subscription"

# ----------------------------- 7. Azure Policy -------------------------------
echo ">> [7/8] Azure Policy (custom Audit at the MG, built-in Deny at the RG)"
az policy definition create --name "$POLICY_DEF" --management-group "$MG_PARENT" \
  --display-name "AZ104 - Audit resources missing a required tag" \
  --description "Reports (Audit) or blocks (Deny) resources that do not have the given tag." \
  --rules "$RULES_JSON" --params "$PARAMS_JSON" --mode Indexed --metadata category=Tags --output none
az policy assignment create --name audit-env-tag --scope "$MG_SCOPE" \
  --display-name "Project 09 - Audit resources missing the Environment tag" \
  --policy "$MG_SCOPE/providers/Microsoft.Authorization/policyDefinitions/$POLICY_DEF" \
  --params '{"tagName":{"value":"Environment"},"effect":{"value":"Audit"}}' --output none
az policy assignment create --name deny-non-eastus2 --scope "$RG_ID" \
  --display-name "Project 09 - Allowed locations (East US 2 only)" \
  --policy "$ALLOWED_LOCATIONS" --params '{"listOfAllowedLocations":{"value":["eastus2"]}}' --output none
az policy assignment non-compliance-message create --name deny-non-eastus2 --resource-group "$RG" \
  --message "Project 09: only East US 2 is allowed in this resource group." --output none 2>/dev/null || true
echo "   + $POLICY_DEF stored at $MG_PARENT"
echo "   + audit-env-tag (Audit, Environment) @ $MG_PARENT   deny-non-eastus2 (Allowed locations = eastus2) @ $RG"

# ----------------------------- 8. Budget -------------------------------------
echo ">> [8/8] Budget $BUDGET (REST API - 'az consumption budget create' can't add alerts)"
START="$(date -u +%Y-%m-01)T00:00:00Z"
notif() { printf '"%s":{"enabled":true,"operator":"GreaterThan","threshold":%s,"thresholdType":"%s","contactEmails":["%s"]}' "$1" "$2" "$3" "$BUDGET_EMAIL"; }
BODY="{\"properties\":{\"category\":\"Cost\",\"amount\":5,\"timeGrain\":\"Monthly\",\"timePeriod\":{\"startDate\":\"$START\"},\"notifications\":{$(notif actual50 50 Actual),$(notif actual80 80 Actual),$(notif forecast100 100 Forecasted)}}}"
BUDGET_URL="https://management.azure.com$RG_ID/providers/Microsoft.Consumption/budgets/$BUDGET?api-version=2023-05-01"
az rest --method put --url "$BUDGET_URL" --body "$BODY" --output none
echo "   + 5 per month, alerts at 50% and 80% actual, 100% forecast"

# ----------------------------- Verification ----------------------------------
echo ""
echo "======================== VERIFICATION ========================"
echo ">> Users (department is read through Microsoft Graph):"
printf '   %-14s %-14s %s\n' User Department JobTitle
for U in "$USER1" "$USER2"; do
  az rest --method get --url "https://graph.microsoft.com/v1.0/users/$U?\$select=department,jobTitle" \
    --query "[department, jobTitle]" -o tsv | awk -v u="${U%@*}" -F'\t' '{printf "   %-14s %-14s %s\n", u, $1, $2}'
done
echo ""
echo ">> $GROUP members:"
az ad group member list --group "$GROUP_ID" --query "[].{Member:displayName}" -o table
echo ""
echo ">> Custom role '$ROLE_NAME' actions:"
# shellcheck disable=SC2001
az role definition list --custom-role-only true --name "$ROLE_NAME" --query "[0].permissions[0].actions" -o tsv | sed 's/^/   /'
echo ""
echo ">> Role assignments on $RG (Scope = this RG, not the subscription):"
az role assignment list --scope "$RG_ID" \
  --query "[?scope=='$RG_ID'].{Principal:principalName, Type:principalType, Role:roleDefinitionName}" -o table
echo ""
echo ">> Management group hierarchy:"
az account management-group show --name "$MG_PARENT" --expand --recurse \
  --query "{Parent:displayName, Child:children[0].displayName, Under_Child:children[0].children[0].type}" -o table
echo ""
echo ">> Policy assignments that apply to $RG (including inherited):"
az policy assignment list --resource-group "$RG" --disable-scope-strict-match \
  --query "[?name=='audit-env-tag' || name=='deny-non-eastus2'].{Assignment:name, Effect:parameters.effect.value || 'Deny', AssignedAt:scope}" -o table \
  | sed -E "s|/subscriptions/$SUB_ID/resourceGroups/|RG: |; s|/providers/Microsoft.Management/managementGroups/|MG: |"
echo ""
echo ">> Budget:"
az rest --method get --url "$BUDGET_URL" --query "{Budget:name, Amount:properties.amount, Period:properties.timeGrain}" -o table
az rest --method get --url "$BUDGET_URL" --query "properties.notifications.*.{Alert:thresholdType, Percent:threshold}" -o table
echo ""
echo "Next:"
echo "  wait 10-15 minutes for Azure Policy to take effect, then"
echo "  ./test-governance.sh   - users, group, RBAC scope, MG inheritance, Deny vs Audit, locks, budget"
echo "  ./cleanup.sh           - remove everything (locks, assignments, policies, RG, MGs, role, users)"
