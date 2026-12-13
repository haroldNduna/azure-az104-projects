# Project 12 – Notes, Tips & Tricks (AZ-104)

Exam-focused notes on **Azure Backup** for VMs: vaults, policies, restore options, soft delete and Site Recovery.

## Which vault?

| Vault | Protects | Notes |
|---|---|---|
| **Recovery Services vault** | **Azure VMs**, Azure Files, SQL / SAP HANA in VMs, on-premises (MARS agent, MABS, DPM) | What AZ-104 asks about for VMs; also hosts **Azure Site Recovery** |
| **Backup vault** (Data Protection) | **Azure Disks**, **Blobs**, Azure Database for PostgreSQL, AKS | Newer workloads; different restore flows |

- The vault must be in the **same region** as the VM (one vault can protect many VMs in that region).
- A VM can be protected by **only one vault** at a time.
- **Azure Business Continuity Center** (formerly Backup center) shows all vaults, jobs and protected items in one place.

## Storage redundancy

| Option | Copies | Notes |
|---|---|---|
| **LRS** | 3 in one datacenter | Cheapest – lab choice |
| **ZRS** | 3 across availability zones | Zone failure |
| **GRS** (default) | LRS + paired region | **Cross Region Restore (CRR)** possible – restore in the paired region |

> ⚠️ **Exam point:** redundancy can only be changed **before any item is protected**. After that: stop protection and delete data, or create a new vault.

## Backup policies

| | **Standard** | **Enhanced** |
|---|---|---|
| Frequency | Once a day | **Every 4, 6, 8, 12 hours** or daily |
| Instant restore (snapshots) | 1–5 days | **1–30 days** |
| **Trusted Launch / Confidential VMs, Ultra / Premium SSD v2** | ❌ | ✅ **required** |
| Switch back | – | **Can't** go back to Standard once a VM uses Enhanced |

- **Retention:** daily (7–9999 days), weekly, monthly, yearly points (GFS).
- **Instant restore** snapshots live in a resource group named **AzureBackupRG_\<region\>_1** unless you set a **custom RG prefix** in the policy.
- **Backup now** = on-demand backup with its own **retain until** date; doesn't change the schedule.

### How a backup job runs

| Phase | Typical time | Result |
|---|---|---|
| **Take Snapshot** | minutes | **Snapshot** tier restore point – usable immediately (instant restore) |
| **Transfer data to vault** | 30 min – several hours (the **first** backup is a full copy) | **Vault-Standard** tier |
| Validate | minutes | job Completed |

- Only **one backup job per VM** at a time – a second *Backup now* fails within seconds.
- The **VM agent** must be **Ready**; Azure Backup installs the **VMSnapshot / VMSnapshotLinux** extension.
- The VM needs **outbound** access to Azure (backup extension + file recovery).

### Consistency

| Type | When |
|---|---|
| **Application-consistent** | Windows with **VSS**; Linux with **pre/post scripts** |
| **File-system consistent** | Linux without scripts (default) |
| **Crash-consistent** | VM shut down / snapshot without the agent's help |

## Restore options

| Option | What you get | Notes |
|---|---|---|
| **Create new VM** | A new VM from the restore point | Needs a **staging storage account** (same region, not Premium/ZRS-only); choose VNet/subnet |
| **Restore disks** | Managed disks (+ a template) | Then build/customise the VM yourself (e.g. different size, availability set) |
| **Replace existing** | Overwrites the original VM's disks | Original disks kept as a **snapshot** before replacement |
| **Cross Region Restore** | Restore in the **paired region** | GRS vault with CRR enabled |
| **File recovery** (item-level) | Individual files/folders | Download a **script** (exe for Windows, Python for Linux), run on a VM; it mounts the restore point over **iSCSI (TCP 3260 outbound)**; session valid **12 hours**; **Unmount Disks** when done |

- Restores **from the Snapshot tier** are fastest; restores to a different zone/region or after the snapshots expire use the **Vault tier**.
- A restored VM is a **copy**: same OS disk contents, new NIC/IP, **no public IP** unless you add one.
- **Deleting a VM never deletes its backups** – the backup item stays until you stop protection.

## Stopping protection

| Choice | Restore points | Billing |
|---|---|---|
| **Stop backup – Retain backup data** | Kept (forever or per retention) | Protected instance fee + storage continue |
| **Stop backup – Delete backup data** | Deleted (→ **soft deleted** if soft delete is on) | Stops |
| **Resume backup** | – | Re-applies a policy |

## Security features

| Feature | Protects against | Exam point |
|---|---|---|
| **Soft delete** | Accidental / malicious deletion | Deleted backup data kept **14 days** (configurable 14–180) at **no cost** for 14 days; **Undelete** restores the item |
| **Always-on soft delete** | Turning soft delete off | **Irreversible** – nobody (even the owner) can disable it or purge early |
| **Immutable vault** | Reducing retention / deleting restore points early | *Unlocked* → can still disable; **Locked** → irreversible |
| **Multi-user authorization (MUA)** | A single admin weakening protection | Critical operations need approval via a **Resource Guard** in another subscription/tenant |
| **Encryption** | Data at rest | Platform-managed keys by default; **customer-managed keys** (Key Vault) optional |
| **Private endpoints** | Public network exposure | Vault traffic over Private Link |

### Deleting a vault – checklist
1. No **protected items** (stop backup + delete data)
2. No **soft-deleted** items (undelete + delete with soft delete **off**, or wait for expiry)
3. No registered servers / storage accounts, no private endpoints
4. Then delete the vault (and the **AzureBackupRG_…** snapshot group)

> ⚠️ With **Always-on**, steps 2–4 must wait until the soft-delete period ends.

## Azure Site Recovery (ASR)

| | **Azure Backup** | **Azure Site Recovery** |
|---|---|---|
| Goal | **Restore data** (deleted, corrupted, ransomware) | **Business continuity** – run the workload elsewhere |
| RPO | Hours (policy frequency) | **Seconds – minutes** (continuous replication) |
| RTO | Minutes – hours | Minutes (**failover**) |
| Key terms | Vault, policy, restore point, retention | Replication policy, **recovery plan**, **test failover** (isolated VNet, no impact), **failover**, **commit**, **re-protect**, **failback** |

- ASR for Azure VMs replicates **to another region**; a **cache storage account** sits in the source region.
- **Test failover** should use an **isolated** network; clean it up afterwards.
- Pricing: per protected instance (first **31 days free** per instance) + replica storage/compute.

## Monitoring

- **Backup jobs** and **alerts** in the vault / Business Continuity Center.
- **Azure Monitor alerts** for job failures (built-in) – send to an **action group**.
- **Backup reports** need **diagnostic settings** → Log Analytics workspace.

## Quick-fire exam traps

1. **Trusted Launch VM can't pick the Standard policy** → use **Enhanced**.
2. **Need GRS → LRS after protecting VMs** → not possible; stop protection/delete data or new vault.
3. **One file deleted yesterday** → **File recovery**, not a full VM restore.
4. **Restore a VM with a different size/availability set** → **Restore disks**, then create the VM.
5. **Backup data deleted by an attacker** → **Undelete** within the soft-delete period.
6. **Can't delete the vault** → protected or **soft-deleted** items remain (Always-on: wait).
7. **VM in West Europe, vault in North Europe** → not allowed; same region.
8. **Restore in the paired region** → GRS + **Cross Region Restore**.
9. **RPO of minutes for a VM** → **Site Recovery**, not Backup.
10. **Test DR without touching production** → ASR **test failover** to an isolated VNet.
