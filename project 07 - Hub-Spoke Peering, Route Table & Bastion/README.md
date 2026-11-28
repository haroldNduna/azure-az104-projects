# Project 07 – Hub-Spoke Peering, Route Table & Bastion (Security+ Aligned)

## Overview

This project connects three virtual networks in the most common enterprise design, **hub-and-spoke**, and proves three things with real traffic:

1. **VNet peering is not transitive** – two spokes peered with the same hub still can't reach each other.
2. **Route tables (UDRs) plus a router in the hub fix it** – spoke-to-spoke traffic is forced through a network virtual appliance (NVA), the same pattern used with Azure Firewall.
3. **Azure Bastion in the hub reaches VMs in peered spokes** – secure SSH through the Azure portal with **no public IPs and no open management ports**.

```
     vm-spoke1 (10.10.1.4)                          vm-spoke2 (10.20.1.4)
        vnet-spoke1  ──✖ no peering (not transitive) ✖──  vnet-spoke2
              \                                          /
        peering \        vnet-hub (10.0.0.0/16)         / peering
                 └──▶  vm-router 10.0.1.4 (NVA)  ◀────┘
                       Azure Bastion (Basic)
   rt-spoke1: 10.20.0.0/16 → 10.0.1.4        rt-spoke2: 10.10.0.0/16 → 10.0.1.4
```

## Project Objectives

- Build a hub VNet and two spoke VNets with **non-overlapping** address spaces
- Peer each spoke with the hub (**allow forwarded traffic**) – and deliberately **not** with each other
- Prove peering is **non-transitive** with ping and **Network Watcher Next hop**
- Create **route tables** with **Virtual appliance** next hops and attach them to the spoke subnets
- Turn a Linux VM into a router: **IP forwarding** on the Azure NIC **and** in the OS
- Verify the path with **effective routes**, **Next hop** and a first-hop trace
- Deploy **Azure Bastion (Basic)** briefly and connect to a VM in a **peered** spoke
- Build it in the Azure Portal, then with Azure CLI, Bicep/ARM and PowerShell

## How It Works – The Office Building Analogy

| Azure | Office building |
|---|---|
| Hub VNet | The **headquarters building** with central services |
| Spoke VNets | **Branch office buildings**, one per team |
| VNet peering | A **private covered walkway** between two buildings – traffic never goes outside |
| Peering is not transitive | Walkways Branch 1 → HQ and HQ → Branch 2 **don't join up** inside HQ |
| Route table (UDR) | **Signposts** in each branch: *"For Branch 2, go to the HQ switchboard"* |
| NVA (vm-router) | The **HQ switchboard operator** who passes messages between buildings |
| IP forwarding | **Permission** for the switchboard to pass on messages not addressed to it |
| Azure Bastion | A **staffed security desk** at HQ that escorts signed-in admins to any office in any building |
| Gateway transit (concept) | Branches sharing **HQ's external phone line** (VPN gateway) |

## Architecture

![Architecture diagram](project%207%20-%20Hub-Spoke%20Peering%2C%20Route%20Table%20%26%20Bastion.png)

| Component | Name | Details |
|---|---|---|
| Region | East US 2 | |
| Resource group | `rg-az104-project07` | Tagged: Environment, CostCenter, Owner, Project |
| Hub VNet | `vnet-hub` | 10.0.0.0/16 – `snet-shared` 10.0.1.0/24 (nsg-hub), `AzureBastionSubnet` 10.0.254.0/26 |
| Spoke 1 | `vnet-spoke1` | 10.10.0.0/16 – `snet-workload` 10.10.1.0/24 (nsg-spoke1, **rt-spoke1**) |
| Spoke 2 | `vnet-spoke2` | 10.20.0.0/16 – `snet-workload` 10.20.1.0/24 (nsg-spoke2, **rt-spoke2**) |
| Router (NVA) | `vm-router` | 10.0.1.4 · NIC **IP forwarding on** · `net.ipv4.ip_forward = 1` via cloud-init |
| Workload VMs | `vm-spoke1`, `vm-spoke2` | 10.10.1.4, 10.20.1.4 · Ubuntu 24.04 · no public IPs |
| Bastion | `bas-hub` + `pip-bastion` | **Basic**, zone 1, in the hub – deployed only for Test 8 |

### Peerings

| Peering | From → To | Allow access | Allow forwarded traffic | Gateway transit / remote gateway |
|---|---|---|---|---|
| `peer-hub-to-spoke1` | hub → spoke1 | ✅ | ✅ | ❌ / ❌ |
| `peer-spoke1-to-hub` | spoke1 → hub | ✅ | ✅ | ❌ / ❌ |
| `peer-hub-to-spoke2` | hub → spoke2 | ✅ | ✅ | ❌ / ❌ |
| `peer-spoke2-to-hub` | spoke2 → hub | ✅ | ✅ | ❌ / ❌ |
| *(none)* | spoke1 ↔ spoke2 | – | – | **Deliberately not peered** |

### Route tables

| Route table | Attached to | Route | Next hop |
|---|---|---|---|
| `rt-spoke1` | vnet-spoke1 / snet-workload | 10.20.0.0/16 | **Virtual appliance 10.0.1.4** |
| `rt-spoke2` | vnet-spoke2 / snet-workload | 10.10.0.0/16 | **Virtual appliance 10.0.1.4** |

### NSG rules (same on nsg-hub, nsg-spoke1, nsg-spoke2)

| Priority | Name | Source | Port | Action | Why |
|---|---|---|---|---|---|
| 100 | Allow-ICMP-Internal | 10.0.0.0/8 | ICMP | Allow | Ping between all three VNets – forwarded packets keep their **original** source IP |
| 110 | Allow-SSH-Bastion | 10.0.254.0/26 | TCP 22 | Allow | Admin access only from the Bastion subnet |
| 4000 | Deny-VNet-Inbound | VirtualNetwork | Any | **Deny** | Everything else internal is blocked |

## Security+ Alignment

| Security+ concept | How this project demonstrates it |
|---|---|
| **Network segmentation** | Each workload in its own spoke VNet; spokes don't trust each other by default |
| **Centralised inspection point** | All spoke-to-spoke traffic is forced through the hub (where a firewall would sit) |
| **Secure remote access / jump server** | Azure Bastion – TLS via the portal, Entra ID sign-in with MFA, no exposed RDP/SSH |
| **Attack surface reduction** | No public IPs on any VM; management only from the Bastion subnet |
| **Least privilege** | NSGs allow only ping and SSH-from-Bastion |
| **Routing security** | UDRs define exactly which path traffic takes; it can't bypass the hub |
| **Zero trust principles** | Connectivity is explicit (peering + routes + NSG) – nothing is implicit |
| **Cost and risk management** | Bastion deployed only while needed, then deleted |
| **Asset management** | Every resource tagged with Environment, CostCenter, Owner, Project |

## Tools Used

| Tool | Purpose |
|---|---|
| Azure Portal | Manual build and tests |
| Azure CLI (Bash) | `deploy.sh`, `test-hubspoke.sh`, `bastion.sh`, `cleanup.sh` |
| Bicep / ARM | `main.bicep`, `azuredeploy.json` (finished state; Bastion optional) |
| Azure PowerShell | `deploy.ps1` (reference) |
| cloud-init | Enables IP forwarding inside vm-router |
| Run command | Ping and trace tests without SSH |
| Network Watcher | **Next hop**, effective routes |
| Azure Bastion | Browser SSH into a VM in a peered spoke |
| draw.io | Architecture diagram |

## Repository Contents

| File | Description |
|---|---|
| `deploy.sh` | Azure CLI build of the **"before"** state (route tables not attached, NIC forwarding off) with verification output |
| `test-hubspoke.sh` | Tests 1–7: proves non-transitive peering, attaches the routing, proves it works; saves `test-results.txt` |
| `bastion.sh` | `create` / `delete` Azure Bastion Basic for Test 8 |
| `cleanup.sh` | Deletes `rg-az104-project07` (leaves `NetworkWatcherRG` alone) |
| `main.bicep` / `azuredeploy.json` | Bicep and compiled ARM template (finished state, `deployBastion` parameter) |
| `parameters.json` | Parameters (SSH public key passed at deploy time) |
| `deploy.ps1` | Azure PowerShell equivalent |
| `scripts/cloud-init-router.yaml` | Turns on IP forwarding inside Linux on vm-router |
| `notes-tips-tricks.md` | AZ-104 exam notes on peering, routing and Bastion |
| `project 7 - Hub-Spoke Peering, Route Table & Bastion.png` | Architecture diagram |
| `test-results.txt` | Output of `test-hubspoke.sh` |
| `screenshots/00 gui/` | Portal build and test evidence |
| `screenshots/01 cli/` | CLI build and test evidence |

## Deployment Instructions

### Prerequisites

- Azure subscription, logged in: `az login --tenant <tenant-id>`
- Azure CLI and Git (Ubuntu or Cloud Shell)
- An SSH key at `~/.ssh/id_rsa` – also used to sign in through Bastion
- Quota for 3 × 2-vCPU VMs in the chosen family (`az vm list-usage --location eastus2 -o table`)

### Cost

| Item | Approx. cost |
|---|---|
| 3 × Standard_D2s_v3 | ~$0.10/hour each |
| VNet peering | Per GB only (pennies in a lab) |
| NSGs, route tables, VNets | Free |
| **Azure Bastion Basic + public IP** | **~$0.20/hour** – created only for Test 8 |
| **Total** | **~$0.29/hour**, ~$0.50/hour while Bastion exists |

### Method 1: Azure Portal

The project was first built by hand in the portal:

1. **Free:** resource group, three NSGs, three VNets, four peerings, two route tables (created but **not attached**).
2. **Charged from here:** vm-router (first, to get 10.0.1.4, with the cloud-init file as custom data), vm-spoke1, vm-spoke2.
3. **Before tests:** ping hub ✔, ping spoke2 ✖, Next hop = None.
4. Attach the route tables, enable **IP forwarding** on vm-router's NIC.
5. **After tests:** ping spoke2 ✔, effective routes, Next hop = VirtualAppliance, forwarding off ✖ / on ✔.
6. Azure Bastion Basic → browser SSH to vm-spoke2 → delete Bastion.
7. Delete the resource group.

### Method 2: Azure CLI (Bash) – Primary

```bash
chmod +x *.sh
./deploy.sh              # ~15 minutes – the "before" state
./test-hubspoke.sh       # ~10 minutes – Tests 1-7, saves test-results.txt
./bastion.sh create      # ~5-10 minutes – then Test 8 in the portal
./bastion.sh delete
./cleanup.sh
```

Key commands:

```bash
# Peering - one per direction, allowing forwarded traffic
az network vnet peering create -g rg-az104-project07 -n peer-hub-to-spoke1 \
  --vnet-name vnet-hub --remote-vnet vnet-spoke1 \
  --allow-vnet-access true --allow-forwarded-traffic true

# Route table with a Virtual appliance next hop
az network route-table create -g rg-az104-project07 -n rt-spoke1 -l eastus2
az network route-table route create -g rg-az104-project07 --route-table-name rt-spoke1 \
  -n to-spoke2-via-hub --address-prefix 10.20.0.0/16 \
  --next-hop-type VirtualAppliance --next-hop-ip-address 10.0.1.4

# Attach it to the spoke subnet
az network vnet subnet update -g rg-az104-project07 --vnet-name vnet-spoke1 \
  -n snet-workload --route-table rt-spoke1

# The Azure half of making vm-router a router
az network nic update -g rg-az104-project07 -n <vm-router-nic> --ip-forwarding true

# Where will the packet go?
az network watcher show-next-hop -g rg-az104-project07 --vm vm-spoke1 \
  --source-ip 10.10.1.4 --dest-ip 10.20.1.4
az network nic show-effective-route-table -g rg-az104-project07 -n <vm-spoke1-nic> -o table

# Bastion Basic - public IP and Bastion in the SAME zone configuration
az network public-ip create -g rg-az104-project07 -n pip-bastion --sku Standard --zone 1
az network bastion create -g rg-az104-project07 -n bas-hub --sku Basic \
  --vnet-name vnet-hub --public-ip-address pip-bastion --zones 1
```

### Method 3: Bicep / ARM

```bash
az group create --name rg-az104-project07 --location eastus2
az deployment group create --resource-group rg-az104-project07 \
  --template-file main.bicep --parameters parameters.json \
  --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
# add  --parameters deployBastion=true  to include Bastion
```

### Method 4: Azure PowerShell

```powershell
./deploy.ps1
```

## Test Results

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | vm-spoke1 → vm-router (hub) | 0% loss – peering works | ✅ |
| 2 | vm-spoke1 → vm-spoke2, no routing | **100% loss – peering is not transitive** | ✅ |
| 3 | Next hop spoke1 → spoke2 | **None** (system route 10.0.0.0/8) | ✅ |
| 4 | Route tables attached + NIC forwarding on | 0% loss – via the hub | ✅ |
| 5 | First hop spoke1 → spoke2 | **10.0.1.4** (vm-router) | ✅ |
| 6 | Effective routes / Next hop | User route → **VirtualAppliance 10.0.1.4** | ✅ |
| 7 | NIC IP forwarding off → on | 100% loss → 0% loss | ✅ |
| 8 | Bastion (in hub) → SSH to vm-spoke2 (in spoke) | Browser SSH session, ping to spoke1 works | ✅ |

## Screenshots

```
screenshots/
├── 00 gui/   ← built and tested by hand in the Azure Portal
└── 01 cli/   ← the same build automated with the scripts in this folder
```

Each folder is numbered in the order the steps were done. Subscription IDs, tenant IDs, email addresses and public IPs are blurred.

### Portal (GUI) – `screenshots/00 gui/`

Built and tested by hand in the Azure Portal.

| File | Shows |
|---|---|
| `00 Resource Group Creation.png` | Resource group rg-az104-project07 in East US 2 with tags |
| `01 NSG Hub + Inbound Security Rules.png` | nsg-hub: ICMP from 10.0.0.0/8, SSH from the Bastion subnet, Deny-VNet-Inbound |
| `02 NSG Spoke 1 + Inbound Security Rules.png` | nsg-spoke1 with the same three rules |
| `03 NSG Spoke 2 + Inbound Security Rules.png` | nsg-spoke2 with the same three rules |
| `04 Vnet Hub + Subnets.png` | vnet-hub 10.0.0.0/16 with snet-shared and AzureBastionSubnet |
| `05 Vnet Spoke 1 + Subnet.png` | vnet-spoke1 10.10.0.0/16 with snet-workload |
| `06 Vnet Spoke 2 + Subnet.png` | vnet-spoke2 10.20.0.0/16 with snet-workload |
| `07 Peering Spoke 1 to Hub.png` | Peering spoke1 ↔ hub with *allow forwarded traffic* |
| `08 Peering Spoke 2 to Hub.png` | Peering spoke2 ↔ hub with *allow forwarded traffic* |
| `09 VNet Hub Connected Peerings.png` | vnet-hub: two peerings, **Connected / Fully Synchronized** |
| `10 VNet Spoke 1 Peerings.png` | vnet-spoke1: only one peering (to the hub) – **no peering to spoke2** |
| `11 Route Table Spoke 1.png` | Route table rt-spoke1 created |
| `12 Route Table Spoke 1 Route.png` | rt-spoke1 route: 10.20.0.0/16 → **Virtual appliance 10.0.1.4** |
| `13 Route Table Spoke 2.png` | Route table rt-spoke2 created |
| `14 Route Table Spoke 2 Route.png` | rt-spoke2 route: 10.10.0.0/16 → **Virtual appliance 10.0.1.4** |
| `15 VM Router.png` | vm-router in the hub at 10.0.1.4, no public IP |
| `16 VM Spoke1.png` | vm-spoke1 at 10.10.1.4, no public IP |
| `17 VM Spoke2.png` | vm-spoke2 at 10.20.1.4, no public IP |
| `18 VM Router Test.png` | **Test 1:** vm-spoke1 → vm-router – works over peering |
| `19 VM Spoke1 Test With Peering Not Transitive.png` | **Test 2:** vm-spoke1 → vm-spoke2 – **100% packet loss: peering is not transitive** |
| `20 VM Spoke 1 Next Hop.png` | **Test 3:** Next hop spoke1 → spoke2 = **None** (system route drops it) |
| `21 RT Spoke 1 Associated Subnet.png` | rt-spoke1 attached to vnet-spoke1 / snet-workload |
| `22 RT Spoke 2 Associated Subnet.png` | rt-spoke2 attached to vnet-spoke2 / snet-workload |
| `23 VM Router IP Forwarding Enabled.png` | vm-router NIC: **Enable IP forwarding** ticked |
| `24 Testing With Forwarding Enabled on VM Router.png` | Ping with IP forwarding enabled on vm-router |
| `25 VM Spoke1 Test With Peering Transitive.png` | **Test 4:** vm-spoke1 → vm-spoke2 now works – routed **through the hub** |
| `26 VM Spoke1 Effective Routes.png` | **Test 6:** effective routes – User route 10.20.0.0/16 → Virtual appliance 10.0.1.4 |
| `27 VM Spoke 1 Next Hop Added.png` | **Test 6:** Next hop = **VirtualAppliance 10.0.1.4** via rt-spoke1 |
| `28 VM Router IP Forwarding Disabled.png` | **Test 7:** IP forwarding switched off on vm-router's NIC |
| `28 Testing With Forwarding Disabled on VM Router.png` | **Test 7:** spoke-to-spoke ping fails again with forwarding off |
| `29 Bastion Ping To VM.png` | **Test 8:** browser SSH through Bastion in the hub to a spoke VM – ping across the hub works |
| `30 Clean Up.png` | Clean-up – resources deleted |

**00 Resource Group Creation** – Resource group rg-az104-project07 in East US 2 with tags

![00 Resource Group Creation](screenshots/00%20gui/00%20Resource%20Group%20Creation.png)

**01 NSG Hub + Inbound Security Rules** – nsg-hub: ICMP from 10.0.0.0/8, SSH from the Bastion subnet, Deny-VNet-Inbound

![01 NSG Hub + Inbound Security Rules](screenshots/00%20gui/01%20NSG%20Hub%20%2B%20Inbound%20Security%20Rules.png)

**02 NSG Spoke 1 + Inbound Security Rules** – nsg-spoke1 with the same three rules

![02 NSG Spoke 1 + Inbound Security Rules](screenshots/00%20gui/02%20NSG%20Spoke%201%20%2B%20Inbound%20Security%20Rules.png)

**03 NSG Spoke 2 + Inbound Security Rules** – nsg-spoke2 with the same three rules

![03 NSG Spoke 2 + Inbound Security Rules](screenshots/00%20gui/03%20NSG%20Spoke%202%20%2B%20Inbound%20Security%20Rules.png)

**04 Vnet Hub + Subnets** – vnet-hub 10.0.0.0/16 with snet-shared and AzureBastionSubnet

![04 Vnet Hub + Subnets](screenshots/00%20gui/04%20Vnet%20Hub%20%2B%20Subnets.png)

**05 Vnet Spoke 1 + Subnet** – vnet-spoke1 10.10.0.0/16 with snet-workload

![05 Vnet Spoke 1 + Subnet](screenshots/00%20gui/05%20Vnet%20Spoke%201%20%2B%20Subnet.png)

**06 Vnet Spoke 2 + Subnet** – vnet-spoke2 10.20.0.0/16 with snet-workload

![06 Vnet Spoke 2 + Subnet](screenshots/00%20gui/06%20Vnet%20Spoke%202%20%2B%20Subnet.png)

**07 Peering Spoke 1 to Hub** – Peering spoke1 ↔ hub with *allow forwarded traffic*

![07 Peering Spoke 1 to Hub](screenshots/00%20gui/07%20Peering%20Spoke%201%20to%20Hub.png)

**08 Peering Spoke 2 to Hub** – Peering spoke2 ↔ hub with *allow forwarded traffic*

![08 Peering Spoke 2 to Hub](screenshots/00%20gui/08%20Peering%20Spoke%202%20to%20Hub.png)

**09 VNet Hub Connected Peerings** – vnet-hub: two peerings, **Connected / Fully Synchronized**

![09 VNet Hub Connected Peerings](screenshots/00%20gui/09%20VNet%20Hub%20Connected%20Peerings.png)

**10 VNet Spoke 1 Peerings** – vnet-spoke1: only one peering (to the hub) – **no peering to spoke2**

![10 VNet Spoke 1 Peerings](screenshots/00%20gui/10%20VNet%20Spoke%201%20Peerings.png)

**11 Route Table Spoke 1** – Route table rt-spoke1 created

![11 Route Table Spoke 1](screenshots/00%20gui/11%20Route%20Table%20Spoke%201.png)

**12 Route Table Spoke 1 Route** – rt-spoke1 route: 10.20.0.0/16 → **Virtual appliance 10.0.1.4**

![12 Route Table Spoke 1 Route](screenshots/00%20gui/12%20Route%20Table%20Spoke%201%20Route.png)

**13 Route Table Spoke 2** – Route table rt-spoke2 created

![13 Route Table Spoke 2](screenshots/00%20gui/13%20Route%20Table%20Spoke%202.png)

**14 Route Table Spoke 2 Route** – rt-spoke2 route: 10.10.0.0/16 → **Virtual appliance 10.0.1.4**

![14 Route Table Spoke 2 Route](screenshots/00%20gui/14%20Route%20Table%20Spoke%202%20Route.png)

**15 VM Router** – vm-router in the hub at 10.0.1.4, no public IP

![15 VM Router](screenshots/00%20gui/15%20VM%20Router.png)

**16 VM Spoke1** – vm-spoke1 at 10.10.1.4, no public IP

![16 VM Spoke1](screenshots/00%20gui/16%20VM%20Spoke1.png)

**17 VM Spoke2** – vm-spoke2 at 10.20.1.4, no public IP

![17 VM Spoke2](screenshots/00%20gui/17%20VM%20Spoke2.png)

**18 VM Router Test** – **Test 1:** vm-spoke1 → vm-router – works over peering

![18 VM Router Test](screenshots/00%20gui/18%20VM%20Router%20Test.png)

**19 VM Spoke1 Test With Peering Not Transitive** – **Test 2:** vm-spoke1 → vm-spoke2 – **100% packet loss: peering is not transitive**

![19 VM Spoke1 Test With Peering Not Transitive](screenshots/00%20gui/19%20VM%20Spoke1%20Test%20With%20Peering%20Not%20Transitive.png)

**20 VM Spoke 1 Next Hop** – **Test 3:** Next hop spoke1 → spoke2 = **None** (system route drops it)

![20 VM Spoke 1 Next Hop](screenshots/00%20gui/20%20VM%20Spoke%201%20Next%20Hop.png)

**21 RT Spoke 1 Associated Subnet** – rt-spoke1 attached to vnet-spoke1 / snet-workload

![21 RT Spoke 1 Associated Subnet](screenshots/00%20gui/21%20RT%20Spoke%201%20Associated%20Subnet.png)

**22 RT Spoke 2 Associated Subnet** – rt-spoke2 attached to vnet-spoke2 / snet-workload

![22 RT Spoke 2 Associated Subnet](screenshots/00%20gui/22%20RT%20Spoke%202%20Associated%20Subnet.png)

**23 VM Router IP Forwarding Enabled** – vm-router NIC: **Enable IP forwarding** ticked

![23 VM Router IP Forwarding Enabled](screenshots/00%20gui/23%20VM%20Router%20IP%20Forwarding%20Enabled.png)

**24 Testing With Forwarding Enabled on VM Router** – Ping with IP forwarding enabled on vm-router

![24 Testing With Forwarding Enabled on VM Router](screenshots/00%20gui/24%20Testing%20With%20Forwarding%20Enabled%20on%20VM%20Router.png)

**25 VM Spoke1 Test With Peering Transitive** – **Test 4:** vm-spoke1 → vm-spoke2 now works – routed **through the hub**

![25 VM Spoke1 Test With Peering Transitive](screenshots/00%20gui/25%20VM%20Spoke1%20Test%20With%20Peering%20Transitive.png)

**26 VM Spoke1 Effective Routes** – **Test 6:** effective routes – User route 10.20.0.0/16 → Virtual appliance 10.0.1.4

![26 VM Spoke1 Effective Routes](screenshots/00%20gui/26%20VM%20Spoke1%20Effective%20Routes.png)

**27 VM Spoke 1 Next Hop Added** – **Test 6:** Next hop = **VirtualAppliance 10.0.1.4** via rt-spoke1

![27 VM Spoke 1 Next Hop Added](screenshots/00%20gui/27%20VM%20Spoke%201%20Next%20Hop%20Added.png)

**28 VM Router IP Forwarding Disabled** – **Test 7:** IP forwarding switched off on vm-router's NIC

![28 VM Router IP Forwarding Disabled](screenshots/00%20gui/28%20VM%20Router%20IP%20Forwarding%20Disabled.png)

**28 Testing With Forwarding Disabled on VM Router** – **Test 7:** spoke-to-spoke ping fails again with forwarding off

![28 Testing With Forwarding Disabled on VM Router](screenshots/00%20gui/28%20Testing%20With%20Forwarding%20Disabled%20on%20VM%20Router.png)

**29 Bastion Ping To VM** – **Test 8:** browser SSH through Bastion in the hub to a spoke VM – ping across the hub works

![29 Bastion Ping To VM](screenshots/00%20gui/29%20Bastion%20Ping%20To%20VM.png)

**30 Clean Up** – Clean-up – resources deleted

![30 Clean Up](screenshots/00%20gui/30%20Clean%20Up.png)

### Azure CLI – `screenshots/01 cli/`

Rebuilt from scratch with `deploy.sh`, tested with `test-hubspoke.sh` and `bastion.sh`, removed with `cleanup.sh`. Full output is in [`test-results.txt`](test-results.txt).

| File | Shows |
|---|---|
| `00 CLI VNets and Peerings.png` | `deploy.sh`: three VNets and four peerings – Connected, in sync, forwarded traffic allowed, no spoke-to-spoke peering |
| `01 CLI Route Tables and VMs.png` | `deploy.sh`: route tables (attached to 0 subnets yet), VMs with no public IPs, NIC IP forwarding false |
| `02 CLI Before Routing.png` | `test-hubspoke.sh` Tests 1–3: hub reachable, spoke2 100% loss, Next hop None |
| `03 CLI Routing Through Hub.png` | Route tables attached, IP forwarding on; Test 4 0% loss, Test 5 first hop |
| `04 CLI Effective Routes and Forwarding pt1.png` | Test 6: effective routes on vm-spoke1 – User route → VirtualAppliance 10.0.1.4 |
| `04 CLI Effective Routes and Forwarding pt2.png` | Test 6 Next hop VirtualAppliance; Test 7 forwarding off (100%) and on (0%) |
| `05 CLI Test Summary.png` | `test-hubspoke.sh` SUMMARY table |
| `06 Bastion Created.png` | `bastion.sh create`: bas-hub, Basic, Succeeded, zone 1 |
| `07 CLI Bastion SSH To Spoke2.png` | Browser SSH through Bastion to vm-spoke2 – hostname, IP, ping to spoke1 |
| `08 Clean up.png` | `cleanup.sh`, `az group exists` → false, Network Watcher still present |

**00 CLI VNets and Peerings** – `deploy.sh`: three VNets and four peerings – Connected, in sync, forwarded traffic allowed, no spoke-to-spoke peering

![00 CLI VNets and Peerings](screenshots/01%20cli/00%20CLI%20VNets%20and%20Peerings.png)

**01 CLI Route Tables and VMs** – `deploy.sh`: route tables (attached to 0 subnets yet), VMs with no public IPs, NIC IP forwarding false

![01 CLI Route Tables and VMs](screenshots/01%20cli/01%20CLI%20Route%20Tables%20and%20VMs.png)

**02 CLI Before Routing** – `test-hubspoke.sh` Tests 1–3: hub reachable, spoke2 100% loss, Next hop None

![02 CLI Before Routing](screenshots/01%20cli/02%20CLI%20Before%20Routing.png)

**03 CLI Routing Through Hub** – Route tables attached, IP forwarding on; Test 4 0% loss, Test 5 first hop

![03 CLI Routing Through Hub](screenshots/01%20cli/03%20CLI%20Routing%20Through%20Hub.png)

**04 CLI Effective Routes and Forwarding pt1** – Test 6: effective routes on vm-spoke1 – User route → VirtualAppliance 10.0.1.4

![04 CLI Effective Routes and Forwarding pt1](screenshots/01%20cli/04%20CLI%20Effective%20Routes%20and%20Forwarding%20pt1.png)

**04 CLI Effective Routes and Forwarding pt2** – Test 6 Next hop VirtualAppliance; Test 7 forwarding off (100%) and on (0%)

![04 CLI Effective Routes and Forwarding pt2](screenshots/01%20cli/04%20CLI%20Effective%20Routes%20and%20Forwarding%20pt2.png)

**05 CLI Test Summary** – `test-hubspoke.sh` SUMMARY table

![05 CLI Test Summary](screenshots/01%20cli/05%20CLI%20Test%20Summary.png)

**06 Bastion Created** – `bastion.sh create`: bas-hub, Basic, Succeeded, zone 1

![06 Bastion Created](screenshots/01%20cli/06%20Bastion%20Created.png)

**07 CLI Bastion SSH To Spoke2** – Browser SSH through Bastion to vm-spoke2 – hostname, IP, ping to spoke1

![07 CLI Bastion SSH To Spoke2](screenshots/01%20cli/07%20CLI%20Bastion%20SSH%20To%20Spoke2.png)

**08 Clean up** – `cleanup.sh`, `az group exists` → false, Network Watcher still present

![08 Clean up](screenshots/01%20cli/08%20Clean%20up.png)


## Key Takeaways

1. **Peering is not transitive.** Hub↔spoke1 and hub↔spoke2 do not connect spoke1 and spoke2.
2. **Azure drops private traffic it has no route for.** System routes send 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16 to next hop **None** – that's why Next hop showed *None*, not *Internet*.
3. **A route table does nothing until it's attached to a subnet**, and must be in the same region as that subnet.
4. **Longest prefix match wins:** the /16 user route beats the /8 system route.
5. **A VM is only a router when both Azure and the OS allow it** – NIC *IP forwarding* plus `net.ipv4.ip_forward = 1`. Switching off the Azure setting broke the path immediately.
6. **"Allow forwarded traffic"** on the peering is needed for traffic relayed through the hub.
7. **Bastion Basic in the hub reaches VMs in peered spokes**; the free Developer tier can't.
8. **Bastion and its public IP must share the same zone configuration** (both zone 1, or both zone-redundant).

## Test Yourself

1. Spoke1 and spoke2 are both peered with the hub. Can vm-spoke1 ping vm-spoke2? Why?
2. Next hop for spoke1 → spoke2 shows *None*. What does that mean?
3. You created rt-spoke1 with the right route, but traffic hasn't changed. What's the most likely cause?
4. The route table is attached, but packets to spoke2 are still dropped at vm-router. Name two settings to check.
5. Spokes need to use a VPN gateway in the hub. Which peering settings go where?
6. Can Bastion Developer connect to a VM in a peered spoke?
7. Two VNets both use 10.0.0.0/16. Can you peer them?

<details>
<summary>Answers</summary>

1. **No** – peering isn't transitive. It needs a direct peering, or routing through an NVA/firewall in the hub (what this project built).
2. A **system route** matched (10.0.0.0/8 → None) and Azure **drops** the packet – there's no peering or UDR for that destination.
3. The route table isn't **associated with the subnet** (or it's in a different region).
4. **IP forwarding on vm-router's NIC** and **IP forwarding in the OS**; also check **allow forwarded traffic** on the peerings and the NSGs.
5. Hub peering: **Allow gateway transit**. Spoke peerings: **Use remote gateways**.
6. **No** – Developer doesn't support peered VNets. Use **Basic** or higher.
7. **No** – address spaces must not overlap.
</details>

## Lessons Learned

- **Check the Resource group on every create form.** Two VNets were accidentally created in `NetworkWatcherRG` – the portal's default – instead of `rg-az104-project07`. Everything still worked (peering, NSGs and routing don't depend on resource groups), but clean-up had to cover both groups.
- **Don't delete Azure-managed resource groups.** While removing those VNets I deleted the whole `NetworkWatcherRG`, which also held the Network Watcher instances. They're free and Azure recreates them, and `deploy.sh` now restores them with `az network watcher configure`. Lesson: delete individual resources from shared groups; delete whole groups only if you created them for the project.
- **NSGs and route tables must be in the same region as their subnets.** Empty dropdowns in the portal ("no NSG / no virtual network to select") were region mismatches.
- **The portal no longer asks for a "deployment model"** when peering – classic VNets are retired.
- **Next hop showed *None*, not *Internet*.** I expected the 0.0.0.0/0 route, but Azure's system route for 10.0.0.0/8 (next hop None) is more specific and deliberately drops private traffic with nowhere to go.
- **Bastion and its public IP must match zones.** The portal created the IP in zone 1 but Bastion without zones, giving `ResourceUsesPublicIPAddressesFromDifferentZones`. Creating Bastion from the CLI with `--zones 1` fixed it. Standard public IPs in East US 2 also no longer accept "no zone".
- **Deleting Bastion took over 30 minutes.** It bills while it exists, so it should be created only for the test – and the VMs can be deleted in parallel rather than waiting.
- **tracepath didn't show the hub hop in the CLI run.** Test 4 already proved the path (no other route exists), and a TTL=1 ping (`ping -t 1`) returning *Time to live exceeded from 10.0.1.4* is a simpler first-hop proof – `test-hubspoke.sh` now uses it.

## Next Project

**Project 08 – Azure DNS (Private & Public Zones):** link a private DNS zone to the hub and spokes with auto-registration so VMs resolve each other by name, and create public zone records.
