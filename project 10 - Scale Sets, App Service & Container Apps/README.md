# Project 10 – Scale Sets, App Service & Container Apps (Security+ Aligned)

## Overview

This project runs workloads that **grow and shrink with demand**, and releases a new version **without downtime**. Everything is proved with real traffic and real CPU load:

1. **Container Apps scale to zero:** a serverless container with HTTPS ingress, **min 0 / max 3** replicas and an HTTP scale rule. Idle, it runs nothing and costs nothing.
2. **Blue/green release with revisions:** v2 runs next to v1, then traffic moves **80/20 → 100 % v2 → rollback to 100 % v1**, with no downtime and no redeployment.
3. **VM Scale Set autoscale:** a Flexible scale set with **no public IP**. Real CPU load (started with Run command, no SSH) **scales it out**, and removing the load **scales it back in**.
4. **App Service deployment slots** were planned but **couldn't be built**: the subscription has **0 App Service quota** (P0v3 and S1). The same blue/green lesson is shown with Container App revisions, and the slot facts are in the exam notes.

```
Users ──HTTPS──▶ ca-az104-p10 (Container Apps, Multiple revision mode)
                   ├── 80 % ──▶ revision --v1  quickstart image     min 0 · max 3 · HTTP 10
                   └── 20 % ──▶ revision --v2  aci-helloworld        0 % → 20 % → 100 % → 0 %
                 environment cae-az104-p10 (Consumption, no logs = free grant)

vnet-p10 10.30.0.0/16 · snet-vmss 10.30.1.0/24 · nsg-p10
  vmss-az104-p10 (Flexible, Ubuntu 24.04, D2s_v3, no public IP, no load balancer)
    instance 1 ── CPU > 50 % ──▶ instance 2 (3) ── CPU < 20 % ──▶ back to 1
  autoscale-vmss-p10: min 1 · max 3 · default 1 · cooldown 5 min

App Service plan + slots: NOT BUILT (0 quota for P0v3 and S1)
```

## Project Objectives

- Create a **Container Apps environment** (Consumption, no log destination) and a **Container App** with external HTTPS ingress
- Configure **scale rules** (HTTP concurrency) with **min replicas 0** and watch it **scale to zero**
- Switch to **Multiple revision mode**, deploy **v2** as a new revision, and **split traffic** between revisions
- **Cut over** to v2 and **roll back** to v1 without downtime
- Create a **Flexible VM Scale Set** with **no public IP** and **no load balancer**
- Configure **autoscale** with paired scale-out and scale-in rules, and prove both with real CPU load
- Register the **resource providers** a new subscription needs (Microsoft.App, Microsoft.Insights)
- Attempt an **App Service plan with deployment slots**, and document the **quota** limit
- Build it in the Azure Portal, then with Azure CLI, **Bicep**/ARM and PowerShell

## How It Works – The Office Building Analogy

| Azure | Office building |
|---|---|
| VM Scale Set | A **team of identical desk clerks** |
| Autoscale | The **manager who calls in an extra clerk** when the queue is long (CPU > 50 %) and **sends one home** when it's quiet (CPU < 20 %) |
| Cooldown | **Waiting five minutes** before changing staff again, so clerks aren't called in and sent home every minute |
| Container App | A **pop-up stand** that appears when customers arrive and **packs away completely** when nobody's there (scale to zero) |
| Cold start | The **few seconds to set the stand up** for the first customer after a quiet spell |
| Revision | A **new version of the stand**, set up next to the old one |
| Traffic split | The **sign at the entrance** sending 80 % of customers to the old stand and 20 % to the new one |
| Cut-over / rollback | **Moving the sign** completely to the new stand, or back to the old one |
| App Service deployment slot | A **furnished spare office next door**: set it up, then **swap the nameplates** (not available here) |
| Run command | A **phone call to the clerk's desk**: no need to walk in through the door (no SSH, no public IP) |

## Architecture

![Architecture diagram](architecture-diagram.png)

| Component | Name | Details |
|---|---|---|
| Region | East US 2 | |
| Resource group | `rg-az104-project10` | Tagged: Environment, CostCenter, Owner, Project |
| Container Apps environment | `cae-az104-p10` | Consumption only, **no log destination** (no Log Analytics cost) |
| Container App | `ca-az104-p10` | External HTTPS ingress, port 80, **Multiple** revision mode |
| Revision v1 | `ca-az104-p10--…` (quickstart) | Microsoft's Container Apps hello-world image |
| Revision v2 | `ca-az104-p10--v2` | `mcr.microsoft.com/azuredocs/aci-helloworld:latest` |
| Scale | min **0** · max **3** | HTTP rule `http-rule`: 10 concurrent requests per replica |
| VNet | `vnet-p10` | 10.30.0.0/16 – `snet-vmss` 10.30.1.0/24, `nsg-p10` (default rules) |
| Scale set | `vmss-az104-p10` | **Flexible**, Ubuntu 24.04, Standard_D2s_v3, Standard SSD, **no public IP**, **no load balancer** |
| Autoscale | `autoscale-vmss-p10` | min 1 · max 3 · default 1 |
| App Service | – | **Not built**: 0 quota for P0v3 and S1 App Service instances |

### Traffic steps (Container App)

| Step | v1 | v2 | Result |
|---|---|---|---|
| v2 deployed | 100 % | 0 % (CLI) / 100 % (portal, see Lessons Learned) | v2 testable on its own revision URL |
| Split | **80 %** | **20 %** | 30 requests: about 24 v1, 6 v2 |
| Cut-over | 0 % | **100 %** | All requests v2 – no downtime |
| Rollback | **100 %** | 0 % | All requests v1 again |

### Autoscale rules

| Rule | Metric | Condition | Duration | Action | Cooldown |
|---|---|---|---|---|---|
| Scale out | Percentage CPU (average) | **> 50 %** | 5 min | **+1** instance | 5 min |
| Scale in | Percentage CPU (average) | **< 20 %** | 5 min | **−1** instance | 5 min |

The 30-point gap between the thresholds stops the scale set **flapping** (adding and removing instances over and over).

## Security+ Alignment

| Security+ concept | How this project demonstrates it |
|---|---|
| **Availability (CIA triad)** | Autoscale adds capacity under load; Container Apps add replicas per HTTP concurrency |
| **Scalability and elasticity** | Scale out and in automatically, including scale to zero |
| **Change management** | New versions run beside the old one, are tested on their own URL, rolled out gradually and rolled back instantly |
| **Resilience / rollback** | Rollback = moving traffic back to v1, no rebuild |
| **Attack surface reduction** | No public IPs or SSH on the scale set; Run command over the Azure control plane instead |
| **Secure by default** | Subnet NSG denies inbound internet traffic; Container Apps ingress is HTTPS-only by default |
| **Least functionality** | No load balancer, no logs workspace, no extra services beyond what the test needs |
| **Capacity planning / cost control** | Min/max limits cap the scale set; scale to zero removes idle cost; resources deleted after testing |
| **Supply chain (images)** | Container images pulled only from Microsoft's registry (`mcr.microsoft.com`) |
| **Asset management** | Every resource tagged with Environment, CostCenter, Owner, Project |

## Tools Used

| Tool | Purpose |
|---|---|
| Azure Portal | Manual build and tests |
| Azure CLI (Bash) + `containerapp` extension | `deploy.sh`, `test-compute.sh`, `cleanup.sh` |
| Bicep / ARM | `main.bicep`, `azuredeploy.json` |
| Azure PowerShell | `deploy.ps1` (reference) |
| curl | 30-request loops counting which revision answered |
| Run command | CPU load on a scale set instance with no SSH or public IP |
| systemd-run | Keeps the CPU load running after Run command returns |
| draw.io | Architecture diagram |

## Repository Contents

| File | Description |
|---|---|
| `deploy.sh` | Azure CLI build of the **"before"** state: providers, network, Container App v1 (traffic pinned), scale set, autoscale – with verification output |
| `test-compute.sh` | Tests 1–14: Container App status and scale, v2 with 0 % traffic, 80/20 split, cut-over, rollback, scale set checks, CPU load → scale out, load stopped → scale in |
| `cleanup.sh` | Deletes `rg-az104-project10` (leaves `NetworkWatcherRG` and the provider registrations alone) |
| `main.bicep` / `azuredeploy.json` | Bicep and compiled ARM template (finished state; `deployVmss` parameter) |
| `parameters.json` | Parameters (SSH public key passed at deploy time) |
| `deploy.ps1` | Azure PowerShell: providers and network with Az cmdlets, then the ARM template |
| `notes-tips-tricks.md` | AZ-104 exam notes on Scale Sets, autoscale, App Service, Container Apps and Bicep |
| `architecture-diagram.png` | Architecture diagram |
| `screenshots/00 gui/` | Portal build and test evidence |
| `screenshots/01 cli/` | CLI build and test evidence |

## Deployment Instructions

### Prerequisites

- Azure subscription, logged in: `az login --tenant <tenant-id>`
- Azure CLI (the `containerapp` extension is added by `deploy.sh`), Git and curl (Ubuntu or Cloud Shell)
- Quota for up to 3 × 2-vCPU VMs (`az vm list-usage --location eastus2 -o table`)

### Cost

| Item | Approx. cost |
|---|---|
| VNet, NSG, resource providers | **Free** |
| Container Apps environment (no logs) + Container App | **Free** – inside the monthly grant (180,000 vCPU-s, 360,000 GiB-s, 2 million requests) |
| VM Scale Set instance (Standard_D2s_v3 + Standard SSD) | **~$0.10/hour each**, 1–3 instances |
| Autoscale settings, Run command | **Free** |
| App Service plan | **Not created** (0 quota). It would bill ~$0.08–0.10/hour for the **plan**, even with no app |
| **Total** | **≈ $0.15–0.30** for a same-day build |

### Method 1: Azure Portal

1. **Free:** resource group, `nsg-p10`, `vnet-p10` / `snet-vmss`.
2. **Free:** Container Apps environment (Consumption, *Don't save logs*) and `ca-az104-p10` with the quickstart image, HTTPS ingress; scale min 0 / max 3, HTTP rule; replicas drop to 0 when idle.
3. **Free:** revision mode **Multiple** (set with `az containerapp revision set-mode` – the portal button wasn't there), revision **v2** (`aci-helloworld`), traffic 80/20, cut-over to v2, rollback to v1.
4. **App Service:** plan creation failed – *Current Limit (P0v3 App Service instances): 0*, then the same for S1.
5. **Charged from here:** `vmss-az104-p10` (Flexible, 1 instance); register **Microsoft.Insights**; autoscale 1–3 with CPU rules; CPU load with Run command → scale out → scale in.
6. Delete the scale set, then the resource group.

### Method 2: Azure CLI (Bash) – Primary

```bash
chmod +x *.sh
./deploy.sh          # ~10 minutes - scale set charges start at step [6/7]
./test-compute.sh    # ~35-50 minutes - Tests 1-14
./cleanup.sh         # straight away
```

Key commands:

```bash
# Container Apps: environment with no logs, app that scales to zero, Multiple revision mode
az containerapp env create -g rg-az104-project10 -n cae-az104-p10 -l eastus2 --logs-destination none
az containerapp create -g rg-az104-project10 -n ca-az104-p10 --environment cae-az104-p10 \
  --image mcr.microsoft.com/k8se/quickstart:latest --target-port 80 --ingress external \
  --min-replicas 0 --max-replicas 3 --scale-rule-name http-rule --scale-rule-type http \
  --scale-rule-http-concurrency 10 --revisions-mode multiple --revision-suffix v1

# Pin traffic to the named revision, deploy v2, then shift traffic
az containerapp ingress traffic set -g rg-az104-project10 -n ca-az104-p10 --revision-weight ca-az104-p10--v1=100
az containerapp update -g rg-az104-project10 -n ca-az104-p10 \
  --image mcr.microsoft.com/azuredocs/aci-helloworld:latest --revision-suffix v2
az containerapp ingress traffic set -g rg-az104-project10 -n ca-az104-p10 \
  --revision-weight ca-az104-p10--v1=80 ca-az104-p10--v2=20

# Flexible scale set with no public IP and no load balancer
az vmss create -g rg-az104-project10 -n vmss-az104-p10 --orchestration-mode Flexible \
  --image Ubuntu2404 --vm-sku Standard_D2s_v3 --instance-count 1 \
  --vnet-name vnet-p10 --subnet snet-vmss --lb "" --admin-username azureuser --generate-ssh-keys

# Autoscale (needs Microsoft.Insights registered)
az provider register --namespace Microsoft.Insights
az monitor autoscale create -g rg-az104-project10 --resource vmss-az104-p10 \
  --resource-type Microsoft.Compute/virtualMachineScaleSets --name autoscale-vmss-p10 \
  --min-count 1 --max-count 3 --count 1
az monitor autoscale rule create -g rg-az104-project10 --autoscale-name autoscale-vmss-p10 \
  --condition "Percentage CPU > 50 avg 5m" --scale out 1 --cooldown 5
az monitor autoscale rule create -g rg-az104-project10 --autoscale-name autoscale-vmss-p10 \
  --condition "Percentage CPU < 20 avg 5m" --scale in 1 --cooldown 5

# CPU load on an instance without SSH
az vm run-command invoke -g rg-az104-project10 -n <instance-name> --command-id RunShellScript \
  --scripts "systemd-run --unit=p10-cpuload timeout 1200 sh -c 'yes > /dev/null & yes > /dev/null; wait'"
```

### Method 3: Bicep / ARM

```bash
az group create --name rg-az104-project10 --location eastus2
az provider register --namespace Microsoft.App
az provider register --namespace Microsoft.Insights
az deployment group create --resource-group rg-az104-project10 \
  --template-file main.bicep --parameters parameters.json \
  --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
# If D2s_v3 isn't available:  --parameters vmSize=Standard_D2als_v6 vmZone=1
# Container App only (free):   --parameters deployVmss=false
```

The template deploys the **finished** design. Its revision v1 starts on **latest revision** traffic, because a template can't pin traffic to a revision it's creating in the same deployment.

### Method 4: Azure PowerShell

```powershell
./deploy.ps1
```

## Test Results

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | Container App status | **Running** | ✅ |
| 2 | HTTPS page (v1) | **Azure Container Apps** | ✅ |
| 3 | Scale settings | min **0** / max **3** | ✅ |
| 4 | Revision mode | **Multiple** | ✅ |
| 5 | v2's own revision URL (0 % traffic) | **Welcome to Azure Container Instances!** | ✅ |
| 6 | Main URL with v2 at 0 % | **30 × v1** | ✅ |
| 7 | Traffic split 80/20 | v2 gets about **20 %** (portal run: 23 v1 / 7 v2) | ✅ |
| 8 | Cut-over to v2 | **30 × v2** | ✅ |
| 9 | Rollback to v1 | **30 × v1** | ✅ |
| 10 | Scale set orchestration | **Flexible** | ✅ |
| 11 | Public IPs on the scale set | **0** | ✅ |
| 12 | Autoscale | min **1** / max **3**, **2 rules** | ✅ |
| 13 | CPU load → scale out | **2 or more** instances | ✅ |
| 14 | Load stopped → scale in | **1** instance | ✅ |
| – | App Service plan with slots | Plan created | ⚠️ not available – 0 quota (P0v3, S1) |

## Screenshots

```
screenshots/
├── 00 gui/   ← built and tested by hand in the Azure Portal
└── 01 cli/   ← the same build automated with the scripts in this folder
```

Each folder is numbered in the order the steps were done. Subscription IDs, tenant IDs, email addresses and public IPs are blurred.

<!-- SCREENSHOTS:START -->

### Portal (GUI) – `screenshots/00 gui/`

Built and tested by hand in the Azure Portal. App Service deployment slots were replaced by Container App revisions (0 App Service quota).

| File | Shows |
|---|---|
| `00 Resource Group Creation.png` | Resource group rg-az104-project10 in East US 2 with tags |
| `01 VNet And Subnet.png` | vnet-p10 10.30.0.0/16 with snet-vmss 10.30.1.0/24 and nsg-p10 |
| `02 Container App Created.png` | ca-az104-p10 running, with its Application Url |
| `03 Container App Browser.png` | The app's hello-world page over HTTPS |
| `04 Container App Scale Rule.png` | Scale: min 0 · max 3 · HTTP scaling rule |
| `05 Container App Replicas.png` | Revisions and replicas – a revision **scaled to 0** when idle |
| `06 Revision Mode Multiple.png` | Revision mode switched to **Multiple** (several revisions active) |
| `07 Revision v2 Created.png` | v2 created – it took **100 %** of traffic automatically (latest-revision default); v1 scaled to 0 |
| `08 Traffic Split 80 20.png` | Traffic set to v1 **80 %** / v2 **20 %** |
| `09 Traffic Split Test.png` | 30 requests: 23 × v1 (*Azure Container Apps*), 7 × v2 (*Welcome to Azure Container Instances!*) |
| `10 Cut Over To v2.png` | Traffic 100 % v2 – every request served by v2, no downtime |
| `11 Rollback To v1.png` | Traffic 100 % v1 – rollback without redeploying |
| `12 VMSS Created.png` | vmss-az104-p10 – Flexible orchestration, 1 instance |
| `13 Autoscale Rules.png` | Autoscale min 1 / max 3 / default 1, CPU > 50 % scale out, CPU < 20 % scale in |
| `14 Scale Out Run History.png` | Run history – **scale out** after CPU load |
| `15 Instances Scaled Out.png` | Instances list after scale-out |
| `16 Scale In Run History.png` | Run history – **scale in** after the load stopped |
| `17 Clean Up.png` | Resource group deleted; NetworkWatcherRG untouched |

**00 Resource Group Creation** – Resource group rg-az104-project10 in East US 2 with tags

![00 Resource Group Creation](screenshots/00%20gui/00%20Resource%20Group%20Creation.png)

**01 VNet And Subnet** – vnet-p10 10.30.0.0/16 with snet-vmss 10.30.1.0/24 and nsg-p10

![01 VNet And Subnet](screenshots/00%20gui/01%20VNet%20And%20Subnet.png)

**02 Container App Created** – ca-az104-p10 running, with its Application Url

![02 Container App Created](screenshots/00%20gui/02%20Container%20App%20Created.png)

**03 Container App Browser** – The app's hello-world page over HTTPS

![03 Container App Browser](screenshots/00%20gui/03%20Container%20App%20Browser.png)

**04 Container App Scale Rule** – Scale: min 0 · max 3 · HTTP scaling rule

![04 Container App Scale Rule](screenshots/00%20gui/04%20Container%20App%20Scale%20Rule.png)

**05 Container App Replicas** – Revisions and replicas – a revision **scaled to 0** when idle

![05 Container App Replicas](screenshots/00%20gui/05%20Container%20App%20Replicas.png)

**06 Revision Mode Multiple** – Revision mode switched to **Multiple** (several revisions active)

![06 Revision Mode Multiple](screenshots/00%20gui/06%20Revision%20Mode%20Multiple.png)

**07 Revision v2 Created** – v2 created – it took **100 %** of traffic automatically (latest-revision default); v1 scaled to 0

![07 Revision v2 Created](screenshots/00%20gui/07%20Revision%20v2%20Created.png)

**08 Traffic Split 80 20** – Traffic set to v1 **80 %** / v2 **20 %**

![08 Traffic Split 80 20](screenshots/00%20gui/08%20Traffic%20Split%2080%2020.png)

**09 Traffic Split Test** – 30 requests: 23 × v1 (*Azure Container Apps*), 7 × v2 (*Welcome to Azure Container Instances!*)

![09 Traffic Split Test](screenshots/00%20gui/09%20Traffic%20Split%20Test.png)

**10 Cut Over To v2** – Traffic 100 % v2 – every request served by v2, no downtime

![10 Cut Over To v2](screenshots/00%20gui/10%20Cut%20Over%20To%20v2.png)

**11 Rollback To v1** – Traffic 100 % v1 – rollback without redeploying

![11 Rollback To v1](screenshots/00%20gui/11%20Rollback%20To%20v1.png)

**12 VMSS Created** – vmss-az104-p10 – Flexible orchestration, 1 instance

![12 VMSS Created](screenshots/00%20gui/12%20VMSS%20Created.png)

**13 Autoscale Rules** – Autoscale min 1 / max 3 / default 1, CPU > 50 % scale out, CPU < 20 % scale in

![13 Autoscale Rules](screenshots/00%20gui/13%20Autoscale%20Rules.png)

**14 Scale Out Run History** – Run history – **scale out** after CPU load

![14 Scale Out Run History](screenshots/00%20gui/14%20Scale%20Out%20Run%20History.png)

**15 Instances Scaled Out** – Instances list after scale-out

![15 Instances Scaled Out](screenshots/00%20gui/15%20Instances%20Scaled%20Out.png)

**16 Scale In Run History** – Run history – **scale in** after the load stopped

![16 Scale In Run History](screenshots/00%20gui/16%20Scale%20In%20Run%20History.png)

**17 Clean Up** – Resource group deleted; NetworkWatcherRG untouched

![17 Clean Up](screenshots/00%20gui/17%20Clean%20Up.png)

### Azure CLI – `screenshots/01 cli/`

Rebuilt from scratch with `deploy.sh`, tested with `test-compute.sh`, removed with `cleanup.sh`.

| File | Shows |
|---|---|
| `00 CLI Deploy.png` | `deploy.sh` – login check to step [5/7] (traffic pinned to v1) |
| `01 CLI Deploy Scale Set.png` | `deploy.sh` steps [6/7]–[7/7] – scale set and autoscale |
| `02 CLI Verification.png` | VERIFICATION – Container App, revisions and traffic, scale set (no public IP, no LB), autoscale rules |
| `03 CLI Pre-check and Tests 1-4.png` | `test-compute.sh` PRE-CHECK and Tests 1–4 |
| `04 CLI Tests 5-6 Deploy v2.png` | Tests 5–6 – v2 created with 0 % traffic, its revision URL, main URL still 30 × v1 |
| `05 CLI Tests 7-9 Traffic.png` | Tests 7–9 – 80/20 split, cut-over to v2, rollback to v1 |
| `06 CLI Tests 10-12 Scale Set.png` | Tests 10–12 – Flexible, 0 public IPs, autoscale 1/3 with 2 rules |
| `07 CLI Test 13 Scale Out.png` | Test 13 – CPU load via Run command, instance count rising to 2+ |
| `08 CLI Test 14 Scale In.png` | Test 14 – load stopped, instance count back to 1, autoscale history |
| `09 CLI Test Summary.png` | SUMMARY table |
| `10 CLI Clean up.png` | `cleanup.sh` – resources listed, deletion started, `az group exists` → false |

**00 CLI Deploy** – `deploy.sh` – login check to step [5/7] (traffic pinned to v1)

![00 CLI Deploy](screenshots/01%20cli/00%20CLI%20Deploy.png)

**01 CLI Deploy Scale Set** – `deploy.sh` steps [6/7]–[7/7] – scale set and autoscale

![01 CLI Deploy Scale Set](screenshots/01%20cli/01%20CLI%20Deploy%20Scale%20Set.png)

**02 CLI Verification** – VERIFICATION – Container App, revisions and traffic, scale set (no public IP, no LB), autoscale rules

![02 CLI Verification](screenshots/01%20cli/02%20CLI%20Verification.png)

**03 CLI Pre-check and Tests 1-4** – `test-compute.sh` PRE-CHECK and Tests 1–4

![03 CLI Pre-check and Tests 1-4](screenshots/01%20cli/03%20CLI%20Pre-check%20and%20Tests%201-4.png)

**04 CLI Tests 5-6 Deploy v2** – Tests 5–6 – v2 created with 0 % traffic, its revision URL, main URL still 30 × v1

![04 CLI Tests 5-6 Deploy v2](screenshots/01%20cli/04%20CLI%20Tests%205-6%20Deploy%20v2.png)

**05 CLI Tests 7-9 Traffic** – Tests 7–9 – 80/20 split, cut-over to v2, rollback to v1

![05 CLI Tests 7-9 Traffic](screenshots/01%20cli/05%20CLI%20Tests%207-9%20Traffic.png)

**06 CLI Tests 10-12 Scale Set** – Tests 10–12 – Flexible, 0 public IPs, autoscale 1/3 with 2 rules

![06 CLI Tests 10-12 Scale Set](screenshots/01%20cli/06%20CLI%20Tests%2010-12%20Scale%20Set.png)

**07 CLI Test 13 Scale Out** – Test 13 – CPU load via Run command, instance count rising to 2+

![07 CLI Test 13 Scale Out](screenshots/01%20cli/07%20CLI%20Test%2013%20Scale%20Out.png)

**08 CLI Test 14 Scale In** – Test 14 – load stopped, instance count back to 1, autoscale history

![08 CLI Test 14 Scale In](screenshots/01%20cli/08%20CLI%20Test%2014%20Scale%20In.png)

**09 CLI Test Summary** – SUMMARY table

![09 CLI Test Summary](screenshots/01%20cli/09%20CLI%20Test%20Summary.png)

**10 CLI Clean up** – `cleanup.sh` – resources listed, deletion started, `az group exists` → false

![10 CLI Clean up](screenshots/01%20cli/10%20CLI%20Clean%20up.png)
<!-- SCREENSHOTS:END -->

## Key Takeaways

1. **Autoscale needs both directions.** A scale-out rule without a scale-in rule adds instances and never removes them. Leave a gap between the thresholds to avoid flapping.
2. **Autoscale depends on Microsoft.Insights.** On a new subscription the provider may not be registered, and saving fails until it is.
3. **A scale set's network configuration is a template.** Every new instance gets whatever it says, including a public IP if one is enabled.
4. **Container Apps can scale to zero.** Min replicas 0 means no cost when idle, at the price of a short cold start.
5. **Every template change creates a new revision.** In **Multiple** mode, revisions run side by side and share traffic by percentage.
6. **New revisions get 100 % by default** ("latest revision"). Pin traffic to named revisions before deploying when you want a controlled rollout.
7. **Rollback is a traffic change, not a redeployment.** That's the same idea as swapping App Service slots back.
8. **App Service slots need Standard or higher, and the plan must have quota.** The plan bills per hour whether or not an app runs on it.

## Test Yourself

1. Which App Service tiers support deployment slots, and how many?
2. You delete a web app, but App Service charges continue. Why?
3. An app setting must stay with the staging slot when you swap. What do you do?
4. A scale set has a rule to add an instance at CPU > 70 %. Instances keep increasing at night when CPU is 5 %. What's missing?
5. Saving autoscale fails with *MissingSubscriptionRegistration – microsoft.insights*. Fix?
6. You need a containerised API that costs nothing when nobody uses it. Which service and setting?
7. You deploy a new Container App revision and all users immediately see it. Why, and how do you prevent it next time?
8. What's the difference between Single and Multiple revision mode?
9. Flexible or Uniform orchestration: which lets you mix VM sizes?
10. Creating an App Service plan fails with *Current Limit (S1 App Service instances): 0*. What are your options?

<details>
<summary>Answers</summary>

1. **Standard (5 slots), Premium (20), Isolated (20)**. Not Free, Shared or Basic.
2. The **App Service plan** is what's billed. Delete or scale down the plan.
3. Tick **Deployment slot setting** on it (a sticky setting).
4. A **scale-in rule** (e.g. CPU < 30 % → −1).
5. Register the **Microsoft.Insights** resource provider (Subscription → Resource providers, or `az provider register`).
6. **Azure Container Apps** with **min replicas 0** (scale to zero) on the Consumption plan.
7. Traffic was on **latest revision**, so the new revision got 100 %. Pin traffic to the named old revision first, then shift it gradually.
8. **Single:** the new revision replaces the old one. **Multiple:** several revisions are active and traffic can be split.
9. **Flexible.**
10. Request a **quota increase** (Quotas → App Service), use **another region**, or pick another SKU that has quota (Basic has no slots).
</details>

## Lessons Learned

- **No App Service quota.** Creating the plan failed with *Current Limit (P0v3 App Service instances): 0*, and the same for **S1**. With the deadline that day, I used **Container App revisions and traffic splitting** for the blue/green lesson instead of waiting for a quota request. The slot facts are in the exam notes.
- **The new revision took all the traffic.** Creating v2 sent **100 %** to it straight away, because ingress traffic was set to **latest revision** (screenshot 07). `deploy.sh` now pins traffic to `ca-az104-p10--v1` before v2 exists, so v2 starts at **0 %** and is tested on its own revision URL first.
- **The revision mode button wasn't in the portal.** I switched to Multiple with `az containerapp revision set-mode --mode multiple`.
- **The v2 page has two `<title>` tags** (the page and its logo image), so a simple `grep -o '<title>'` counted every v2 response twice. The test script now takes only the first title.
- **The scale set's NIC defaulted to a public IP** in the portal. The design has none, so **Public IP: Disabled** belongs in the NIC settings, and Test 11 checks there are 0 public IPs.
- **Autoscale wouldn't save** until the **Microsoft.Insights** provider was registered. The first retry also failed (*please register the subscription*) while the registration was still going through; a refresh and a short wait fixed it. `deploy.sh` now registers Microsoft.App and Microsoft.Insights first.
- **The *+ Add a rule* link only appears** with **Custom autoscale → Scale based on a metric** selected.
- **CPU load needs to outlive Run command.** `systemd-run` starts it as its own service, so it keeps running for 20 minutes after Run command returns.
- **The repo folder was named `… Container App`** (missing the "s"), so the zip extracted into a second folder inside it. I removed the duplicate and renamed the folder to match the root README link.
- **`test-results.txt` wasn't kept** from the CLI run. The summary is in screenshot `09 CLI Test Summary`.

### Next Project

**Project 11 – Storage Security** | Lifecycle management rules (Hot → Cool → Archive); user delegation SAS; Azure Files; private endpoint with private DNS | Data protection, encryption in transit, least-privilege access tokens, data lifecycle
