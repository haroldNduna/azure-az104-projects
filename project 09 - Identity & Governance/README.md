# Project 09 – Identity & Governance (Security+ Aligned)

## Overview

This project sets up **who** can do things in Azure and **what** is allowed. Every control is tested with a real action that is either allowed or refused:

1. **Identity:** Entra ID users with job properties, and an **assigned** security group. A **dynamic** group was planned, but it needs **Entra ID P1/P2**, which this tenant can't get. The greyed-out option is documented instead.
2. **Least-privilege RBAC:** a **custom role** (*AZ104 VM Operator*) that can start and stop VMs but has **no write or delete**. It's assigned to the group at **resource-group scope**, next to the built-in **Reader** for a second user.
3. **Management groups:** a two-level hierarchy above the subscription, so a policy assigned at the top is **inherited** all the way down.
4. **Azure Policy, Deny vs Audit:** the built-in *Allowed locations* **blocks** a West US resource (preventive). A custom *required tag* policy **reports** an untagged resource as *Non-compliant* but lets it be created (detective).
5. **Resource locks:** **CanNotDelete** on the resource group and **ReadOnly** on an NSG, showing exactly what each one blocks, even for an Owner.
6. **Cost control:** a **budget** with alerts at 50 % and 80 % actual spend and 100 % forecast.

The whole project is **free**: no VMs, and every governance feature costs nothing.

```
Entra ID (Free)                                   Tenant Root Group
├─ az104-user1  IT-Services ─ member ─▶ grp-az104-vm-operators   └─ mg-az104-lab        ◀── audit-env-tag (Audit, custom definition)
└─ az104-user2  Finance                                              └─ mg-az104-lab-prod
   (Dynamic User group: needs P1/P2 – not built)                        └─ subscription  ◀── custom role AZ104 VM Operator
                                                                            └─ rg-az104-project09
   grp-az104-vm-operators ── AZ104 VM Operator ──────────────────────────▶│  deny-non-eastus2 (Deny) · lock CanNotDelete · budget
   az104-user2 ───────────── Reader ─────────────────────────────────────▶│
                                                                            ├─ nsg-p09-app      ReadOnly lock · Compliant
                                                                            ├─ nsg-p09-untagged no tags · Non-compliant
                                                                            └─ nsg-p09-westus   ✖ denied by policy
```

## Project Objectives

- Create Entra ID **users** with department, job title and usage location
- Create an **assigned** security group, and check what a **dynamic** group needs (P1/P2)
- Build a **custom RBAC role** from JSON with only the actions an operator needs
- Assign roles to a **group** at the **narrowest scope** (the resource group), and compare with built-in **Reader**
- Build a **management group** hierarchy and move the subscription into it
- Store a **custom policy definition** at a management group and assign it with **Audit**; assign built-in **Allowed locations** with **Deny**
- Prove **Deny** (refused) vs **Audit** (allowed but *Non-compliant*), and see policy **inheritance**
- Apply **CanNotDelete** and **ReadOnly** locks and test what each blocks
- Create a **budget** with actual and forecasted alerts
- Sign in as the test users to see RBAC from their side
- Build it in the Azure Portal, then with Azure CLI, Bicep/ARM and PowerShell

## How It Works – The Office Building Analogy

| Azure | Office building |
|---|---|
| Entra ID tenant | The company's **HR and security office**: it knows every employee |
| User | An **employee ID badge** |
| Assigned group | A **team list** HR updates by hand |
| Dynamic group (not built) | An **automatic list** ("everyone in IT") – a premium HR service this company hasn't paid for |
| Management groups | The **company → division → department** org chart above the buildings |
| Subscription | A **building** the company rents |
| Resource group | A **floor** in the building |
| RBAC role | What a **badge opens**: the VM Operator badge lets you switch machines on and off, not remove them |
| Role scope | A badge for **one floor** opens only that floor; a badge for the **whole building** opens every floor |
| Azure Policy – Deny | A **rule enforced at the door**: "no deliveries from outside East US 2" – the delivery is turned away |
| Azure Policy – Audit | An **inspector's checklist**: "every desk needs a name tag" – untagged desks are written up, not removed |
| Lock – CanNotDelete | **Bolted to the floor**: you can rearrange it, but it can't be taken out |
| Lock – ReadOnly | A **sealed glass display case**: look, don't touch |
| Budget alerts | The **finance office emailing you** at 50 % and 80 % of the floor's budget – it warns, it never turns the lights off |

## Architecture

![Architecture diagram](architecture-diagram.png)

| Component | Name | Details |
|---|---|---|
| Region | East US 2 | |
| Resource group | `rg-az104-project09` | Tagged: Environment, CostCenter, Owner, Project |
| Users | `az104-user1`, `az104-user2` | Departments **IT-Services** and **Finance**; temporary passwords, forced change at first sign-in |
| Group | `grp-az104-vm-operators` | Security, **Assigned** – az104-user1 |
| Dynamic group | – | **Not built**: needs Entra ID P1/P2 (tenant has Entra ID Free) |
| Custom role | `AZ104 VM Operator` | Read + start / powerOff / deallocate / restart; assignable at the subscription |
| Management groups | `mg-az104-lab` → `mg-az104-lab-prod` | Subscription moved under `mg-az104-lab-prod` |
| NSGs (free test targets) | `nsg-p09-app`, `nsg-p09-untagged` | ReadOnly lock target and Audit target |
| Budget | `budget-az104-project09` | 5 per month (billing currency), RG scope |

### RBAC assignments (scope: rg-az104-project09)

| Principal | Type | Role | Why |
|---|---|---|---|
| `grp-az104-vm-operators` | Group | **AZ104 VM Operator** (custom) | Assign to **groups**, not people – change membership without touching RBAC |
| `az104-user2` | User | **Reader** (built-in) | View only – compare with the custom role |

### Custom role – `role-vm-operator.json`

| Allowed actions | Not included (so refused) |
|---|---|
| `resourceGroups/read`, `virtualMachines/read`, `instanceView/read` | any `*/write` – create, resize, change |
| `virtualMachines/start/action`, `powerOff/action`, `deallocate/action`, `restart/action` | any `*/delete` |
| `disks/read`, `networkInterfaces/read`, `virtualNetworks/read` | `Microsoft.Authorization/*` – can't grant access to others |

### Policy assignments

| Assignment | Definition | Effect | Assigned at | Applies to |
|---|---|---|---|---|
| `audit-env-tag` | `audit-required-tag` (custom, stored at **mg-az104-lab**) | **Audit** – tagName `Environment` | `mg-az104-lab` | Everything below the MG (inherited) |
| `deny-non-eastus2` | **Allowed locations** (built-in) | **Deny** – `eastus2` only | `rg-az104-project09` | Resources in that RG |

### Locks

| Lock | Level (portal name) | On | Blocks | Still allows |
|---|---|---|---|---|
| `lock-rg-nodelete` | **CanNotDelete** (Delete) | Resource group – inherited by everything in it | Deleting the RG or anything in it | Creating and changing resources |
| `lock-nsg-readonly` | **ReadOnly** (Read-only) | `nsg-p09-app` | Any change **and** deletion | Reading |

## Security+ Alignment

| Security+ concept | How this project demonstrates it |
|---|---|
| **Identity and access management (IAM)** | Users and a group in Entra ID; access granted only through RBAC role assignments |
| **Least privilege** | A custom role with only the VM actions an operator needs, assigned at the **resource group**, not the subscription |
| **Role-based access control (RBAC)** | Permissions given to a **group**, at a defined **scope** |
| **Attribute-based access control (ABAC)** | Dynamic groups would assign membership from a user **attribute** (department) – documented as needing P1/P2 |
| **Provisioning / deprovisioning** | Users created with temporary passwords; clean-up deletes **and purges** them – no orphaned accounts |
| **Multifactor authentication** | Test users must register MFA at first sign-in (security defaults) |
| **Separation of duties** | Operators can start and stop; only the admin can create, delete or grant access |
| **Governance and policy enforcement** | Management groups and Azure Policy apply rules from the top of the hierarchy down |
| **Preventive vs detective controls** | **Deny** policy and locks *prevent*; **Audit** policy and budget alerts *detect* |
| **Compliance monitoring** | Policy compliance shows Non-compliant resources |
| **Change management** | Locks stop accidental deletion or change, even by Owners |
| **Asset management** | Tags on every resource; the Audit policy finds untagged ones |
| **Financial risk / cost control** | Budget with actual and forecasted alerts |

## Tools Used

| Tool | Purpose |
|---|---|
| Azure Portal / Entra admin center | Manual build and tests, sign-in as the test users |
| Azure CLI (Bash) | `deploy.sh`, `test-governance.sh`, `cleanup.sh` |
| Microsoft Graph via `az rest` | User properties (department, job title) – not `az ad` flags |
| Azure Resource Manager REST via `az rest` | Budget with three alerts; policy assignments **including inherited** ones (`$filter=atScope()`) |
| Bicep / ARM | `main.bicep`, `modules/rg-governance.bicep`, `azuredeploy.json` |
| Azure PowerShell | `deploy.ps1` (reference) |
| Cloud Shell | On-demand compliance scan in the portal build |
| draw.io | Architecture diagram |

## Repository Contents

| File | Description |
|---|---|
| `deploy.sh` | Azure CLI build: users, group, custom role, RG-scope role assignments, management groups, policies, budget, with verification output |
| `test-governance.sh` | Tests 1–17 (adds the locks before Tests 14–16); saves `test-results.txt` with the subscription ID, tenant ID and domain masked |
| `cleanup.sh` | Removes everything in the right order: locks → role assignments → policies → RG → subscription back to the Tenant Root Group → management groups → custom role → users |
| `role-vm-operator.json` | Custom role definition (the subscription ID is filled in at deploy time) |
| `policies/audit-required-tag.rules.json` | Custom policy rule |
| `policies/audit-required-tag.params.json` | Custom policy parameters |
| `main.bicep` / `modules/rg-governance.bicep` | Bicep (subscription scope) – everything ARM can build |
| `azuredeploy.json` | ARM template compiled from the Bicep |
| `parameters.json` | Parameters (email and Entra object IDs passed at deploy time) |
| `deploy.ps1` | Azure PowerShell equivalent |
| `notes-tips-tricks.md` | AZ-104 exam notes on Entra ID, RBAC, management groups, Policy, locks and budgets |
| `architecture-diagram.drawio` / `.png` | Architecture diagram |
| `test-results.txt` | Output of `test-governance.sh` |
| `screenshots/00 gui/` | Portal build and test evidence |
| `screenshots/01 cli/` | CLI build and test evidence |

## Deployment Instructions

### Prerequisites

- Azure subscription, logged in: `az login --tenant <tenant-id>`
- **Global Administrator** in Entra ID (users, groups) and **Owner** of the subscription (custom role, moving the subscription)
- Azure CLI and Git (Ubuntu or Cloud Shell)

### Cost

| Item | Approx. cost |
|---|---|
| Entra ID users and groups | Free |
| Custom roles, role assignments | Free |
| Management groups, Azure Policy, compliance scans | Free |
| Resource locks | Free |
| Budgets and alerts | Free |
| NSGs | Free |
| **Total** | **$0** |

### Method 1: Azure Portal

1. Resource group, licence check (Entra ID Free), two users with departments, assigned group; *Dynamic User* is greyed out.
2. Custom role from JSON, role assignments **on the resource group**, `nsg-p09-app`.
3. Management groups, subscription moved, custom policy definition + Audit assignment at the MG, *Allowed locations* (Deny) at the RG, inheritance checked.
4. Tests: West US NSG denied, untagged NSG Non-compliant, locks block delete/change, budget alerts.
5. Sign in as user1 and user2 in a private window.
6. Clean up in order: locks → role assignments → policies → RG → subscription back to the Tenant Root Group → MGs → custom role → group and users.

### Method 2: Azure CLI (Bash) – Primary

```bash
chmod +x *.sh
BUDGET_EMAIL=you@example.com ./deploy.sh   # ~5 minutes
# wait 10-15 minutes for Azure Policy to take effect
./test-governance.sh                       # 15-25 minutes - Tests 1-17, saves test-results.txt
./cleanup.sh                               # 5-10 minutes
```

Test-user passwords are written to `~/.az104-project09-passwords.txt`, **outside** the repo, and deleted by `cleanup.sh`.

Key commands:

```bash
# User, group, member
az ad user create --display-name "AZ104 Lab User 1" --user-principal-name az104-user1@<domain> \
  --password '<temp-password>' --force-change-password-next-sign-in true
az ad group create --display-name grp-az104-vm-operators --mail-nickname grp-az104-vm-operators
az ad group member add --group grp-az104-vm-operators --member-id <user1-object-id>

# Custom role + assignment to a GROUP at the RESOURCE GROUP
az role definition create --role-definition role-vm-operator.json
az role assignment create --assignee-object-id <group-id> --assignee-principal-type Group \
  --role "AZ104 VM Operator" --scope /subscriptions/<sub-id>/resourceGroups/rg-az104-project09

# Management groups
az account management-group create --name mg-az104-lab --display-name "AZ104 Lab"
az account management-group create --name mg-az104-lab-prod --parent mg-az104-lab
az account management-group subscription add --name mg-az104-lab-prod --subscription <sub-id>

# Policy: custom definition at the MG + Audit; built-in Allowed locations + Deny at the RG
az policy definition create --name audit-required-tag --management-group mg-az104-lab \
  --rules policies/audit-required-tag.rules.json --params policies/audit-required-tag.params.json --mode Indexed
az policy assignment create --name deny-non-eastus2 --scope <rg-id> \
  --policy e56962a6-4747-49cd-b67b-bf8b01975c4c --params '{"listOfAllowedLocations":{"value":["eastus2"]}}'
az policy state trigger-scan --resource-group rg-az104-project09

# Every policy assignment that applies to the RG, including inherited ones
az rest --method get \
  --url "https://management.azure.com/subscriptions/<sub-id>/resourceGroups/rg-az104-project09/providers/Microsoft.Authorization/policyAssignments?api-version=2023-04-01&\$filter=atScope()"

# Locks
az lock create --name lock-rg-nodelete --lock-type CanNotDelete --resource-group rg-az104-project09
az lock create --name lock-nsg-readonly --lock-type ReadOnly --resource-group rg-az104-project09 \
  --resource nsg-p09-app --resource-type Microsoft.Network/networkSecurityGroups
```

### Method 3: Bicep / ARM

ARM can't create Entra ID users and groups or management groups. Create the identities first (`deploy.sh` steps 2–3 or the portal) and pass their object IDs in. Run it on a clean subscription (after `cleanup.sh`), because the custom role name must be unique.

```bash
az deployment sub create --location eastus2 --template-file main.bicep \
  --parameters parameters.json \
  --parameters budgetEmail='you@example.com' \
               vmOperatorsGroupObjectId='<group-object-id>' readerUserObjectId='<user2-object-id>'
```

The Bicep stores the custom policy definition at the **subscription** and assigns the Audit policy at the **RG**, because management groups are tenant-level. `deploy.sh` uses the management group.

### Method 4: Azure PowerShell

```powershell
Connect-AzAccount -Tenant <tenant-id>
./deploy.ps1 -BudgetEmail you@example.com
```

## Test Results

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | az104-user1 department | **IT-Services** | ✅ |
| 2 | az104-user2 department | **Finance** | ✅ |
| 3 | az104-user1 in grp-az104-vm-operators | **true** | ✅ |
| 4 | Custom role write/delete actions | **0** | ✅ |
| 5 | Group role on the RG | **AZ104 VM Operator** | ✅ |
| 6 | az104-user2 role on the RG | **Reader** | ✅ |
| 7 | Test-user roles on the **subscription** | **0** (narrowest scope) | ✅ |
| 8 | Subscription parent | **mg-az104-lab-prod** | ✅ |
| 9 | `audit-env-tag` seen from the RG | Inherited from **mg-az104-lab** | ✅ portal (screenshot 16) – see Lessons Learned |
| 10 | Deny – NSG in West US | **RequestDisallowedByPolicy** | ✅ |
| 11 | Audit – NSG with no tags | **Succeeded** (Audit doesn't block) | ✅ |
| 12 | Compliance nsg-p09-untagged | **NonCompliant** | ✅ |
| 13 | Compliance nsg-p09-app | **Compliant** | ✅ |
| 14 | CanNotDelete – delete an NSG | **ScopeLocked** | ✅ |
| 15 | ReadOnly – add a rule to nsg-p09-app | **ScopeLocked** | ✅ |
| 16 | CanNotDelete – add a rule to nsg-p09-untagged | **Succeeded** (changes still allowed) | ✅ |
| 17 | Budget alerts | **3** (50 %, 80 % actual, 100 % forecast) | ✅ |
| – | Sign in as user1 / user2 (portal) | user1 can't create; user2 can view, not change | ✅ |
| – | Dynamic User group | Greyed out – needs Entra ID P1/P2 | ⚠️ not available |

## Screenshots

```
screenshots/
├── 00 gui/   ← built and tested by hand in the Azure Portal
└── 01 cli/   ← the same build automated with the scripts in this folder
```

Each folder is numbered in the order the steps were done. Subscription IDs, tenant IDs, the tenant domain (`…onmicrosoft.com`) and email addresses are blurred.

<!-- SCREENSHOTS:START -->

### Portal (GUI) – `screenshots/00 gui/`

Built and tested by hand in the Azure Portal. The optional test VM (Part 14 of the walkthrough) was skipped.

| File | Shows |
|---|---|
| `00 Resource Group Creation.png` | Resource group rg-az104-project09 in East US 2 with tags |
| `01 Entra ID Licence Message.png` | Tenant on **Entra ID Free**; *Try / Buy* greyed out – licences are managed in the Microsoft 365 admin center |
| `02 User1 Properties.png` | az104-user1: department **IT-Services**, job title, usage location |
| `03 User2 Properties.png` | az104-user2: department **Finance** |
| `04 Group VM Operators Members.png` | grp-az104-vm-operators (Assigned) with az104-user1 |
| `05 Dynamic User Cannot Be Created.png` | *Dynamic User* membership type greyed out – needs Entra ID P1/P2 |
| `06 Custom Role Permissions.png` | Custom role AZ104 VM Operator – the 10 permissions |
| `07 Custom Role JSON.png` | Custom role JSON – actions, no write/delete, assignable scope |
| `08 RG Role Assignments.png` | Role assignments: group → AZ104 VM Operator, user2 → Reader |
| `09 Check Access User1.png` | Check access: user1 gets the custom role **through the group** |
| `10 NSG App Created.png` | nsg-p09-app – the ReadOnly lock target |
| `11 Management Group Hierarchy.png` | Tenant Root Group → AZ104 Lab → AZ104 Lab - Prod |
| `12 Subscription Moved To MG.png` | Subscription moved under AZ104 Lab - Prod |
| `13 Custom Policy Definition.png` | Custom definition audit-required-tag stored at mg-az104-lab |
| `14 Audit Policy Assigned At MG.png` | audit-env-tag assigned at mg-az104-lab with effect **Audit** |
| `15 Allowed Locations Assigned At RG.png` | deny-non-eastus2 – built-in Allowed locations = East US 2 at the RG |
| `16 RG Inherited Policy Assignments.png` | **Test 9:** deny-non-eastus2 (RG) and audit-env-tag **inherited** from AZ104 Lab |
| `17 Policy Deny West US.png` | **Test 10:** NSG in West US – **disallowed by policy** |
| `18 NSG Untagged Created.png` | **Test 11:** nsg-p09-untagged created with no tags – Audit doesn't block |
| `19 Policy Compliance Non-Compliant.png` | **Tests 12–13:** nsg-p09-untagged **Non-compliant**, nsg-p09-app Compliant |
| `20 RG Lock CanNotDelete.png` | lock-rg-nodelete (Delete) on the resource group |
| `21 NSG Lock ReadOnly.png` | lock-nsg-readonly (Read-only) on nsg-p09-app, plus the inherited RG lock |
| `22 Lock Blocks Delete.png` | **Test 14:** deleting nsg-p09-untagged fails – the scope is locked |
| `23 Lock Blocks NSG Rule.png` | **Test 15:** adding a rule to nsg-p09-app fails – ReadOnly |
| `24 Lock Blocks RG Delete.png` | Deleting the resource group fails while it's locked |
| `25 Budget Created.png` | budget-az104-project09 – 5 per month at RG scope |
| `26 Budget Alert Conditions.png` | **Test 17:** alerts at 50 % and 80 % actual, 100 % forecasted |
| `27 User1 Sees Only RG.png` | Signed in as az104-user1 – the resource groups the test user can see |
| `28 User1 Create Denied.png` | az104-user1 can't create a resource – no write permission |
| `29 User2 Reader View.png` | az104-user2 (Reader) can view but not change |
| `30 Clean Up.png` | Clean-up – resource group, management groups, custom role, group and users removed; NetworkWatcherRG untouched |

**00 Resource Group Creation** – Resource group rg-az104-project09 in East US 2 with tags

![00 Resource Group Creation](screenshots/00%20gui/00%20Resource%20Group%20Creation.png)

**01 Entra ID Licence Message** – Tenant on **Entra ID Free**; *Try / Buy* greyed out – licences are managed in the Microsoft 365 admin center

![01 Entra ID Licence Message](screenshots/00%20gui/01%20Entra%20ID%20Licence%20Message.png)

**02 User1 Properties** – az104-user1: department **IT-Services**, job title, usage location

![02 User1 Properties](screenshots/00%20gui/02%20User1%20Properties.png)

**03 User2 Properties** – az104-user2: department **Finance**

![03 User2 Properties](screenshots/00%20gui/03%20User2%20Properties.png)

**04 Group VM Operators Members** – grp-az104-vm-operators (Assigned) with az104-user1

![04 Group VM Operators Members](screenshots/00%20gui/04%20Group%20VM%20Operators%20Members.png)

**05 Dynamic User Cannot Be Created** – *Dynamic User* membership type greyed out – needs Entra ID P1/P2

![05 Dynamic User Cannot Be Created](screenshots/00%20gui/05%20Dynamic%20User%20Cannot%20Be%20Created.png)

**06 Custom Role Permissions** – Custom role AZ104 VM Operator – the 10 permissions

![06 Custom Role Permissions](screenshots/00%20gui/06%20Custom%20Role%20Permissions.png)

**07 Custom Role JSON** – Custom role JSON – actions, no write/delete, assignable scope

![07 Custom Role JSON](screenshots/00%20gui/07%20Custom%20Role%20JSON.png)

**08 RG Role Assignments** – Role assignments: group → AZ104 VM Operator, user2 → Reader

![08 RG Role Assignments](screenshots/00%20gui/08%20RG%20Role%20Assignments.png)

**09 Check Access User1** – Check access: user1 gets the custom role **through the group**

![09 Check Access User1](screenshots/00%20gui/09%20Check%20Access%20User1.png)

**10 NSG App Created** – nsg-p09-app – the ReadOnly lock target

![10 NSG App Created](screenshots/00%20gui/10%20NSG%20App%20Created.png)

**11 Management Group Hierarchy** – Tenant Root Group → AZ104 Lab → AZ104 Lab - Prod

![11 Management Group Hierarchy](screenshots/00%20gui/11%20Management%20Group%20Hierarchy.png)

**12 Subscription Moved To MG** – Subscription moved under AZ104 Lab - Prod

![12 Subscription Moved To MG](screenshots/00%20gui/12%20Subscription%20Moved%20To%20MG.png)

**13 Custom Policy Definition** – Custom definition audit-required-tag stored at mg-az104-lab

![13 Custom Policy Definition](screenshots/00%20gui/13%20Custom%20Policy%20Definition.png)

**14 Audit Policy Assigned At MG** – audit-env-tag assigned at mg-az104-lab with effect **Audit**

![14 Audit Policy Assigned At MG](screenshots/00%20gui/14%20Audit%20Policy%20Assigned%20At%20MG.png)

**15 Allowed Locations Assigned At RG** – deny-non-eastus2 – built-in Allowed locations = East US 2 at the RG

![15 Allowed Locations Assigned At RG](screenshots/00%20gui/15%20Allowed%20Locations%20Assigned%20At%20RG.png)

**16 RG Inherited Policy Assignments** – **Test 9:** deny-non-eastus2 (RG) and audit-env-tag **inherited** from AZ104 Lab

![16 RG Inherited Policy Assignments](screenshots/00%20gui/16%20RG%20Inherited%20Policy%20Assignments.png)

**17 Policy Deny West US** – **Test 10:** NSG in West US – **disallowed by policy**

![17 Policy Deny West US](screenshots/00%20gui/17%20Policy%20Deny%20West%20US.png)

**18 NSG Untagged Created** – **Test 11:** nsg-p09-untagged created with no tags – Audit doesn't block

![18 NSG Untagged Created](screenshots/00%20gui/18%20NSG%20Untagged%20Created.png)

**19 Policy Compliance Non-Compliant** – **Tests 12–13:** nsg-p09-untagged **Non-compliant**, nsg-p09-app Compliant

![19 Policy Compliance Non-Compliant](screenshots/00%20gui/19%20Policy%20Compliance%20Non-Compliant.png)

**20 RG Lock CanNotDelete** – lock-rg-nodelete (Delete) on the resource group

![20 RG Lock CanNotDelete](screenshots/00%20gui/20%20RG%20Lock%20CanNotDelete.png)

**21 NSG Lock ReadOnly** – lock-nsg-readonly (Read-only) on nsg-p09-app, plus the inherited RG lock

![21 NSG Lock ReadOnly](screenshots/00%20gui/21%20NSG%20Lock%20ReadOnly.png)

**22 Lock Blocks Delete** – **Test 14:** deleting nsg-p09-untagged fails – the scope is locked

![22 Lock Blocks Delete](screenshots/00%20gui/22%20Lock%20Blocks%20Delete.png)

**23 Lock Blocks NSG Rule** – **Test 15:** adding a rule to nsg-p09-app fails – ReadOnly

![23 Lock Blocks NSG Rule](screenshots/00%20gui/23%20Lock%20Blocks%20NSG%20Rule.png)

**24 Lock Blocks RG Delete** – Deleting the resource group fails while it's locked

![24 Lock Blocks RG Delete](screenshots/00%20gui/24%20Lock%20Blocks%20RG%20Delete.png)

**25 Budget Created** – budget-az104-project09 – 5 per month at RG scope

![25 Budget Created](screenshots/00%20gui/25%20Budget%20Created.png)

**26 Budget Alert Conditions** – **Test 17:** alerts at 50 % and 80 % actual, 100 % forecasted

![26 Budget Alert Conditions](screenshots/00%20gui/26%20Budget%20Alert%20Conditions.png)

**27 User1 Sees Only RG** – Signed in as az104-user1 – the resource groups the test user can see

![27 User1 Sees Only RG](screenshots/00%20gui/27%20User1%20Sees%20Only%20RG.png)

**28 User1 Create Denied** – az104-user1 can't create a resource – no write permission

![28 User1 Create Denied](screenshots/00%20gui/28%20User1%20Create%20Denied.png)

**29 User2 Reader View** – az104-user2 (Reader) can view but not change

![29 User2 Reader View](screenshots/00%20gui/29%20User2%20Reader%20View.png)

**30 Clean Up** – Clean-up – resource group, management groups, custom role, group and users removed; NetworkWatcherRG untouched

![30 Clean Up](screenshots/00%20gui/30%20Clean%20Up.png)

### Azure CLI – `screenshots/01 cli/`

Rebuilt from scratch with `deploy.sh`, tested with `test-governance.sh`, removed with `cleanup.sh`. Full output is in [`test-results.txt`](test-results.txt).

| File | Shows |
|---|---|
| `00 CLI Deploy.png` | `deploy.sh` steps [1/8]–[8/8] |
| `01 CLI Verification Identity.png` | VERIFICATION: users and departments, group members, custom role actions |
| `02 CLI Verification Governance.png` | VERIFICATION: role assignments on the RG, management group hierarchy, policy assignments, budget |
| `03 CLI Tests Identity and RBAC.png` | `test-governance.sh` PRE-CHECK and Tests 1–7 |
| `04 CLI Tests MG and Policy.png` | Tests 8–13: hierarchy, inheritance, Deny (West US), Audit (untagged), compliance |
| `05 CLI Tests Locks and Budget.png` | Tests 14–17: locks and budget alerts |
| `06 CLI Test Summary.png` | SUMMARY table |
| `07 CLI Clean up.png` | `cleanup.sh` steps [1/7]–[7/7] |
| `08 CLI Clean up Verification.png` | Clean-up verification: RG gone, management groups gone, no custom role or test users, NetworkWatcherRG left in place |

**00 CLI Deploy** – `deploy.sh` steps [1/8]–[8/8]

![00 CLI Deploy](screenshots/01%20cli/00%20CLI%20Deploy.png)

**01 CLI Verification Identity** – VERIFICATION: users and departments, group members, custom role actions

![01 CLI Verification Identity](screenshots/01%20cli/01%20CLI%20Verification%20Identity.png)

**02 CLI Verification Governance** – VERIFICATION: role assignments on the RG, management group hierarchy, policy assignments, budget

![02 CLI Verification Governance](screenshots/01%20cli/02%20CLI%20Verification%20Governance.png)

**03 CLI Tests Identity and RBAC** – `test-governance.sh` PRE-CHECK and Tests 1–7

![03 CLI Tests Identity and RBAC](screenshots/01%20cli/03%20CLI%20Tests%20Identity%20and%20RBAC.png)

**04 CLI Tests MG and Policy** – Tests 8–13: hierarchy, inheritance, Deny (West US), Audit (untagged), compliance

![04 CLI Tests MG and Policy](screenshots/01%20cli/04%20CLI%20Tests%20MG%20and%20Policy.png)

**05 CLI Tests Locks and Budget** – Tests 14–17: locks and budget alerts

![05 CLI Tests Locks and Budget](screenshots/01%20cli/05%20CLI%20Tests%20Locks%20and%20Budget.png)

**06 CLI Test Summary** – SUMMARY table

![06 CLI Test Summary](screenshots/01%20cli/06%20CLI%20Test%20Summary.png)

**07 CLI Clean up** – `cleanup.sh` steps [1/7]–[7/7]

![07 CLI Clean up](screenshots/01%20cli/07%20CLI%20Clean%20up.png)

**08 CLI Clean up Verification** – Clean-up verification: RG gone, management groups gone, no custom role or test users, NetworkWatcherRG left in place

![08 CLI Clean up Verification](screenshots/01%20cli/08%20CLI%20Clean%20up%20Verification.png)
<!-- SCREENSHOTS:END -->

## Key Takeaways

1. **RBAC answers *who can do what*; Azure Policy answers *what is allowed at all*.** An Owner still can't create a West US resource when the Deny policy says no.
2. **Assign roles to groups, at the narrowest scope.** Role assignments inherit downwards, so a role on the subscription reaches every resource group.
3. **An inherited assignment can only be removed where it was made.** The resource group's IAM page refuses with *"inherited role assignments cannot be removed"*.
4. **Custom roles are JSON:** `Actions`, `NotActions`, `DataActions`, `NotDataActions`, `AssignableScopes`. `NotActions` trims that role; it is **not** a deny.
5. **Dynamic groups need Entra ID P1/P2**, and licences are now managed in the **Microsoft 365 admin center**.
6. **A policy definition's location limits where it can be assigned.** Stored at `mg-az104-lab`, it can be assigned there and below.
7. **Deny is preventive; Audit is detective.** Deny blocks new non-compliant resources; Audit only reports them. Neither deletes existing resources, and only Modify / DeployIfNotExists can remediate.
8. **Locks beat RBAC.** Even an Owner can't delete a CanNotDelete resource until the lock is removed. ReadOnly also blocks changes.
9. **Budgets only alert.** They never stop spending.
10. **Clean-up order matters:** locks → role assignments → custom role; subscription out → child management group → parent.

## Test Yourself

1. user1 is in a group that has a role on the subscription. Can user1 use that role in a resource group of that subscription?
2. You try to remove a role assignment on a resource group and get *"inherited role assignments cannot be removed"*. What do you do?
3. A custom role has `"NotActions": ["Microsoft.Compute/virtualMachines/delete"]`. The same user also has Contributor. Can they delete VMs?
4. You need users added to a group automatically when their department is *IT*. What do you need?
5. You assigned *Allowed locations = eastus2*. Can you still create a **resource group** in West Europe?
6. Which policy effect reports a resource but doesn't block it? Which one blocks it?
7. A resource group has a CanNotDelete lock. Can you add a VM? Delete one?
8. You saved a custom policy definition at a subscription. Can you assign it at a management group above it?
9. After deleting your management groups, `az account management-group list` returns *AuthorizationFailed*. Why?
10. What does a budget do when spending reaches 100 %?

<details>
<summary>Answers</summary>

1. **Yes** – role assignments inherit downwards (MG → subscription → RG → resource).
2. Remove it **at the scope it came from** (the subscription or management group shown in the Scope column).
3. **Yes** – NotActions only trims that one role; Contributor still allows delete. Permissions are **additive**.
4. A **dynamic user group** with the rule `(user.department -eq "IT")` – which needs **Entra ID P1/P2**.
5. **Yes** – *Allowed locations* ignores resource groups. Use **Allowed locations for resource groups** too.
6. **Audit** reports; **Deny** blocks.
7. **Yes** to adding, **No** to deleting.
8. **No** – a definition can only be assigned at its location **or below**.
9. Your Owner role came from **creating** the management groups and was deleted with them. Subscription Owner doesn't include the Tenant Root Group; a Global Administrator would need **elevate access**.
10. It **sends alerts**. It doesn't stop anything unless an action group automates it.
</details>

## Lessons Learned

- **No dynamic group in this tenant.** *Dynamic User* was greyed out (Entra ID Free). The Entra portal's *Try / Buy* now says licences are managed in the **Microsoft 365 admin center**, and that refused my personal Microsoft account (*"Login is not supported for consumer users without business presence"*). Trials also convert to a paid 12-month subscription unless cancelled, so I documented the limitation instead.
- **I assigned the roles at the subscription by mistake in the portal build.** In clean-up, the resource group's IAM page said *"inherited role assignments cannot be removed"*, and the Scope column showed **Subscription (Inherited)**. I removed them at the subscription. It meant the test users could reach every resource group, not just this one. `deploy.sh` now assigns at the RG, and **Test 7** checks there are no test-user roles on the subscription.
- **Copying JSON from a formatted view broke the custom role.** The pasted actions had list numbers in front and no commas, and the portal said *malformed JSON*. Pasting plain text with the commas fixed it.
- **Audit policies can't be remediated.** The Remediation tab said *"This policy does not support remediation tasks"*. Only **Modify** and **DeployIfNotExists** support remediation, and they need a managed identity.
- **The subscription ended up directly under AZ104 Lab**, so clean-up had to move it from there to the **Tenant Root Group** before the management groups could be deleted, children first.
- **After deleting the management groups, `az account management-group list` returned AuthorizationFailed.** The Owner role I had on them came from creating them, and subscription Owner doesn't include the Tenant Root Group. It confirmed the groups were gone.
- **The CLI didn't show the policy inherited from the management group.** `az policy assignment list --disable-scope-strict-match` only listed the RG's own assignment in the first CLI run, so Test 9 was verified in the portal (screenshot 16). The scripts now query the REST API with `$filter=atScope()`, which returns assignments from every scope above the RG.
- **Screenshot names need checking before committing.** Two files had been saved as `.png.png`, and one stray copy had a single-digit number. I renamed them so the README links work.

### Next Project

**Project 10 – Scale Sets, App Service & Container Apps** | VM Scale Set with autoscale rules; Bicep deployment; App Service with a deployment slot and slot swap; Container App | Availability and elasticity, change management (staging slots), secure deployment
