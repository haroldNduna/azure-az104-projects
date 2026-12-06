# Project 11 – Storage Security (Security+ Aligned)

## Overview

This project locks down an Azure Storage account and proves every control with a real test:

1. **Secure account settings:** HTTPS only, TLS 1.2, no anonymous access, no cross-tenant replication, Entra ID authorization by default, and 7-day soft delete for blobs, containers and file shares.
2. **Data lifecycle:** a lifecycle rule moves blobs **Hot → Cool (30 days) → Archive (90 days) → delete (365 days)**, and manual tier changes show that **Archive is offline** until it's rehydrated.
3. **User delegation SAS:** a short-lived, read-only token signed with **my Entra ID** instead of the account key. It works, a tampered signature fails, a write fails, and **revoking the delegation keys** kills it.
4. **Private access to Azure Files:** a **private endpoint** for the file service with a **private DNS zone**, **public network access disabled**, and a VM inside the VNet that resolves the account to **10.40.1.4** and reaches SMB port **445**.

```
You (internet) ──HTTPS + user delegation SAS──▶ documents/report.txt     200 · tampered 403 · revoked 403
                                                 invoice-2023.txt  Cool
                                                 contract-2020.txt Archive (offline)
Storage account stp11hnNNNN  (StorageV2 · LRS · HTTPS only · TLS 1.2 · no anonymous access)
  lifecycle hot-cool-archive: Cool 30 d → Archive 90 d → delete 365 d
  share-p11 (5 GiB) ◀── Private Link ── pe-stp11-file 10.40.1.4 (snet-pe)
  public network access: Disabled ──▶ internet data access blocked

vnet-p11 10.40.0.0/16
  snet-pe 10.40.1.0/24   pe-stp11-file (file)
  snet-vm 10.40.2.0/24   vm-p11 10.40.2.4 (no public IP) ── SMB 445 ──▶ 10.40.1.4
  privatelink.file.core.windows.net (linked) : stp11hnNNNN → 10.40.1.4
```

## Project Objectives

- Create a **StorageV2** account with secure settings (secure transfer, TLS 1.2, anonymous access off, cross-tenant replication off, Entra authorization by default)
- Enable **soft delete** for blobs, containers and file shares
- Create a **private container** and upload test files with **Entra ID** (`--auth-mode login`), not account keys
- Write a **lifecycle management** rule and read it in **Code View** (JSON)
- Move blobs between **Hot, Cool and Archive**, and show that Archive is **offline** (rehydration options)
- Assign **data-plane roles** (Storage Blob Data Contributor, Storage File Data Privileged Contributor)
- Generate a **user delegation SAS**, test it, break it, and **revoke** it
- Create an **Azure file share** and upload with Entra ID
- Create a **private endpoint** (sub-resource *file*) with a **private DNS zone group**
- **Disable public network access** and prove the data is reachable only from inside the VNet
- Build it in the Azure Portal, then with Azure CLI, **Bicep**/ARM and PowerShell

## How It Works – The Office Building Analogy

| Azure | Office building |
|---|---|
| Storage account | The building's **records room** |
| Secure transfer / TLS 1.2 | Documents only travel in **locked, modern briefcases** |
| Anonymous access disabled | **No walk-ins** – nobody gets in without a badge |
| Container (private) | A **locked filing cabinet** in the records room |
| Hot / Cool / Archive tiers | Files on the **desk**, in the **cabinet**, and in the **off-site archive warehouse** |
| Lifecycle rule | The **records policy**: after 30 days move it to the cabinet, after 90 to the warehouse, shred it after a year |
| Rehydration | **Ordering a box back** from the warehouse – standard delivery takes hours, express under an hour |
| Account key | The **master key** to the whole room – whoever has it can do anything |
| Data-plane role | Your **badge permission** to open the cabinets (being building Owner doesn't open them) |
| User delegation SAS | A **visitor pass you sign yourself**: one file, read only, expires soon |
| Revoke delegation keys | **Cancelling every visitor pass** you've signed, in one go |
| Private endpoint | A **private internal door** from your office corridor straight into the records room |
| Private DNS zone | The **internal phone directory** that gives staff the internal extension, not the public number |
| Public network access disabled | **Bricking up the street entrance** – only the internal door works |
| Soft delete | The **shred bin isn't emptied for 7 days** |

## Architecture

![Architecture diagram](architecture-diagram.png)

| Component | Name | Details |
|---|---|---|
| Region | East US 2 | |
| Resource group | `rg-az104-project11` | Tagged: Environment, CostCenter, Owner, Project |
| VNet | `vnet-p11` | 10.40.0.0/16 – `snet-pe` 10.40.1.0/24, `snet-vm` 10.40.2.0/24 with `nsg-p11` |
| Storage account | `stp11hnNNNN` | StorageV2, Standard **LRS**, Hot, HTTPS only, **TLS 1.2**, anonymous access **off**, cross-tenant replication **off**, Entra authorization by default, Microsoft-managed keys |
| Soft delete | Blobs, containers, file shares | **7 days** |
| Container | `documents` | **Private**; report.txt, invoice-2023.txt, contract-2020.txt (from `text files/`) |
| Lifecycle rule | `hot-cool-archive` | Prefix `documents/`, block blobs: Cool **30 d**, Archive **90 d**, delete **365 d** |
| File share | `share-p11` | 5 GiB, Transaction optimized, report.txt |
| Data roles (my user) | Storage account scope | **Storage Blob Data Contributor**, **Storage File Data Privileged Contributor** |
| Private endpoint | `pe-stp11-file` | Sub-resource **file**, NIC **10.40.1.4**, connection Approved |
| Private DNS zone | `privatelink.file.core.windows.net` | Linked to vnet-p11 (no auto-registration); A record via **zone group** |
| Test VM | `vm-p11` | Ubuntu 24.04, Standard_D2s_v3, Trusted Launch, **10.40.2.4**, **no public IP** |

### Access tests

| Request | From | Result |
|---|---|---|
| GET report.txt with user delegation SAS (read) | Internet | **200** |
| Same SAS, one character of `sig` changed | Internet | **403** |
| PUT with the read-only SAS | Internet | **403** |
| GET after **revoke user delegation keys** | Internet | **403** |
| Download the Archive blob | Internet | **BlobArchived** (offline) |
| Blob list after **public access Disabled** | Internet | **Blocked** |
| Resolve `stp11hnNNNN.file.core.windows.net` | vm-p11 | **10.40.1.4** |
| TCP 445 to the file endpoint | vm-p11 | **Open** |

## Security+ Alignment

| Security+ concept | How this project demonstrates it |
|---|---|
| **Encryption in transit** | HTTPS only, minimum TLS 1.2, SMB 3 encryption required |
| **Encryption at rest** | AES-256 with Microsoft-managed keys (CMK and infrastructure encryption in the notes) |
| **Least privilege** | Read-only SAS for one blob with a short expiry; data roles at the storage account scope only |
| **Authentication / authorization** | Entra ID instead of shared keys; Owner (management plane) ≠ data access |
| **Token revocation** | Revoking user delegation keys invalidates every user delegation SAS at once |
| **Integrity** | A tampered SAS signature is rejected (**403**) |
| **Data lifecycle / retention** | Automatic tiering and deletion after 365 days; soft delete for recovery |
| **Attack surface reduction** | Anonymous access off, public network access off, VM without a public IP |
| **Network segmentation** | Private endpoint in its own subnet; data reachable only from vnet-p11 |
| **Secure DNS (split-horizon)** | Private zone answers 10.40.1.4 inside the VNet, the public name outside |
| **Availability / recovery** | Soft delete for blobs, containers and shares |
| **Asset management** | Every resource tagged with Environment, CostCenter, Owner, Project |

## Tools Used

| Tool | Purpose |
|---|---|
| Azure Portal | Manual build and tests |
| Azure CLI (Bash) | `deploy.sh`, `test-storage.sh`, `cleanup.sh` (all data access with `--auth-mode login`) |
| Bicep / ARM | `main.bicep`, `azuredeploy.json` |
| Azure PowerShell | `deploy.ps1` (reference) |
| curl | SAS tests (200 / 403) |
| Run command | DNS and port 445 tests on the VM – no SSH, no public IP |
| resolvectl | Shows the private DNS answer inside the VNet |

## Repository Contents

| File | Description |
|---|---|
| `deploy.sh` | Azure CLI build: network, secure storage account, data roles, container + blobs, lifecycle rule, file share, private endpoint + DNS, test VM – with verification output |
| `test-storage.sh` | Tests 1–19: account settings, container, lifecycle, tiers, Archive offline, user delegation SAS (works / tampered / write / revoked), Azure Files, private endpoint, DNS, public access off, VM DNS and port 445. Masks the subscription ID and SAS signatures |
| `cleanup.sh` | Removes my role assignments, then deletes `rg-az104-project11` (leaves `NetworkWatcherRG` alone) |
| `lifecycle-policy.json` | The lifecycle management policy (same JSON as the portal's Code View) |
| `text files/` | The three test files: `report.txt`, `invoice-2023.txt`, `contract-2020.txt` |
| `main.bicep` / `azuredeploy.json` | Bicep and compiled ARM template (finished state; `deployVm`, `publicNetworkAccess`, `principalId` parameters) |
| `parameters.json` | Parameters (object ID and SSH public key passed at deploy time) |
| `deploy.ps1` | Azure PowerShell: storage account with Az cmdlets, ARM template, upload with Entra ID, then public access disabled |
| `notes-tips-tricks.md` | AZ-104 exam notes on storage security, tiers, SAS, data roles, Azure Files and private endpoints |
| `architecture-diagram.png` | Architecture diagram |
| `screenshots/00 gui/` | Portal build and test evidence |
| `screenshots/01 cli/` | CLI build and test evidence |

## Deployment Instructions

### Prerequisites

- Azure subscription, logged in: `az login --tenant <tenant-id>`
- Azure CLI, Git and curl (Ubuntu or Cloud Shell)
- Quota for one 2-vCPU VM (`az vm list-usage --location eastus2 -o table`)
- Permission to create role assignments (Owner or User Access Administrator)

### Cost

| Item | Approx. cost |
|---|---|
| VNet, NSG, role assignments, lifecycle rule, SAS | **Free** |
| Storage (a few KB of blobs and files, LRS) | **~$0** |
| Private endpoint | **~$0.01/hour** + data processed |
| Private DNS zone | **~$0.50/month** (≈ $0.02/day) |
| Test VM (Standard_D2s_v3 + Standard SSD) | **~$0.10/hour** |
| Archive early deletion (180 days) | Fractions of a cent for a few KB |
| **Total** | **≈ $0.10–0.20** for a same-day build |

### Method 1: Azure Portal

1. **Free:** resource group, `nsg-p11`, `vnet-p11` with `snet-pe` and `snet-vm`.
2. **~$0:** storage account (Basics → Advanced → Networking → Data protection → **Security** → Encryption → Tags), private container `documents`, three files uploaded.
3. **Free:** lifecycle rule `hot-cool-archive` (List View and Code View); tiers changed to Cool and Archive; Archive blob download refused; rehydrate options.
4. **Free:** Storage Blob Data Contributor for my user; user delegation SAS (User-bound SAS **Disabled**); tested 200 / tampered 403; **revoked** user delegation keys → 403.
5. **Charged from here (cents):** file share `share-p11` (with Storage File Data Privileged Contributor), private endpoint `pe-stp11-file` + private DNS zone, **public network access Disabled**.
6. **~$0.10/hour:** `vm-p11` (no public IP); Run command → `resolvectl` → 10.40.1.4, port 445 open. VM deleted.
7. Role assignments removed, resource group deleted.

### Method 2: Azure CLI (Bash) – Primary

```bash
chmod +x *.sh
./deploy.sh          # ~10 minutes - VM charges start at step [9/9]
./test-storage.sh    # ~10 minutes - Tests 1-19
./cleanup.sh         # straight away
```

Key commands:

```bash
# Secure storage account
az storage account create -g rg-az104-project11 -n stp11hnNNNN -l eastus2 \
  --kind StorageV2 --sku Standard_LRS --access-tier Hot --https-only true --min-tls-version TLS1_2 \
  --allow-blob-public-access false --allow-cross-tenant-replication false
az resource update --ids <storage-account-id> --set properties.defaultToOAuthAuthentication=true

# Data role for me, then upload with Entra ID (no keys)
az role assignment create --assignee-object-id "$(az ad signed-in-user show --query id -o tsv)" \
  --assignee-principal-type User --role "Storage Blob Data Contributor" --scope <storage-account-id>
az storage blob upload --account-name stp11hnNNNN -c documents -n report.txt \
  -f "text files/report.txt" --auth-mode login

# Lifecycle rule and manual tiering
az storage account management-policy create -g rg-az104-project11 --account-name stp11hnNNNN \
  --policy @lifecycle-policy.json
az storage blob set-tier --account-name stp11hnNNNN -c documents -n contract-2020.txt \
  --tier Archive --auth-mode login

# User delegation SAS (read only, HTTPS, short expiry) and revocation
az storage blob generate-sas --account-name stp11hnNNNN -c documents -n report.txt \
  --permissions r --expiry <UTC time> --https-only --as-user --auth-mode login -o tsv
az storage account revoke-delegation-keys -g rg-az104-project11 -n stp11hnNNNN

# Private endpoint for Files + private DNS
az network private-dns zone create -g rg-az104-project11 -n privatelink.file.core.windows.net
az network private-dns link vnet create -g rg-az104-project11 -z privatelink.file.core.windows.net \
  -n link-vnet-p11 --virtual-network vnet-p11 --registration-enabled false
az network private-endpoint create -g rg-az104-project11 -n pe-stp11-file --vnet-name vnet-p11 \
  --subnet snet-pe --private-connection-resource-id <storage-account-id> --group-id file \
  --connection-name pec-stp11-file
az network private-endpoint dns-zone-group create -g rg-az104-project11 --endpoint-name pe-stp11-file \
  -n default --private-dns-zone privatelink.file.core.windows.net --zone-name file

# Close the public endpoint
az storage account update -g rg-az104-project11 -n stp11hnNNNN --public-network-access Disabled
```

### Method 3: Bicep / ARM

```bash
az group create --name rg-az104-project11 --location eastus2
az deployment group create --resource-group rg-az104-project11 \
  --template-file main.bicep --parameters parameters.json \
  --parameters principalId="$(az ad signed-in-user show --query id -o tsv)" \
               adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
# Upload files first:          --parameters publicNetworkAccess=Enabled
# No VM (cents only):          --parameters deployVm=false
# If D2s_v3 isn't available:   --parameters vmSize=Standard_D2als_v6 vmZone=1
```

The template deploys the **finished** design. It doesn't upload files (that's data, not configuration) and it never creates a SAS – SAS tokens are generated on demand and aren't stored in Azure.

### Method 4: Azure PowerShell

```powershell
./deploy.ps1
```

## Test Results

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | HTTPS only | **true** | ✅ |
| 2 | Minimum TLS | **TLS1_2** | ✅ |
| 3 | Anonymous blob access | **false** | ✅ |
| 4 | Entra authorization by default | **true** | ✅ |
| 5 | Container public access | **private** | ✅ |
| 6 | Blobs in `documents` | **3** | ✅ |
| 7 | Lifecycle rule | **30/90/365** days | ✅ |
| 8 | Tiers report / invoice / contract | **Hot / Cool / Archive** | ✅ |
| 9 | Download an Archive blob | **BlobArchived** | ✅ |
| 10 | User delegation SAS (read) | **200** | ✅ |
| 11 | Tampered SAS signature | **403** | ✅ |
| 12 | Write with read-only SAS | **403** | ✅ |
| 13 | Revoke delegation keys, reuse SAS | **403** | ✅ |
| 14 | Files in `share-p11` | **1** | ✅ |
| 15 | Private endpoint connection | **Approved** | ✅ |
| 16 | Private DNS A record | **10.40.1.x** (10.40.1.4) | ✅ |
| 17 | Public access Disabled – data access from the internet | **blocked** | ✅ |
| 18 | VM resolves the file endpoint | **10.40.1.x** (10.40.1.4) | ✅ |
| 19 | VM reaches SMB port 445 | **open** | ✅ |

## Screenshots

```
screenshots/
├── 00 gui/   ← built and tested by hand in the Azure Portal
└── 01 cli/   ← the same build automated with the scripts in this folder
```

Each folder is numbered in the order the steps were done. Subscription IDs, tenant IDs, email addresses, public IPs and SAS signatures (`sig=`) are blurred or masked.

<!-- SCREENSHOTS:START -->

### Portal (GUI) – `screenshots/00 gui/`

Built and tested by hand in the Azure Portal.

| File | Shows |
|---|---|
| `00 Resource Group Creation.png` | Resource group rg-az104-project11 in East US 2 with tags |
| `01 VNet And Subnets.png` | vnet-p11 10.40.0.0/16 with snet-pe 10.40.1.0/24 and snet-vm 10.40.2.0/24 (nsg-p11) |
| `02 Storage Account Security Settings.png` | Configuration: secure transfer **Enabled**, anonymous access **Disabled**, minimum TLS **1.2** |
| `03 Container Private.png` | Container `documents` – access level **Private (no anonymous access)** |
| `04 Blobs Uploaded.png` | The three test files uploaded in the **Hot** tier |
| `05 Lifecycle Rule.png` | Lifecycle management rule **hot-cool-archive** |
| `06 Lifecycle Rule Code View.png` | Code View – the JSON policy: Cool 30 d, Archive 90 d, delete 365 d, prefix `documents/` |
| `07 Access Tiers Hot Cool Archive.png` | report.txt **Hot**, invoice-2023.txt **Cool**, contract-2020.txt **Archive** |
| `08 Archive Blob Offline.png` | The Archive blob can't be downloaded – it's **offline** |
| `09 Rehydrate Options.png` | Change tier → rehydrate priority **Standard** (up to 15 h) or **High** (under 1 h) |
| `10 Storage Blob Data Role.png` | **Storage Blob Data Contributor** assigned to my user on the storage account |
| `11 User Delegation SAS.png` | User delegation SAS generated – `skoid`/`sktid` fields visible, signature blurred |
| `12 SAS Works In Browser.png` | The SAS URL opens report.txt in the browser (**200**) |
| `13 SAS Tampered.png` | One character of `sig` changed → **403** *AuthenticationFailed* |
| `14 SAS Revoked.png` | After **Revoke user delegation keys** the same SAS → **403** |
| `15 File Share.png` | File share **share-p11** (5 GiB, Transaction optimized) with report.txt |
| `16 Private Endpoint.png` | Private endpoint **pe-stp11-file** (sub-resource *file*) – **Approved**, private IP 10.40.1.4 |
| `17 Private DNS Zone Record.png` | Zone **privatelink.file.core.windows.net** – A record → 10.40.1.4, linked to vnet-p11 |
| `18 Public Access Disabled.png` | Networking – **Public network access: Disabled** |
| `19 Portal Data Access Blocked.png` | The portal itself can no longer open the data (it comes from the internet) |
| `20 Test VM.png` | **vm-p11** – private IP 10.40.2.4, **no public IP** |
| `21 VM Resolves Private IP.png` | Run command: the file endpoint resolves to **10.40.1.4** inside the VNet |
| `22 Clean Up.png` | Resource group deleted; role assignments removed; NetworkWatcherRG untouched |

**00 Resource Group Creation** – Resource group rg-az104-project11 in East US 2 with tags

![00 Resource Group Creation](screenshots/00%20gui/00%20Resource%20Group%20Creation.png)

**01 VNet And Subnets** – vnet-p11 10.40.0.0/16 with snet-pe 10.40.1.0/24 and snet-vm 10.40.2.0/24 (nsg-p11)

![01 VNet And Subnets](screenshots/00%20gui/01%20VNet%20And%20Subnets.png)

**02 Storage Account Security Settings** – Configuration: secure transfer **Enabled**, anonymous access **Disabled**, minimum TLS **1.2**

![02 Storage Account Security Settings](screenshots/00%20gui/02%20Storage%20Account%20Security%20Settings.png)

**03 Container Private** – Container `documents` – access level **Private (no anonymous access)**

![03 Container Private](screenshots/00%20gui/03%20Container%20Private.png)

**04 Blobs Uploaded** – The three test files uploaded in the **Hot** tier

![04 Blobs Uploaded](screenshots/00%20gui/04%20Blobs%20Uploaded.png)

**05 Lifecycle Rule** – Lifecycle management rule **hot-cool-archive**

![05 Lifecycle Rule](screenshots/00%20gui/05%20Lifecycle%20Rule.png)

**06 Lifecycle Rule Code View** – Code View – the JSON policy: Cool 30 d, Archive 90 d, delete 365 d, prefix `documents/`

![06 Lifecycle Rule Code View](screenshots/00%20gui/06%20Lifecycle%20Rule%20Code%20View.png)

**07 Access Tiers Hot Cool Archive** – report.txt **Hot**, invoice-2023.txt **Cool**, contract-2020.txt **Archive**

![07 Access Tiers Hot Cool Archive](screenshots/00%20gui/07%20Access%20Tiers%20Hot%20Cool%20Archive.png)

**08 Archive Blob Offline** – The Archive blob can't be downloaded – it's **offline**

![08 Archive Blob Offline](screenshots/00%20gui/08%20Archive%20Blob%20Offline.png)

**09 Rehydrate Options** – Change tier → rehydrate priority **Standard** (up to 15 h) or **High** (under 1 h)

![09 Rehydrate Options](screenshots/00%20gui/09%20Rehydrate%20Options.png)

**10 Storage Blob Data Role** – **Storage Blob Data Contributor** assigned to my user on the storage account

![10 Storage Blob Data Role](screenshots/00%20gui/10%20Storage%20Blob%20Data%20Role.png)

**11 User Delegation SAS** – User delegation SAS generated – `skoid`/`sktid` fields visible, signature blurred

![11 User Delegation SAS](screenshots/00%20gui/11%20User%20Delegation%20SAS.png)

**12 SAS Works In Browser** – The SAS URL opens report.txt in the browser (**200**)

![12 SAS Works In Browser](screenshots/00%20gui/12%20SAS%20Works%20In%20Browser.png)

**13 SAS Tampered** – One character of `sig` changed → **403** *AuthenticationFailed*

![13 SAS Tampered](screenshots/00%20gui/13%20SAS%20Tampered.png)

**14 SAS Revoked** – After **Revoke user delegation keys** the same SAS → **403**

![14 SAS Revoked](screenshots/00%20gui/14%20SAS%20Revoked.png)

**15 File Share** – File share **share-p11** (5 GiB, Transaction optimized) with report.txt

![15 File Share](screenshots/00%20gui/15%20File%20Share.png)

**16 Private Endpoint** – Private endpoint **pe-stp11-file** (sub-resource *file*) – **Approved**, private IP 10.40.1.4

![16 Private Endpoint](screenshots/00%20gui/16%20Private%20Endpoint.png)

**17 Private DNS Zone Record** – Zone **privatelink.file.core.windows.net** – A record → 10.40.1.4, linked to vnet-p11

![17 Private DNS Zone Record](screenshots/00%20gui/17%20Private%20DNS%20Zone%20Record.png)

**18 Public Access Disabled** – Networking – **Public network access: Disabled**

![18 Public Access Disabled](screenshots/00%20gui/18%20Public%20Access%20Disabled.png)

**19 Portal Data Access Blocked** – The portal itself can no longer open the data (it comes from the internet)

![19 Portal Data Access Blocked](screenshots/00%20gui/19%20Portal%20Data%20Access%20Blocked.png)

**20 Test VM** – **vm-p11** – private IP 10.40.2.4, **no public IP**

![20 Test VM](screenshots/00%20gui/20%20Test%20VM.png)

**21 VM Resolves Private IP** – Run command: the file endpoint resolves to **10.40.1.4** inside the VNet

![21 VM Resolves Private IP](screenshots/00%20gui/21%20VM%20Resolves%20Private%20IP.png)

**22 Clean Up** – Resource group deleted; role assignments removed; NetworkWatcherRG untouched

![22 Clean Up](screenshots/00%20gui/22%20Clean%20Up.png)

### Azure CLI – `screenshots/01 cli/`

Rebuilt from scratch with `deploy.sh`, tested with `test-storage.sh`, removed with `cleanup.sh`.

| File | Shows |
|---|---|
| `00 CLI Deploy Storage.png` | `deploy.sh` – login check to step [6/9] (network, secure account, roles, blobs, lifecycle rule) |
| `01 CLI Deploy Network.png` | `deploy.sh` steps [7/9]–[9/9] – file share, private endpoint + DNS, test VM |
| `02 CLI Verification.png` | VERIFICATION – security settings, blobs, lifecycle rule, my roles, private endpoint + A record, VM |
| `03 CLI Pre-check and Tests 1-4.png` | `test-storage.sh` PRE-CHECK and Tests 1–4 – HTTPS only, TLS 1.2, no anonymous access, Entra by default |
| `04 CLI Tests 5-9 Tiers.png` | Tests 5–9 – private container, 3 blobs, lifecycle 30/90/365, Hot/Cool/Archive, `BlobArchived` |
| `05 CLI Tests 10-13 SAS.png` | Tests 10–13 – user delegation SAS **200**, tampered **403**, write **403**, revoked **403** |
| `06 CLI Test 14 Files.png` | Test 14 – report.txt in share-p11 (listed with Entra ID) |
| `07 CLI Tests 15-17 Private Endpoint.png` | Tests 15–17 – endpoint Approved, A record 10.40.1.4, public access Disabled → blocked |
| `08 CLI Tests 18-19 VM.png` | Tests 18–19 – from vm-p11: resolves to 10.40.1.4, port 445 open |
| `09 CLI Test Summary.png` | SUMMARY table |
| `10 CLI Clean up.png` | `cleanup.sh` – resources listed, roles removed, deletion started, `az group exists` → false |

**00 CLI Deploy Storage** – `deploy.sh` – login check to step [6/9] (network, secure account, roles, blobs, lifecycle rule)

![00 CLI Deploy Storage](screenshots/01%20cli/00%20CLI%20Deploy%20Storage.png)

**01 CLI Deploy Network** – `deploy.sh` steps [7/9]–[9/9] – file share, private endpoint + DNS, test VM

![01 CLI Deploy Network](screenshots/01%20cli/01%20CLI%20Deploy%20Network.png)

**02 CLI Verification** – VERIFICATION – security settings, blobs, lifecycle rule, my roles, private endpoint + A record, VM

![02 CLI Verification](screenshots/01%20cli/02%20CLI%20Verification.png)

**03 CLI Pre-check and Tests 1-4** – `test-storage.sh` PRE-CHECK and Tests 1–4 – HTTPS only, TLS 1.2, no anonymous access, Entra by default

![03 CLI Pre-check and Tests 1-4](screenshots/01%20cli/03%20CLI%20Pre-check%20and%20Tests%201-4.png)

**04 CLI Tests 5-9 Tiers** – Tests 5–9 – private container, 3 blobs, lifecycle 30/90/365, Hot/Cool/Archive, `BlobArchived`

![04 CLI Tests 5-9 Tiers](screenshots/01%20cli/04%20CLI%20Tests%205-9%20Tiers.png)

**05 CLI Tests 10-13 SAS** – Tests 10–13 – user delegation SAS **200**, tampered **403**, write **403**, revoked **403**

![05 CLI Tests 10-13 SAS](screenshots/01%20cli/05%20CLI%20Tests%2010-13%20SAS.png)

**06 CLI Test 14 Files** – Test 14 – report.txt in share-p11 (listed with Entra ID)

![06 CLI Test 14 Files](screenshots/01%20cli/06%20CLI%20Test%2014%20Files.png)

**07 CLI Tests 15-17 Private Endpoint** – Tests 15–17 – endpoint Approved, A record 10.40.1.4, public access Disabled → blocked

![07 CLI Tests 15-17 Private Endpoint](screenshots/01%20cli/07%20CLI%20Tests%2015-17%20Private%20Endpoint.png)

**08 CLI Tests 18-19 VM** – Tests 18–19 – from vm-p11: resolves to 10.40.1.4, port 445 open

![08 CLI Tests 18-19 VM](screenshots/01%20cli/08%20CLI%20Tests%2018-19%20VM.png)

**09 CLI Test Summary** – SUMMARY table

![09 CLI Test Summary](screenshots/01%20cli/09%20CLI%20Test%20Summary.png)

**10 CLI Clean up** – `cleanup.sh` – resources listed, roles removed, deletion started, `az group exists` → false

![10 CLI Clean up](screenshots/01%20cli/10%20CLI%20Clean%20up.png)
<!-- SCREENSHOTS:END -->

## Key Takeaways

1. **Owner isn't a data role.** Management-plane roles manage the account; reading blobs or files with Entra ID needs a **Storage … Data** role.
2. **A user delegation SAS is the safest SAS.** It's signed with a key from Entra ID, lasts at most 7 days, and **revoking the delegation keys** kills every one of them without touching the account keys.
3. **The signature protects the whole token.** Change one character, or ask for more than its permissions allow, and Azure answers **403**.
4. **Archive is offline.** Reading needs **rehydration** (Standard up to 15 hours, High under 1 hour), and Archive isn't available on ZRS/GZRS accounts.
5. **Lifecycle rules are JSON.** The portal's Code View, the CLI's `--policy` file and the Bicep `managementPolicies` resource all use the same structure.
6. **A private endpoint needs private DNS.** Without the linked `privatelink` zone the VM would still resolve the public address.
7. **Disabling public access closes the portal too.** The portal reaches data over the public endpoint, so after the switch only clients inside the VNet can read it.
8. **Some settings are create-time only:** performance tier, hierarchical namespace and infrastructure encryption.

## Test Yourself

1. A user is **Owner** of a storage account but gets *You do not have permissions to list the data* in the portal. Fix?
2. A SAS signed with the account key has leaked. How do you invalidate it? And a user delegation SAS?
3. You need an archived blob within an hour. What do you do?
4. Which redundancy options don't support the Archive tier?
5. A lifecycle rule was saved this morning but nothing has moved. Why?
6. A VM in a peered VNet resolves the storage account to its public IP even though a private endpoint exists. What's missing?
7. What's the difference between a **service endpoint** and a **private endpoint**?
8. You disable **storage account key access**. Which SAS types stop working?
9. You need two layers of encryption at rest. When must you decide?
10. Mapping an Azure file share from a home PC fails, but it works from an Azure VM. Likely cause?

<details>
<summary>Answers</summary>

1. Assign a data role such as **Storage Blob Data Reader/Contributor** (or switch the portal to *Access key*). Owner is management plane only.
2. Account-key SAS: **rotate (regenerate) the key** that signed it, or remove the **stored access policy** if it used one. User delegation SAS: **revoke user delegation keys** (or remove the user's role).
3. **Rehydrate with High priority** (change tier, or copy to an online tier) – under 1 hour for blobs under 10 GB.
4. **ZRS, GZRS and RA-GZRS.**
5. Lifecycle rules run **once a day** – changes can take **up to 24 hours**.
6. The **private DNS zone isn't linked** to that VNet (link it, or use a DNS resolver/forwarder).
7. **Service endpoint:** the subnet reaches the account's **public** endpoint over the Azure backbone (free). **Private endpoint:** a **private IP** in your subnet for one sub-resource (billed), reachable from peered and on-premises networks.
8. **Account SAS and service SAS** (both signed with the key). **User delegation SAS** still works.
9. At **creation** – **infrastructure encryption** can't be enabled later.
10. **Port 445** is blocked by the ISP. Use a VPN / ExpressRoute or Azure File Sync.
</details>

## Lessons Learned

- **The storage account tabs aren't where I expected.** In the current portal **Security** is its own tab: Basics → Advanced → Networking → Data protection → Security → Encryption → Tags → Review + create.
- **Owner couldn't upload to the file share.** The portal said *not authorized* until I assigned **Storage File Data Privileged Contributor** – Blob Data Contributor doesn't cover Azure Files. `deploy.sh` now assigns both roles and retries while they take effect.
- **The *Generate SAS* button stayed grey** until the dates, permissions and my data role were all valid. **User-bound SAS** had to be **Disabled** to test the URL in a browser. The greyed-out *Save* button doesn't matter: a SAS isn't stored in Azure.
- **Revoking user delegation keys can take a moment to apply**, so the test script retries the old SAS for up to 3 minutes before deciding.
- **I pasted Microsoft's sample SSH key** (`username@domainname`) into the VM form and creation failed. The fix was to paste my own `~/.ssh/id_rsa.pub`, or let Azure generate a key pair (the `.pem` stays out of the repo).
- **My Azure CLI didn't recognise `--default-to-oauth-authentication`.** `deploy.sh` sets the same property with `az resource update --set properties.defaultToOAuthAuthentication=true`, which works on any CLI version.
- **Two tests showed CHECK although the controls worked.** Azure returned the lifecycle days as `30.0/90.0/365.0`, and the CLI worded the "public access disabled" refusal differently from what the script expected. The script now normalises the days and recognises every wording of the 403.
- **The shell prompt appeared in the middle of the summary table**, because the script exited while the masking pipe (which hides the subscription ID and SAS signatures) was still printing. The script now waits for it to finish.
- **Disabling public access also blocked the portal** from opening containers and file shares – expected, and captured in screenshot 19. The SAS tests have to run **before** the switch.
- **The test files live in `text files/`** in the repo, and `deploy.sh` stops before creating anything if one is missing.

### Next Project

**Project 12 – VM Backup & Restore** | Recovery Services vault; backup policy; on-demand backup; **file-level and full VM restore**; soft delete; Site Recovery concepts | Availability, RPO/RTO, business continuity, ransomware resilience
