# Project 08 – Azure DNS (Private & Public Zones) (Security+ Aligned)

## Overview

This project gives the hub-spoke network **names instead of IP addresses** and hosts a public domain in Azure. It proves three things with real lookups:

1. **A public zone answers only from Azure's name servers until the domain is delegated.** `www`, `app` and the TXT record resolve when Azure's name server is asked directly, and the normal internet resolver returns **NXDOMAIN**.
2. **Peering is not name resolution.** vnet-spoke1 is peered with the hub and can **ping 10.0.1.4**, but `vm-hub.az104.internal` **doesn't resolve** until the VNet is **linked** to the private zone.
3. **Auto-registration keeps the zone up to date by itself.** Linking with auto-registration adds each VM's A record automatically, and deleting a VM removes it. Manual records (`web`, `db`) sit alongside and stay until you delete them.

```
Public zone haroldnduna-az104lab.com (global)         Private zone az104.internal (global)
  www A 203.0.113.10                                    vm-hub     A      10.0.1.4   auto
  app CNAME www.<zone>                                  vm-spoke1  A      10.10.1.4  auto (after link)
  @   TXT az104-project08-verification                  web        CNAME  vm-hub     manual
    answered by ns1-0X.azure-dns.com                    db         A      10.20.1.10 manual
    NXDOMAIN on the public internet (not delegated)          |
                                                 link-hub (auto-reg)
                                                             v
                                         vnet-hub 10.0.0.0/16 -- vm-hub 10.0.1.4
                                          peering /                 \ peering
                          vnet-spoke1 10.10.0.0/16          vnet-spoke2 10.20.0.0/16
                          vm-spoke1 10.10.1.4               (no VM)
                          link-spoke1 (auto-reg, added      link-spoke2 (resolution only)
                          during the test)
```

## Project Objectives

- Build a hub VNet and two spoke VNets with **non-overlapping** address spaces, peered hub ↔ spoke
- Create a **public DNS zone** with **A**, **CNAME** and **TXT** records and query it through **Azure's name servers**
- Show that an **undelegated** zone isn't visible on the internet, and explain **delegation**
- Create a **private DNS zone** and **virtual network links**, with and without **auto-registration**
- Prove **peering ≠ name resolution** with a before/after test
- Add **manual records** (CNAME and A) next to auto-registered ones
- Test from inside the VMs with **Run command**: no public IPs, no SSH exposure, no Bastion
- Prove that **deleting a VM removes its auto-registered record**
- Build it in the Azure Portal, then with Azure CLI, Bicep/ARM and PowerShell

## How It Works – The Office Building Analogy

| Azure | Office building |
|---|---|
| DNS | The **phone directory**: you call "vm-hub", not 10.0.1.4 |
| Private DNS zone | The company's **internal phone directory** |
| Virtual network link | A **copy of the directory delivered to a building**. A building without one can't look anyone up |
| Auto-registration | **HR adds every new employee's extension automatically** on their first day and removes it when they leave |
| Resolution-only link | The building **can read** the directory, but its staff **aren't listed automatically** |
| Manual record | An entry **typed in by hand**: "db" → the server room in Branch 2 |
| CNAME | "**Ask reception for vm-hub**": an alias that points to another name |
| Peering | The **covered walkway** between buildings. You can walk over, but you still need the directory to find people by name |
| Public DNS zone | The company's listing in the **public phone book** |
| Delegation | The **phone company** telling everyone *"for this company, ask Azure's switchboard"*. Without it, nobody outside finds the listing |
| Azure name servers | Azure's **switchboard operators** who answer for the zone |

## Architecture

![Architecture diagram](project%208%20-%20Azure%20DNS%20%28Private%20%26%20Public%20Zones%29.png)

| Component | Name | Details |
|---|---|---|
| Region | East US 2 | DNS zones are **global** resources |
| Resource group | `rg-az104-project08` | Tagged: Environment, CostCenter, Owner, Project |
| NSG | `nsg-p08` | Default rules only, on all three subnets. *AllowVnetInBound* includes peered VNets |
| Hub VNet | `vnet-hub` | 10.0.0.0/16 – `snet-shared` 10.0.1.0/24 |
| Spoke 1 | `vnet-spoke1` | 10.10.0.0/16 – `snet-workload` 10.10.1.0/24 |
| Spoke 2 | `vnet-spoke2` | 10.20.0.0/16 – `snet-workload` 10.20.1.0/24 |
| VMs | `vm-hub`, `vm-spoke1` | 10.0.1.4, 10.10.1.4 · Ubuntu 24.04 · Standard SSD · **no public IPs** · auto-shutdown 22:00 |
| Public zone | `haroldnduna-az104lab.com` | Made-up domain, **not delegated** |
| Private zone | `az104.internal` | 3 links, 2 auto-registered and 2 manual records |

### Peerings

| Peering | From → To | Allow access | Allow forwarded traffic | Gateway transit / remote gateway |
|---|---|---|---|---|
| `peer-hub-to-spoke1` | hub → spoke1 | ✅ | ❌ | ❌ / ❌ |
| `peer-spoke1-to-hub` | spoke1 → hub | ✅ | ❌ | ❌ / ❌ |
| `peer-hub-to-spoke2` | hub → spoke2 | ✅ | ❌ | ❌ / ❌ |
| `peer-spoke2-to-hub` | spoke2 → hub | ✅ | ❌ | ❌ / ❌ |

No forwarded traffic is needed: unlike Project 07, there's no router VM. Hub and spoke VMs talk directly.

### Public zone records

| Name | Type | TTL | Value |
|---|---|---|---|
| `@` | NS / SOA | 172800 / 3600 | Created by Azure: the 4 name servers |
| `www` | **A** | 3600 | 203.0.113.10 (a documentation-only address) |
| `app` | **CNAME** | 3600 | www.haroldnduna-az104lab.com |
| `@` | **TXT** | 3600 | az104-project08-verification (the kind of record used to prove domain ownership) |

### Private zone links

| Link | VNet | Auto-registration | Why |
|---|---|---|---|
| `link-hub` | vnet-hub | ✅ | Hub VMs register themselves |
| `link-spoke1` | vnet-spoke1 | ✅ – **added during the test** | Proves the before/after |
| `link-spoke2` | vnet-spoke2 | ❌ resolution only | Can look names up; its VMs aren't added |

### Private zone records

| Name | Type | Value | Created by |
|---|---|---|---|
| `vm-hub` | A | 10.0.1.4 | **Auto-registration** |
| `vm-spoke1` | A | 10.10.1.4 | **Auto-registration** (after link-spoke1) |
| `web` | CNAME | vm-hub.az104.internal | Manual |
| `db` | A | 10.20.1.10 | Manual |

## Security+ Alignment

| Security+ concept | How this project demonstrates it |
|---|---|
| **DNS as a security control** | Internal names resolve only inside **linked** VNets; nothing outside can query them |
| **Internal vs external zones (split DNS)** | A private zone for internal names and a public zone for internet-facing names. Internal 10.x addresses are never published |
| **Reconnaissance / information disclosure** | Attackers can't map the internal network from public DNS |
| **Name resolution integrity** | Auto-registered records are managed by Azure and can't be edited by hand |
| **Dangling DNS / subdomain takeover (concept)** | Auto records are removed with the VM; **manual** records like `db` stay and must be cleaned up so they don't point at reused addresses |
| **Domain ownership verification** | The TXT record pattern used by Microsoft 365, certificate authorities and SPF |
| **Network segmentation** | Spoke2 has a resolution-only link: it can find services but isn't advertised itself |
| **Attack surface reduction** | No public IPs and no open SSH/RDP; tests run through **Run command** |
| **Least privilege** | Default NSG rules only; no inbound internet |
| **Asset management** | Every resource tagged with Environment, CostCenter, Owner, Project |
| **Cost and risk management** | VMs exist only during the tests, then everything is deleted |

## Tools Used

| Tool | Purpose |
|---|---|
| Azure Portal | Manual build and tests |
| Azure CLI (Bash) | `deploy.sh`, `test-dns.sh`, `cleanup.sh` |
| Bicep / ARM | `main.bicep`, `azuredeploy.json` |
| Azure PowerShell | `deploy.ps1` (reference) |
| nslookup | Queries the public zone through Azure's name servers and the normal resolver |
| Run command | Runs `resolvectl` and `ping` inside the VMs without SSH or public IPs |
| resolvectl | Asks the VM's resolver (Azure DNS, 168.63.129.16) |
| Cloud Shell | Public-zone lookups in the portal build |
| draw.io | Architecture diagram |

## Repository Contents

| File | Description |
|---|---|
| `deploy.sh` | Azure CLI build of the **"before"** state (spoke1 not linked) with verification output |
| `test-dns.sh` | Tests 1–13: public lookups, auto-registration, before/after linking spoke1, manual records; saves `test-results.txt` with the subscription ID masked |
| `cleanup.sh` | Deletes the VMs first (shows their records disappear), then `rg-az104-project08` (leaves `NetworkWatcherRG` alone) |
| `main.bicep` / `azuredeploy.json` | Bicep and compiled ARM template (finished state; `deployVms` parameter) |
| `parameters.json` | Parameters (SSH public key passed at deploy time) |
| `deploy.ps1` | Azure PowerShell equivalent (finished state) |
| `notes-tips-tricks.md` | AZ-104 exam notes on Azure DNS |
| `architecture-diagram.drawio` / `.png` | Architecture diagram |
| `test-results.txt` | Output of `test-dns.sh` |
| `screenshots/00 gui/` | Portal build and test evidence |
| `screenshots/01 cli/` | CLI build and test evidence |

## Deployment Instructions

### Prerequisites

- Azure subscription, logged in: `az login --tenant <tenant-id>`
- Azure CLI, Git and nslookup (`sudo apt install -y dnsutils`) on Ubuntu
- Quota for 2 × 2-vCPU VMs (`az vm list-usage --location eastus2 -o table`)

### Cost

| Item | Approx. cost |
|---|---|
| VNets, subnets, NSG | **Free** |
| VNet peering | Per GB only – fractions of a cent for test pings |
| Public DNS zone | ~$0.50/zone/month, charged per day → **~$0.02/day** |
| Private DNS zone | ~$0.50/zone/month, charged per day → **~$0.02/day** |
| DNS queries | ~$0.40 per million – effectively $0 |
| 2 × Standard_D2s_v3 + Standard SSD | **~$0.10/hour each** |
| **Total** | **~$0.20/hour** while the VMs exist. The whole lab costs about **$0.35** if everything is deleted the same day |

The zones are created before the VMs, so most of the build costs only cents.

### Method 1: Azure Portal

1. **Free:** resource group, `nsg-p08`, three VNets (one subnet each), hub ↔ spoke peerings.
2. **Cents per day:** public zone with `www`, `app` and `@` TXT, tested from Cloud Shell; private zone `az104.internal` linked to the hub (auto-registration) and spoke2 (resolution only).
3. **Charged from here:** `vm-hub` (created first so it gets 10.0.1.4), then `vm-spoke1`. vm-hub registers itself.
4. **Before:** from vm-spoke1, `vm-hub.az104.internal` doesn't resolve, but ping to 10.0.1.4 works.
5. Link vnet-spoke1 with auto-registration. vm-spoke1 registers, names resolve both ways, and ping by name works.
6. Manual records `web` (CNAME) and `db` (A).
7. Delete the VMs (auto records disappear), then the resource group.

### Method 2: Azure CLI (Bash) – Primary

```bash
chmod +x *.sh
./deploy.sh      # ~10 minutes - the "before" state
./test-dns.sh    # ~10 minutes - Tests 1-13, saves test-results.txt
./cleanup.sh     # straight away
```

Key commands:

```bash
# Public zone and records
az network dns zone create -g rg-az104-project08 -n haroldnduna-az104lab.com
az network dns record-set a add-record -g rg-az104-project08 -z haroldnduna-az104lab.com -n www -a 203.0.113.10
az network dns record-set cname set-record -g rg-az104-project08 -z haroldnduna-az104lab.com \
  -n app -c www.haroldnduna-az104lab.com
az network dns record-set txt add-record -g rg-az104-project08 -z haroldnduna-az104lab.com \
  -n @ -v az104-project08-verification
az network dns zone show -g rg-az104-project08 -n haroldnduna-az104lab.com --query nameServers

# Ask Azure's name server directly, then the normal resolver
nslookup www.haroldnduna-az104lab.com ns1-01.azure-dns.com      # 203.0.113.10
nslookup www.haroldnduna-az104lab.com                           # NXDOMAIN - not delegated

# Private zone and links
az network private-dns zone create -g rg-az104-project08 -n az104.internal
az network private-dns link vnet create -g rg-az104-project08 -z az104.internal -n link-hub \
  --virtual-network vnet-hub --registration-enabled true
az network private-dns link vnet create -g rg-az104-project08 -z az104.internal -n link-spoke2 \
  --virtual-network vnet-spoke2 --registration-enabled false

# Manual records
az network private-dns record-set cname set-record -g rg-az104-project08 -z az104.internal \
  -n web -c vm-hub.az104.internal
az network private-dns record-set a add-record -g rg-az104-project08 -z az104.internal -n db -a 10.20.1.10

# Which records did Azure create by itself?
az network private-dns record-set list -g rg-az104-project08 -z az104.internal \
  --query "[].{Name:name, Type:type, Auto:isAutoRegistered}" -o table

# Test inside a VM without SSH
az vm run-command invoke -g rg-az104-project08 -n vm-spoke1 --command-id RunShellScript \
  --scripts "resolvectl query vm-hub.az104.internal; ping -c 3 vm-hub.az104.internal"
```

### Method 3: Bicep / ARM

```bash
az group create --name rg-az104-project08 --location eastus2
az deployment group create --resource-group rg-az104-project08 \
  --template-file main.bicep --parameters parameters.json \
  --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
# If D2s_v3 isn't available:  --parameters vmSize=Standard_D2als_v6 vmZone=1
# Zones and network only (no VM charges):  --parameters deployVms=false
```

The Bicep template deploys the **finished** state: all three links and both manual records.

### Method 4: Azure PowerShell

```powershell
./deploy.ps1
```

## Test Results

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | Public A `www` via Azure name server | **203.0.113.10** | ✅ |
| 2 | Public CNAME `app` via Azure name server | **www.haroldnduna-az104lab.com** | ✅ |
| 3 | Public TXT `@` via Azure name server | **az104-project08-verification** | ✅ |
| 4 | Public lookup via the normal resolver | **NXDOMAIN** – not delegated | ✅ |
| 5 | Auto-registration `vm-hub` | **10.0.1.4** | ✅ |
| 6 | **Before** link: spoke1 → `vm-hub.az104.internal` | **NOT RESOLVED** | ✅ |
| 7 | **Before** link: spoke1 ping 10.0.1.4 | **0% packet loss** – peering works | ✅ |
| 8 | Link spoke1 with auto-registration | `vm-spoke1` → **10.10.1.4** appears | ✅ |
| 9 | **After** link: spoke1 → `vm-hub.az104.internal` | **10.0.1.4** | ✅ |
| 10 | **After** link: ping vm-hub **by name** | **0% packet loss** | ✅ |
| 11 | hub → `vm-spoke1.az104.internal` | **10.10.1.4** | ✅ |
| 12 | Manual CNAME `web` → vm-hub | **10.0.1.4** | ✅ |
| 13 | Manual A `db` | **10.20.1.10** | ✅ |
| 14 | Delete the VMs (`cleanup.sh`) | Auto records **gone**, `web` and `db` stay | ✅ |

## Screenshots

```
screenshots/
├── 00 gui/   ← built and tested by hand in the Azure Portal
└── 01 cli/   ← the same build automated with the scripts in this folder
```

Each folder is numbered in the order the steps were done. Subscription IDs, tenant IDs and email addresses are blurred, including the subscription ID inside resource IDs (`/subscriptions/<id>/...`).

<!-- SCREENSHOTS:START -->

### Portal (GUI) – `screenshots/00 gui/`

Built and tested by hand in the Azure Portal.

| File | Shows |
|---|---|
| `00 Resource Group Creation.png` | Resource group rg-az104-project08 in East US 2 with tags |
| `01 NSG Created.png` | nsg-p08 with default rules |
| `02 VNet Hub.png` | vnet-hub 10.0.0.0/16 with snet-shared 10.0.1.0/24 |
| `03 VNet Spoke1.png` | vnet-spoke1 10.10.0.0/16 with snet-workload 10.10.1.0/24 |
| `04 VNet Spoke2.png` | vnet-spoke2 10.20.0.0/16 with snet-workload 10.20.1.0/24 |
| `05 Hub Peerings Connected.png` | vnet-hub peerings to both spokes – **Connected / Fully Synchronized** |
| `06 Public Zone Name Servers.png` | Public zone with its 4 Azure name servers, NS and SOA |
| `07 Public Zone Records.png` | www (A), app (CNAME), @ (TXT) |
| `08 Public Zone Lookups.png` | **Tests 1–4:** answers from Azure's name server; **NXDOMAIN** from the normal resolver |
| `09 Private Zone Created.png` | Private zone az104.internal |
| `10 Private Zone Links Hub Spoke2.png` | link-hub (auto-registration) and link-spoke2 (resolution only) |
| `11 VM Hub.png` | vm-hub at 10.0.1.4, no public IP |
| `12 VM Spoke1.png` | vm-spoke1 at 10.10.1.4, no public IP |
| `13 Auto Registered VM Hub.png` | **Test 5:** vm-hub A record created automatically |
| `14 Spoke1 Before Link Fails.png` | **Tests 6–7:** vm-spoke1 can't resolve vm-hub, but ping by IP works |
| `15 Private Zone Links All.png` | link-spoke1 added with auto-registration |
| `16 Auto Registered Both VMs.png` | **Test 8:** vm-spoke1 registered automatically |
| `17 Spoke1 Resolves And Pings Hub.png` | **Tests 9–10:** vm-spoke1 resolves and pings vm-hub **by name** |
| `18 Hub Resolves Spoke1.png` | **Test 11:** vm-hub resolves vm-spoke1 → 10.10.1.4 |
| `19 Private Zone Manual Records.png` | web (CNAME) and db (A) next to the auto-registered records |
| `20 Spoke1 Resolves CNAME And Manual A.png` | **Tests 12–13:** web → vm-hub → 10.0.1.4; db → 10.20.1.10 |
| `21 Records Removed With VMs.png` | **Test 14:** VMs deleted – auto-registered records gone, manual ones remain |
| `22 Clean Up.png` | Resource group deleted; NetworkWatcherRG untouched |

**00 Resource Group Creation** – Resource group rg-az104-project08 in East US 2 with tags

![00 Resource Group Creation](screenshots/00%20gui/00%20Resource%20Group%20Creation.png)

**01 NSG Created** – nsg-p08 with default rules

![01 NSG Created](screenshots/00%20gui/01%20NSG%20Created.png)

**02 VNet Hub** – vnet-hub 10.0.0.0/16 with snet-shared 10.0.1.0/24

![02 VNet Hub](screenshots/00%20gui/02%20VNet%20Hub.png)

**03 VNet Spoke1** – vnet-spoke1 10.10.0.0/16 with snet-workload 10.10.1.0/24

![03 VNet Spoke1](screenshots/00%20gui/03%20VNet%20Spoke1.png)

**04 VNet Spoke2** – vnet-spoke2 10.20.0.0/16 with snet-workload 10.20.1.0/24

![04 VNet Spoke2](screenshots/00%20gui/04%20VNet%20Spoke2.png)

**05 Hub Peerings Connected** – vnet-hub peerings to both spokes – **Connected / Fully Synchronized**

![05 Hub Peerings Connected](screenshots/00%20gui/05%20Hub%20Peerings%20Connected.png)

**06 Public Zone Name Servers** – Public zone with its 4 Azure name servers, NS and SOA

![06 Public Zone Name Servers](screenshots/00%20gui/06%20Public%20Zone%20Name%20Servers.png)

**07 Public Zone Records** – www (A), app (CNAME), @ (TXT)

![07 Public Zone Records](screenshots/00%20gui/07%20Public%20Zone%20Records.png)

**08 Public Zone Lookups** – **Tests 1–4:** answers from Azure's name server; **NXDOMAIN** from the normal resolver

![08 Public Zone Lookups](screenshots/00%20gui/08%20Public%20Zone%20Lookups.png)

**09 Private Zone Created** – Private zone az104.internal

![09 Private Zone Created](screenshots/00%20gui/09%20Private%20Zone%20Created.png)

**10 Private Zone Links Hub Spoke2** – link-hub (auto-registration) and link-spoke2 (resolution only)

![10 Private Zone Links Hub Spoke2](screenshots/00%20gui/10%20Private%20Zone%20Links%20Hub%20Spoke2.png)

**11 VM Hub** – vm-hub at 10.0.1.4, no public IP

![11 VM Hub](screenshots/00%20gui/11%20VM%20Hub.png)

**12 VM Spoke1** – vm-spoke1 at 10.10.1.4, no public IP

![12 VM Spoke1](screenshots/00%20gui/12%20VM%20Spoke1.png)

**13 Auto Registered VM Hub** – **Test 5:** vm-hub A record created automatically

![13 Auto Registered VM Hub](screenshots/00%20gui/13%20Auto%20Registered%20VM%20Hub.png)

**14 Spoke1 Before Link Fails** – **Tests 6–7:** vm-spoke1 can't resolve vm-hub, but ping by IP works

![14 Spoke1 Before Link Fails](screenshots/00%20gui/14%20Spoke1%20Before%20Link%20Fails.png)

**15 Private Zone Links All** – link-spoke1 added with auto-registration

![15 Private Zone Links All](screenshots/00%20gui/15%20Private%20Zone%20Links%20All.png)

**16 Auto Registered Both VMs** – **Test 8:** vm-spoke1 registered automatically

![16 Auto Registered Both VMs](screenshots/00%20gui/16%20Auto%20Registered%20Both%20VMs.png)

**17 Spoke1 Resolves And Pings Hub** – **Tests 9–10:** vm-spoke1 resolves and pings vm-hub **by name**

![17 Spoke1 Resolves And Pings Hub](screenshots/00%20gui/17%20Spoke1%20Resolves%20And%20Pings%20Hub.png)

**18 Hub Resolves Spoke1** – **Test 11:** vm-hub resolves vm-spoke1 → 10.10.1.4

![18 Hub Resolves Spoke1](screenshots/00%20gui/18%20Hub%20Resolves%20Spoke1.png)

**19 Private Zone Manual Records** – web (CNAME) and db (A) next to the auto-registered records

![19 Private Zone Manual Records](screenshots/00%20gui/19%20Private%20Zone%20Manual%20Records.png)

**20 Spoke1 Resolves CNAME And Manual A** – **Tests 12–13:** web → vm-hub → 10.0.1.4; db → 10.20.1.10

![20 Spoke1 Resolves CNAME And Manual A](screenshots/00%20gui/20%20Spoke1%20Resolves%20CNAME%20And%20Manual%20A.png)

**21 Records Removed With VMs** – **Test 14:** VMs deleted – auto-registered records gone, manual ones remain

![21 Records Removed With VMs](screenshots/00%20gui/21%20Records%20Removed%20With%20VMs.png)

**22 Clean Up** – Resource group deleted; NetworkWatcherRG untouched

![22 Clean Up](screenshots/00%20gui/22%20Clean%20Up.png)

### Azure CLI – `screenshots/01 cli/`

Rebuilt from scratch with `deploy.sh`, tested with `test-dns.sh`, removed with `cleanup.sh`. Full output is in [`test-results.txt`](test-results.txt).

| File | Shows |
|---|---|
| `00 CLI Deploy.png` | `deploy.sh` steps [1/8]–[8/8] |
| `01 CLI Verification Network.png` | VERIFICATION: VNets and subnets (NumSubnets 1 each), peerings on vnet-hub |
| `02 CLI Verification DNS.png` | VERIFICATION: public name servers and records, private links, A records (no vm-spoke1 yet), VMs with no public IPs |
| `03 CLI Tests Public Zone.png` | `test-dns.sh` PRE-CHECK and Tests 1–4 |
| `04 CLI Tests Before Link.png` | Tests 5–7: vm-hub auto-registered; spoke1 NOT RESOLVED; ping by IP 0% loss |
| `05 CLI Tests After Link.png` | Tests 8–11: link-spoke1, vm-spoke1 registers, names resolve both ways, ping by name |
| `06 CLI Tests Manual Records.png` | Tests 12–13 and the private zone records and links tables |
| `07 CLI Test Summary.png` | SUMMARY table – **Passed 13 of 13** |
| `08 CLI Clean up.png` | `cleanup.sh`: records before and after deleting the VMs (**Test 14** – auto records gone, web and db stay), deletion started, `az group exists` → false |

**00 CLI Deploy** – `deploy.sh` steps [1/8]–[8/8]

![00 CLI Deploy](screenshots/01%20cli/00%20CLI%20Deploy.png)

**01 CLI Verification Network** – VERIFICATION: VNets and subnets (NumSubnets 1 each), peerings on vnet-hub

![01 CLI Verification Network](screenshots/01%20cli/01%20CLI%20Verification%20Network.png)

**02 CLI Verification DNS** – VERIFICATION: public name servers and records, private links, A records (no vm-spoke1 yet), VMs with no public IPs

![02 CLI Verification DNS](screenshots/01%20cli/02%20CLI%20Verification%20DNS.png)

**03 CLI Tests Public Zone** – `test-dns.sh` PRE-CHECK and Tests 1–4

![03 CLI Tests Public Zone](screenshots/01%20cli/03%20CLI%20Tests%20Public%20Zone.png)

**04 CLI Tests Before Link** – Tests 5–7: vm-hub auto-registered; spoke1 NOT RESOLVED; ping by IP 0% loss

![04 CLI Tests Before Link](screenshots/01%20cli/04%20CLI%20Tests%20Before%20Link.png)

**05 CLI Tests After Link** – Tests 8–11: link-spoke1, vm-spoke1 registers, names resolve both ways, ping by name

![05 CLI Tests After Link](screenshots/01%20cli/05%20CLI%20Tests%20After%20Link.png)

**06 CLI Tests Manual Records** – Tests 12–13 and the private zone records and links tables

![06 CLI Tests Manual Records](screenshots/01%20cli/06%20CLI%20Tests%20Manual%20Records.png)

**07 CLI Test Summary** – SUMMARY table – **Passed 13 of 13**

![07 CLI Test Summary](screenshots/01%20cli/07%20CLI%20Test%20Summary.png)

**08 CLI Clean up** – `cleanup.sh`: records before and after deleting the VMs (**Test 14** – auto records gone, web and db stay), deletion started, `az group exists` → false

![08 CLI Clean up](screenshots/01%20cli/08%20CLI%20Clean%20up.png)
<!-- SCREENSHOTS:END -->

## Key Takeaways

1. **Peering moves packets; DNS finds addresses.** vnet-spoke1 could ping 10.0.1.4 but couldn't resolve `vm-hub.az104.internal` until it was **linked** to the zone.
2. **A VNet sees a private zone only through a virtual network link.** Peering doesn't share zones.
3. **Auto-registration needs a registration-enabled link**, and a VNet can have **only one** of those. It can be linked to many other zones for resolution only.
4. **Auto-registered records are managed by Azure.** They can't be edited, and they're **deleted with the VM**. Manual records stay until you remove them.
5. **Private zones are global** and are answered by Azure DNS at **168.63.129.16**.
6. **A public zone works on the internet only after delegation.** Azure's name servers answer straight away, but resolvers find them only when the registrar's NS records point there.
7. **CNAME isn't allowed at the zone apex.** Use an **alias record** to point `contoso.com` at an Azure resource.
8. **The zones are cheap; the VMs are the cost.** Build the zones first and the VMs last, and delete the VMs first.

## Test Yourself

1. Two VNets are peered. Can a VM in one resolve the other's VM by its private zone name without a link?
2. You link a VNet to a second private zone with auto-registration enabled. What happens?
3. You delete a VM. What happens to its auto-registered record? And to a manual A record pointing at its IP?
4. A public zone answers `nslookup www.contoso-lab.com ns1-01.azure-dns.com`, but not from home. What's missing?
5. `contoso.com` (the apex) must point to an Azure public IP. CNAME or alias record?
6. Which IP address do Azure VMs use for DNS by default?
7. Can a private DNS zone be linked to a VNet in another region?
8. You changed the VNet's custom DNS servers, but the VMs still use the old ones. Why?

<details>
<summary>Answers</summary>

1. **No.** The VNet needs its own **virtual network link** to the zone. Peering doesn't share DNS zones.
2. It **fails**. A VNet can have only **one** registration-enabled zone; link it for **resolution only** instead.
3. The **auto-registered** record is removed automatically. A **manual** record stays (a dangling record that you must clean up).
4. **Delegation.** The registrar's NS records must point to the zone's four Azure name servers.
5. **Alias record.** CNAME isn't allowed at the apex.
6. **168.63.129.16** (Azure-provided DNS).
7. **Yes.** Private DNS zones are global.
8. VMs pick up DNS server changes only after a **restart** (or DHCP renewal).
</details>

## Lessons Learned

- **vnet-hub was created with no subnet.** I deleted the portal's default subnet but never added `snet-shared`, so the **Subnet** list in the VM form was empty. `az network vnet list -o table` showed **NumSubnets 0**, and `az network vnet subnet create` fixed it. `deploy.sh` now prints NumSubnets in its verification.
- **The peering form lists the remote VNet first.** The first "Peering link name" box is the **spoke → hub** name, not hub → spoke.
- **Copy only the command into Run command.** Pasting `resolvectl query vm-spoke1.az104.internal → 10.10.1.4` made resolvectl also look up `→` and do a reverse lookup of `10.10.1.4`, which added errors to the output. The lookup itself worked.
- **Reverse lookups need PTR records.** `4.1.10.10.in-addr.arpa not found` appeared because this project has no reverse zone; forward lookups were unaffected.
- **Portal-created subnets store their range in `addressPrefixes`** (a list), so `--query addressPrefix` came back empty. `addressPrefix || addressPrefixes[0]` handles both.
- **Folder names are case-sensitive on GitHub.** `Screenshots/` vs `screenshots/` and `project 08` vs `project 8` break the README's image links, so I renamed them before committing.
- **Never paste CLI output that contains the subscription ID.** It appears inside every resource ID (`/subscriptions/<id>/...`). `test-dns.sh` masks it in `test-results.txt`, and the deploy verification avoids printing resource IDs.

### Next Project

**Project 09 – Identity & Governance** | Entra ID users and groups (assigned and dynamic), custom RBAC role, management groups, Azure Policy (deny and audit), resource locks, budget with alerts | Identity and access management, least privilege, governance, policy enforcement, cost control
