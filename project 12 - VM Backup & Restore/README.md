# Project 12 – VM Backup & Restore (Security+ Aligned)

## Overview

This project protects a Linux VM with **Azure Backup** and proves every way of getting data back:

1. **Recovery Services vault** with **LRS** storage (set before anything is protected) and **soft delete**.
2. **Enhanced backup policy** – required for **Trusted Launch** VMs – with instant restore snapshots and daily retention.
3. **Backup now**, then a simulated **data loss** (`rm -rf ~/data`).
4. **File-level restore** – the recovery script mounts the restore point on the VM over **iSCSI**; the files are copied back and **SHA-256 hashes** prove they're identical.
5. **Full VM restore** – a new VM, **vm-p12-restored**, is built from the restore point in the same VNet and checked the same way.
6. **Soft delete** – backup data deleted, recovered with **Undelete**, deleted again – and an **Always-on** vault that even the owner can't purge early.
7. **Azure Site Recovery** concepts – how it differs from backup (RPO/RTO).

```
You (laptop, IPv4) ──SSH 22──▶ vm-p12 10.50.1.4 (Ubuntu 22.04, Trusted Launch)   vnet-p12 / snet-vm, nsg-p12
                                 ~/data + ~/data-hashes.txt (SHA-256)
                                   │ Backup now (Enhanced policy)
                                   ▼
Recovery Services vault ── restore point: Snapshot tier (minutes) → Vault-Standard (hours)
   LRS · soft delete         │                                  │
                             │ File recovery (iSCSI 3260)        │ Restore VM → Create new (staging stp12stgNNNN)
                             ▼                                  ▼
                 vm-p12: /dev/sdc mounted → cp → sha256sum OK    vm-p12-restored 10.50.1.5 → sha256sum OK
```

## Project Objectives

- Create a **Recovery Services vault** and set **storage redundancy** before protecting anything
- Review **soft delete**, **Always-on**, immutability and multi-user authorization settings
- Create an **Enhanced** backup policy (daily, instant restore 2 days, retention 7 days)
- Enable backup for a **Trusted Launch** VM and run **Backup now**
- Follow a backup job through **Take Snapshot → Transfer data to vault**
- Recover **individual files** with the **file recovery script**, and prove integrity with **SHA-256**
- **Restore a VM** to a new VM with a staging storage account
- Test **soft delete**: delete backup data, **undelete**, delete again
- Compare **Azure Backup** with **Azure Site Recovery**
- Build it in the Azure Portal, then with Azure CLI, **Bicep**/ARM and PowerShell

## How It Works – The Office Building Analogy

| Azure | Office building |
|---|---|
| VM | An **office** full of filing cabinets |
| Recovery Services vault | The company's **off-site secure storage unit** |
| Backup policy | The **cleaning contract**: photograph every cabinet each night, keep the photos 7 days |
| Instant restore snapshot | The **photo kept in the office drawer** – quickest to use |
| Vault-Standard restore point | The **photo sent to the storage unit** – safe even if the office burns down |
| File recovery | **Asking for one folder back** from a photo |
| Restore VM – create new | **Building an identical office next door** from the photos |
| SHA-256 hashes | A **wax seal** on each file – if the seal matches, nothing was changed |
| Soft delete | The storage unit's **14-day shredding delay** – "stop, undo!" still works |
| Always-on soft delete | A delay **nobody can cancel**, not even the owner – exactly what stops ransomware |
| Azure Site Recovery | A **standby office in another city**, kept in sync, ready to move into |

## Architecture

![Architecture diagram](architecture-diagram.png)

| Component | Name | Details |
|---|---|---|
| Region | East US 2 | |
| Resource groups | `rg-az104-project12b` (portal), `rg-az104-project12` (vault), `rg-az104-project12c` (CLI) | Tagged: Environment, CostCenter, Owner, Project |
| NSG | `nsg-p12` | `Allow-SSH-MyIP` – TCP 22 from one IPv4 only (portal); no inbound rules (CLI) |
| VNet | `vnet-p12` | 10.50.0.0/16 – `snet-vm` 10.50.1.0/24 |
| VM | `vm-p12` | **Ubuntu 22.04 LTS Gen2**, Standard_D2s_v3, **Trusted Launch**, **10.50.1.4** |
| Test data | `~/data/payroll.csv`, `~/data/project-notes.txt` | Hashes in `~/data-hashes.txt` |
| Recovery Services vault | `rsv-az104-p12` (portal) / `rsv-az104-p12c` (CLI) | **LRS**, Cross Region Restore off; soft delete **Always-on** (portal) / **Enabled** (CLI) |
| Backup policy | `pol-p12-enhanced` | **Enhanced (V2)**, daily, instant restore **2 days**, daily retention **7 days** |
| Instant restore snapshots | `AzureBackupRG_eastus2_1` (portal) / `rg-az104-p12c-rp1` (CLI) | Restore point collections |
| Staging storage | `stp12stgNNNN` | Standard LRS – temporary data for the VM restore |
| Restored VM | `vm-p12-restored` | **10.50.1.5**, no public IP |

### Recovery tests

| Scenario | Method | Result |
|---|---|---|
| Files deleted on vm-p12 | **File recovery script** – restore point mounted over iSCSI, files copied back | `sha256sum -c` → **2/2 OK** |
| Whole VM needed | **Restore VM → Create new** (vm-p12-restored) | `sha256sum -c` → **2/2 OK** |
| Backup data deleted | **Soft delete → Undelete** | Restore points back |
| Vault owner tries to purge early | **Always-on** soft delete | Refused – kept 14 days |

## Security+ Alignment

| Security+ concept | How this project demonstrates it |
|---|---|
| **Availability / resilience** | Backups with retention; full VM restore to new infrastructure |
| **Backups (types, frequency, retention)** | Snapshot (instant) + vault copy; daily schedule; 7-day retention; on-demand backup |
| **RPO / RTO** | RPO = backup frequency (24 h); RTO = minutes (file recovery) to ~30 min (VM restore); ASR for minutes-level RPO |
| **Integrity** | SHA-256 hashes before and after restore – `sha256sum -c` → OK |
| **Ransomware resilience / immutability** | Soft delete, **Always-on** (irreversible), undelete; immutable vault and MUA covered in the notes |
| **Least privilege / attack surface** | SSH allowed from one IPv4 only; CLI build has **no public IP** (Run command); restored VM has no public IP |
| **Secure transport** | Recovery script connects over an encrypted tunnel; Trusted Launch (Secure Boot, vTPM) |
| **Business continuity / DR** | Backup vs Site Recovery, test failover, failback |
| **Asset management** | Every resource tagged with Environment, CostCenter, Owner, Project |

## Tools Used

| Tool | Purpose |
|---|---|
| Azure Portal | Manual build and tests |
| Azure CLI (Bash) | `deploy.sh`, `test-backup.sh`, `cleanup.sh` – run from the laptop |
| Bicep / ARM | `main.bicep`, `azuredeploy.json` |
| Azure PowerShell | `deploy.ps1` (reference) |
| SSH / SCP | Portal build: log in to vm-p12, copy the recovery script |
| Run command | CLI build: every command on the VMs – no SSH, no public IP |
| Azure Backup file recovery script | Mounts the restore point over iSCSI |
| sha256sum | Integrity check of the restored files |

## Repository Contents

| File | Description |
|---|---|
| `deploy.sh` | Azure CLI build: network, vm-p12 (Ubuntu 22.04, Trusted Launch, no public IP), test data + hashes, vault (LRS, soft delete **Enabled** via ARM), Enhanced policy, staging account, backup enabled, Backup now – waits for the snapshot |
| `test-backup.sh` | Tests 1–19: vault, policy, protection, restore points, file recovery (mount-rp → script via Run command → copy → SHA-256 → unmount-rp), VM restore, soft delete / undelete. Masks the subscription ID and recovery password |
| `cleanup.sh` | Waits for running jobs, switches soft delete off, deletes the backup data and the resource groups (Always-on: keeps only the vault). Leaves `NetworkWatcherRG` alone |
| `backup-policy.json` | The Enhanced (V2) policy: daily, instant restore 2 days, retention 7 days, custom snapshot RG |
| `main.bicep` / `azuredeploy.json` | Bicep and compiled ARM template: network, VM with cloud-init test data, vault, policy, **protected item**, staging account |
| `parameters.json` | Parameters (SSH key and your IPv4 passed at deploy time) |
| `deploy.ps1` | Azure PowerShell: template, Backup now, restore to a new VM |
| `notes-tips-tricks.md` | AZ-104 exam notes on vaults, policies, restore options, soft delete and Site Recovery |
| `architecture-diagram.png` | Architecture diagram |
| `screenshots/00 gui/` | Portal build and test evidence |
| `screenshots/01 cli/` | CLI build and test evidence |

## Deployment Instructions

### Prerequisites

- Azure subscription, logged in: `az login --tenant <tenant-id>`
- Azure CLI and Git on Ubuntu (or Cloud Shell); an SSH key in `~/.ssh/id_rsa.pub`
- Quota for **two** 2-vCPU VMs at once (`az vm list-usage --location eastus2 -o table`)

### Cost

| Item | Approx. cost |
|---|---|
| VNet, NSG, empty vault, policy, SSH key resource | **Free** |
| VM (Standard_D2s_v3 + Standard SSD) | **~$0.10/hour** each (vm-p12, vm-p12-restored) |
| Standard public IP (portal build) | ~$0.005/hour |
| Protected instance (VM ≤ 50 GB) | **$5/month ≈ $0.17/day** |
| Vault storage (LRS) + instant restore snapshots | **Cents** |
| Staging storage account | ~$0 |
| Soft-deleted backup data | **Free for 14 days** |
| **Total** | **≈ $0.50–1.00** per build |

### Method 1: Azure Portal

1. **Free:** resource group, SSH key uploaded with `az sshkey create … --public-key @~/.ssh/id_rsa.pub`, `nsg-p12` (SSH from my IPv4), `vnet-p12`.
2. **~$0.10/hour:** `vm-p12` – **Ubuntu 22.04**, Trusted Launch, **vnet-p12 picked by hand**, key *stored in Azure*. Test files + SHA-256 hashes; `open-iscsi lshw acl` installed.
3. **Free:** vault (LRS; soft delete came up *Always On*), **Enhanced** policy `pol-p12-enhanced`.
4. **+ ~$0.17/day:** backup enabled from the VM's Backup page, **Backup now** – restore point after *Take Snapshot* (8 min).
5. **File recovery:** `rm -rf ~/data` → script downloaded, copied with `scp`, run with `sudo python3` → *Connection succeeded* → files copied back → `sha256sum -c` OK → **Unmount Disks**.
6. **Restore VM → Create new** `vm-p12-restored` (staging account) → Run command → `sha256sum -c` OK.
7. Site Recovery page reviewed (not enabled); VMs deleted.
8. Stop backup + delete data → **soft deleted** → **undelete** → delete again → kept 14 days (Always-on). Everything else deleted.

### Method 2: Azure CLI (Bash) – Primary

```bash
chmod +x *.sh
./deploy.sh          # 25-50 min - VM charges start at [3/9], backup fee at [8/9]
./test-backup.sh     # 45-75 min - Tests 1-19
./cleanup.sh         # straight away
```

Key commands:

```bash
# Vault with LRS and soft delete Enabled (az backup vault create always asks for Always-on)
az resource create -g rg-az104-project12c -n rsv-az104-p12c --resource-type Microsoft.RecoveryServices/vaults \
  --api-version 2024-04-01 --is-full-object --properties "<vault JSON - see deploy.sh step [5/9]>"

# Enhanced policy and protection
az backup policy create -g rg-az104-project12c -v rsv-az104-p12c -n pol-p12-enhanced \
  --backup-management-type AzureIaasVM --policy @backup-policy.json
az backup protection enable-for-vm -g rg-az104-project12c -v rsv-az104-p12c --vm vm-p12 --policy-name pol-p12-enhanced
az backup protection backup-now -g rg-az104-project12c -v rsv-az104-p12c -c vm-p12 -i vm-p12 \
  --backup-management-type AzureIaasVM --retain-until 20-12-2026

# File recovery
az backup restore files mount-rp   -g rg-az104-project12c -v rsv-az104-p12c -c vm-p12 -i vm-p12 -r <rp-name>
az backup restore files unmount-rp -g rg-az104-project12c -v rsv-az104-p12c -c vm-p12 -i vm-p12 -r <rp-name>

# Restore to a new VM
az backup restore restore-disks -g rg-az104-project12c -v rsv-az104-p12c -c vm-p12 -i vm-p12 -r <rp-name> \
  --storage-account stp12stgNNNN --restore-mode AlternateLocation --target-vm-name vm-p12-restored \
  --target-vnet-name vnet-p12 --target-subnet-name snet-vm --target-vnet-resource-group rg-az104-project12c \
  --target-resource-group rg-az104-project12c

# Soft delete
az backup protection disable -g rg-az104-project12c -v rsv-az104-p12c -c vm-p12 -i vm-p12 \
  --backup-management-type AzureIaasVM --delete-backup-data true --yes
az backup protection undelete -g rg-az104-project12c -v rsv-az104-p12c -c vm-p12 -i vm-p12 \
  --backup-management-type AzureIaasVM --workload-type VM
az backup vault backup-properties set -g rg-az104-project12c -n rsv-az104-p12c --soft-delete-feature-state Disable
```

### Method 3: Bicep / ARM

```bash
az group create --name rg-az104-project12c --location eastus2
az deployment group create --resource-group rg-az104-project12c \
  --template-file main.bicep --parameters parameters.json \
  --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)" sshSourceIp="$(curl -4 -s ifconfig.me)"
```

The template creates the **protected item** too, so the VM is backed up on the policy schedule. Backup now, file recovery, restores and soft-delete tests are **actions**, not resources – run them with the CLI or PowerShell.

### Method 4: Azure PowerShell

```powershell
./deploy.ps1
```

## Test Results

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | Vault storage redundancy | **LocallyRedundant** | ✅ |
| 2 | Vault soft delete | **Enabled** | ✅ |
| 3 | Backup policy type | **V2** (Enhanced) | ✅ |
| 4 | Instant restore snapshot retention | **2 days** | ✅ |
| 5 | Daily retention | **7 days** | ✅ |
| 6 | VM security type | **TrustedLaunch** | ✅ |
| 7 | VM protection state | **Protected** | ✅ |
| 8 | Restore points | **1 or more** | ✅ |
| 9 | Simulated data loss | **deleted** | ✅ |
| 10 | Recovery script downloaded (mount-rp) | **downloaded** | ✅ |
| 11 | Script mounts the restore point | **mounted** | ✅ |
| 12 | Files copied back, SHA-256 | **2/2 OK** | ✅ |
| 13 | Unmount the restore point | **unmounted** | ✅ |
| 14 | Restore VM → vm-p12-restored | **Completed** | ✅ |
| 15 | Restored VM private IP | **10.50.1.x** | ✅ |
| 16 | Restored VM public IP | **none** | ✅ |
| 17 | Restored VM data, SHA-256 | **2/2 OK** | ✅ |
| 18 | Delete backup data | **soft deleted** | ✅ |
| 19 | Undelete | **ProtectionStopped** | ✅ |

## Screenshots

```
screenshots/
├── 00 gui/   ← built and tested by hand in the Azure Portal
└── 01 cli/   ← the same build automated with the scripts in this folder
```

Each folder is numbered in the order the steps were done. Subscription IDs, tenant IDs, email addresses, public IPs and the file recovery password are blurred or masked.

### Portal (GUI) – `screenshots/00 gui/`

Built and tested by hand in the Azure Portal.

| File | Shows |
|---|---|
| `00 Resource Group Creation.png` | Resource group in East US 2 with the 4 tags |
| `01 VNet And NSG SSH Rule.png` | nsg-p12 inbound rule **Allow-SSH-MyIP** (SSH from my IPv4 only) on snet-vm |
| `02 VM Created.png` | vm-p12 – Ubuntu 22.04, **Trusted launch**, private IP **10.50.1.4** in vnet-p12 |
| `03 Test Files And Hashes.png` | Test files created and their **SHA-256** hashes saved to `~/data-hashes.txt` |
| `04 Vault Created.png` | Recovery Services vault **rsv-az104-p12** in East US 2 |
| `05 Vault Storage LRS.png` | Backup configuration – storage redundancy **Locally-redundant** |
| `06 Vault Soft Delete Settings.png` | Soft delete **Enabled – Always On**, 14 days |
| `07 Enhanced Backup Policy.png` | **pol-p12-enhanced** – Enhanced, daily, instant restore 2 days, retention 7 days |
| `08 Backup Enabled.png` | vm-p12 protected – vault, policy and *Backup Pre-Check: Passed* |
| `09 Backup Job Running.png` | Backup now job – **Take Snapshot: Completed**, *Transfer data to vault* running |
| `10 Restore Point Snapshot.png` | First restore point – recovery type **Snapshot** |
| `11 Files Deleted.png` | Data loss simulated – `rm -rf ~/data` |
| `12 File Recovery Script.png` | File Recovery – restore point selected, recovery script downloaded (password blurred) |
| `13 Script Mounted Volumes.png` | Script output: **Connection succeeded** – restore point mounted as `/dev/sdc` (Volume1, Volume3) |
| `14 Files Restored Hash Match.png` | Files copied back from the mounted restore point – `sha256sum -c` → **OK, OK** |
| `15 Disks Unmounted.png` | **Unmount Disks** – iSCSI connection to the restore point closed |
| `16 Restore VM Settings.png` | Restore VM → **Create new** vm-p12-restored in vnet-p12 / snet-vm with a staging account |
| `17 Restore Job Completed.png` | Restore job – *Transfer data from vault* and *Create the restored virtual machine* **Completed** |
| `18 Restored VM Files Verified.png` | Run command on vm-p12-restored – data present, `sha256sum -c` → **OK, OK** |
| `19 Site Recovery Options.png` | Disaster recovery page – target region and replication settings (**not enabled**) |
| `20 Backup Data Soft Deleted.png` | Stop backup + Delete backup data → item **Soft deleted** |
| `21 Backup Item Undeleted.png` | **Undelete** → backup stopped, restore points back |
| `23 Backup Data Soft Deleted 14 Days.png` | Backup data deleted again – kept as soft deleted for **14 days** (Always-on) |
| `24 Clean Up.png` | Everything deleted except the locked vault and its snapshot group |

**00 Resource Group Creation** – Resource group in East US 2 with the 4 tags

![00 Resource Group Creation](screenshots/00%20gui/00%20Resource%20Group%20Creation.png)

**01 VNet And NSG SSH Rule** – nsg-p12 inbound rule **Allow-SSH-MyIP** (SSH from my IPv4 only) on snet-vm

![01 VNet And NSG SSH Rule](screenshots/00%20gui/01%20VNet%20And%20NSG%20SSH%20Rule.png)

**02 VM Created** – vm-p12 – Ubuntu 22.04, **Trusted launch**, private IP **10.50.1.4** in vnet-p12

![02 VM Created](screenshots/00%20gui/02%20VM%20Created.png)

**03 Test Files And Hashes** – Test files created and their **SHA-256** hashes saved to `~/data-hashes.txt`

![03 Test Files And Hashes](screenshots/00%20gui/03%20Test%20Files%20And%20Hashes.png)

**04 Vault Created** – Recovery Services vault **rsv-az104-p12** in East US 2

![04 Vault Created](screenshots/00%20gui/04%20Vault%20Created.png)

**05 Vault Storage LRS** – Backup configuration – storage redundancy **Locally-redundant**

![05 Vault Storage LRS](screenshots/00%20gui/05%20Vault%20Storage%20LRS.png)

**06 Vault Soft Delete Settings** – Soft delete **Enabled – Always On**, 14 days

![06 Vault Soft Delete Settings](screenshots/00%20gui/06%20Vault%20Soft%20Delete%20Settings.png)

**07 Enhanced Backup Policy** – **pol-p12-enhanced** – Enhanced, daily, instant restore 2 days, retention 7 days

![07 Enhanced Backup Policy](screenshots/00%20gui/07%20Enhanced%20Backup%20Policy.png)

**08 Backup Enabled** – vm-p12 protected – vault, policy and *Backup Pre-Check: Passed*

![08 Backup Enabled](screenshots/00%20gui/08%20Backup%20Enabled.png)

**09 Backup Job Running** – Backup now job – **Take Snapshot: Completed**, *Transfer data to vault* running

![09 Backup Job Running](screenshots/00%20gui/09%20Backup%20Job%20Running.png)

**10 Restore Point Snapshot** – First restore point – recovery type **Snapshot**

![10 Restore Point Snapshot](screenshots/00%20gui/10%20Restore%20Point%20Snapshot.png)

**11 Files Deleted** – Data loss simulated – `rm -rf ~/data`

![11 Files Deleted](screenshots/00%20gui/11%20Files%20Deleted.png)

**12 File Recovery Script** – File Recovery – restore point selected, recovery script downloaded (password blurred)

![12 File Recovery Script](screenshots/00%20gui/12%20File%20Recovery%20Script.png)

**13 Script Mounted Volumes** – Script output: **Connection succeeded** – restore point mounted as `/dev/sdc` (Volume1, Volume3)

![13 Script Mounted Volumes](screenshots/00%20gui/13%20Script%20Mounted%20Volumes.png)

**14 Files Restored Hash Match** – Files copied back from the mounted restore point – `sha256sum -c` → **OK, OK**

![14 Files Restored Hash Match](screenshots/00%20gui/14%20Files%20Restored%20Hash%20Match.png)

**15 Disks Unmounted** – **Unmount Disks** – iSCSI connection to the restore point closed

![15 Disks Unmounted](screenshots/00%20gui/15%20Disks%20Unmounted.png)

**16 Restore VM Settings** – Restore VM → **Create new** vm-p12-restored in vnet-p12 / snet-vm with a staging account

![16 Restore VM Settings](screenshots/00%20gui/16%20Restore%20VM%20Settings.png)

**17 Restore Job Completed** – Restore job – *Transfer data from vault* and *Create the restored virtual machine* **Completed**

![17 Restore Job Completed](screenshots/00%20gui/17%20Restore%20Job%20Completed.png)

**18 Restored VM Files Verified** – Run command on vm-p12-restored – data present, `sha256sum -c` → **OK, OK**

![18 Restored VM Files Verified](screenshots/00%20gui/18%20Restored%20VM%20Files%20Verified.png)

**19 Site Recovery Options** – Disaster recovery page – target region and replication settings (**not enabled**)

![19 Site Recovery Options](screenshots/00%20gui/19%20Site%20Recovery%20Options.png)

**20 Backup Data Soft Deleted** – Stop backup + Delete backup data → item **Soft deleted**

![20 Backup Data Soft Deleted](screenshots/00%20gui/20%20Backup%20Data%20Soft%20Deleted.png)

**21 Backup Item Undeleted** – **Undelete** → backup stopped, restore points back

![21 Backup Item Undeleted](screenshots/00%20gui/21%20Backup%20Item%20Undeleted.png)

**23 Backup Data Soft Deleted 14 Days** – Backup data deleted again – kept as soft deleted for **14 days** (Always-on)

![23 Backup Data Soft Deleted 14 Days](screenshots/00%20gui/23%20Backup%20Data%20Soft%20Deleted%2014%20Days.png)

**24 Clean Up** – Everything deleted except the locked vault and its snapshot group

![24 Clean Up](screenshots/00%20gui/24%20Clean%20Up.png)

### Azure CLI – `screenshots/01 cli/`

Rebuilt from scratch with `deploy.sh`, tested with `test-backup.sh`, removed with `cleanup.sh` – all run from the laptop.

| File | Shows |
|---|---|
| `00 CLI Deploy Network And VM.png` | `deploy.sh` – login to step [4/9]: network, vm-p12 (Ubuntu 22.04, no public IP), test data + hashes |
| `01 CLI Deploy Vault And Backup.png` | `deploy.sh` [5/9]–[9/9] – vault (LRS, soft delete Enabled), Enhanced policy, staging account, backup enabled, snapshot ready |
| `02 CLI Verification.png` | VERIFICATION – VM, vault, backup item, restore points, jobs |
| `03 CLI Pre-check and Tests 1-8.png` | `test-backup.sh` Tests 1–8 – LRS, soft delete, V2 policy, 2/7 days, Trusted Launch, protected, restore points |
| `04 CLI Tests 9-13 File Recovery.png` | Tests 9–13 – data deleted, recovery script downloaded and run via Run command, files restored (SHA-256 OK), unmounted |
| `05 CLI Tests 14-17 VM Restore.png` | Tests 14–17 – Restore VM job Completed, vm-p12-restored 10.50.1.x, no public IP, data SHA-256 OK |
| `06 CLI Tests 18-19 Soft Delete.png` | Tests 18–19 – delete backup data → soft deleted, undelete → ProtectionStopped |
| `07 CLI Test Summary.png` | SUMMARY table |
| `08 CLI Clean up.png` | `cleanup.sh` – jobs waited/cancelled, soft delete switched off, backup data deleted, resource group deleted |

**00 CLI Deploy Network And VM** – `deploy.sh` – login to step [4/9]: network, vm-p12 (Ubuntu 22.04, no public IP), test data + hashes

![00 CLI Deploy Network And VM](screenshots/01%20cli/00%20CLI%20Deploy%20Network%20And%20VM.png)

**01 CLI Deploy Vault And Backup** – `deploy.sh` [5/9]–[9/9] – vault (LRS, soft delete Enabled), Enhanced policy, staging account, backup enabled, snapshot ready

![01 CLI Deploy Vault And Backup](screenshots/01%20cli/01%20CLI%20Deploy%20Vault%20And%20Backup.png)

**02 CLI Verification** – VERIFICATION – VM, vault, backup item, restore points, jobs

![02 CLI Verification](screenshots/01%20cli/02%20CLI%20Verification.png)

**03 CLI Pre-check and Tests 1-8** – `test-backup.sh` Tests 1–8 – LRS, soft delete, V2 policy, 2/7 days, Trusted Launch, protected, restore points

![03 CLI Pre-check and Tests 1-8](screenshots/01%20cli/03%20CLI%20Pre-check%20and%20Tests%201-8.png)

**04 CLI Tests 9-13 File Recovery** – Tests 9–13 – data deleted, recovery script downloaded and run via Run command, files restored (SHA-256 OK), unmounted

![04 CLI Tests 9-13 File Recovery](screenshots/01%20cli/04%20CLI%20Tests%209-13%20File%20Recovery.png)

**05 CLI Tests 14-17 VM Restore** – Tests 14–17 – Restore VM job Completed, vm-p12-restored 10.50.1.x, no public IP, data SHA-256 OK

![05 CLI Tests 14-17 VM Restore](screenshots/01%20cli/05%20CLI%20Tests%2014-17%20VM%20Restore.png)

**06 CLI Tests 18-19 Soft Delete** – Tests 18–19 – delete backup data → soft deleted, undelete → ProtectionStopped

![06 CLI Tests 18-19 Soft Delete](screenshots/01%20cli/06%20CLI%20Tests%2018-19%20Soft%20Delete.png)

**07 CLI Test Summary** – SUMMARY table

![07 CLI Test Summary](screenshots/01%20cli/07%20CLI%20Test%20Summary.png)

**08 CLI Clean up** – `cleanup.sh` – jobs waited/cancelled, soft delete switched off, backup data deleted, resource group deleted

![08 CLI Clean up](screenshots/01%20cli/08%20CLI%20Clean%20up.png)

## Key Takeaways

1. **Set storage redundancy first.** LRS/GRS can't be changed once a VM is protected.
2. **Trusted Launch needs the Enhanced policy** – and a VM can't go back to Standard afterwards.
3. **A restore point is usable after *Take Snapshot*** – minutes – while *Transfer data to vault* can take hours on the first (full) backup.
4. **File recovery beats a full restore for a few files.** The script mounts the restore point as a disk; copy what you need, then **Unmount Disks**.
5. **Hashes prove a restore.** `sha256sum -c` turns "the files are back" into "the files are identical".
6. **Deleting a VM never deletes its backups**, and deleting backup data with soft delete on only **soft deletes** it.
7. **Always-on soft delete is irreversible** – the vault, its resource group and the snapshot group stay for 14 days, whatever the owner does. That's the point: ransomware with admin rights can't purge your backups.
8. **Backup ≠ disaster recovery.** Backup restores data (RPO hours); Site Recovery fails the workload over to another region (RPO minutes).

## Test Yourself

1. You need to back up a **Trusted Launch** VM, but only the Standard policy is offered. What do you change?
2. A vault protects 10 VMs on GRS. Finance wants LRS. What are the options?
3. A user deleted one folder yesterday. Fastest way to get it back?
4. You must restore a VM but with a **different size** in an **availability set**. Which restore option?
5. An attacker with Owner rights deleted all backup data. What saves you, and what would have made it impossible for them to switch that protection off?
6. You try to delete a Recovery Services vault and it refuses. Name two likely reasons.
7. The VM is in East US 2. Can you protect it with a vault in Central US?
8. What's the difference between **Stop backup – retain data** and **delete data** for billing?
9. The business needs an **RPO of 5 minutes** for a VM. Backup or Site Recovery?
10. The file recovery script can't reach the restore point. Which port must the VM reach outbound?

<details>
<summary>Answers</summary>

1. Use an **Enhanced** policy (V2).
2. Redundancy can't be changed after protection: **stop protection and delete the data** (then change it), or **create a new LRS vault** and move protection.
3. **File recovery** from the latest restore point.
4. **Restore disks**, then create the VM from the disks (template) with the size/availability set you need.
5. **Soft delete** – **undelete** within the retention period. **Always-on** soft delete (plus immutable vault / **MUA** with a Resource Guard) stops anyone disabling it.
6. **Protected items** still exist, or **soft-deleted items** remain (also: registered servers, private endpoints).
7. **No** – the vault must be in the **same region** as the VM.
8. Retain: the **protected instance fee and storage continue**. Delete: billing **stops** (soft-deleted data is free for 14 days).
9. **Azure Site Recovery** – continuous replication; Backup's RPO is the policy frequency (≥ 4 hours).
10. **TCP 3260** (iSCSI) to the vault's recovery endpoint – plus outbound HTTPS.
</details>

## Lessons Learned

- **The VM landed in the wrong VNet.** The portal pre-selected a new VNet (`vnet-eastus2-1`, 172.16.0.0/16), so vm-p12 got **172.16.0.4** and nsg-p12's SSH rule never applied – IP flow verify showed **DenyAllInBound**. I recreated the VM with **vnet-p12 picked by hand** and checked the Review page and the private IP (10.50.1.4).
- **Deleting a VM doesn't delete everything.** The NIC, public IP, auto-created NSG and VNet were left behind until I deleted them – NIC first, because the others were attached to it.
- **My IP check returned IPv6.** `curl ifconfig.me` can return an IPv6 address that an IPv4 NSG rule never matches – `curl -4` fixed it.
- **Pasting the SSH key failed, and so did downloading a generated key.** Uploading my own key from the laptop with `az sshkey create --public-key @~/.ssh/id_rsa.pub` (the CLI reads the file itself) and choosing *Use existing key stored in Azure* worked first time.
- **Running commands on the wrong machine.** I ran `ssh` from inside the VM to its own public IP (timed out) and the recovery script on the laptop (`sudo` asked for my laptop password). The prompt – `h@h` vs `azureuser@vm-p12` – tells you where you are.
- **The vault came up with *Always-on* soft delete.** It couldn't be disabled (`BMSUserErrorDisablingSoftDeleteStateNotAllowed`), so the vault, its resource group and `AzureBackupRG_eastus2_1` (the snapshot group) stay locked for 14 days after the backup data is deleted. I built the second attempt in a new resource group.
- **Backup went into the old vault.** On the VM's Backup page, *Select existing* offered the old vault first and `pol-p12-enhanced` existed in both, so nothing looked wrong. Always check the vault name before **Enable backup**.
- **Extra *Backup now* clicks fail** – only one backup job per VM can run at a time.
- **The file recovery script failed on Ubuntu 24.04.** Python 3.12 has no `asyncore`, so the script installed `pyasyncore`; then the iSCSI login was rejected (*initiator failed authorization*), and later runs reused a stale tunnel. The logs (root-owned – `sudo` needed to read them) showed the CHAP failure. Rebuilding on **Ubuntu 22.04** with `open-iscsi lshw acl` pre-installed gave *Connection succeeded* on the first run.
- **The first full backup's *Transfer data to vault* took over three hours** in the CLI build. `cleanup.sh` waits for running jobs; I cancelled it with `az backup job stop` so the clean-up could finish.
- **`az backup vault create` always requests Always-on soft delete.** The CLI build creates the vault through ARM (`az resource create`) with soft delete **Enabled**, so `cleanup.sh` could switch it off and delete the vault the same day.
- **Restoring to *NoZone* uses the vault tier,** which is slower than a snapshot restore; the staging account must be Standard, in the same region, with key access and public access enabled.
- **A long dash in the folder name** (`project 12 – VM Backup & Restore`) would have broken the README link pattern – renamed to a normal hyphen.

### Next Project

**Project 13 – Azure Monitor & Log Analytics** | Log Analytics workspace, data collection rules, KQL, metric/log/Activity Log alerts, action groups, IP flow verify | Logging, monitoring, alerting, audit trails
