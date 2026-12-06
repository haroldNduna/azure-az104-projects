# Project 11 – Notes, Tips & Tricks (AZ-104)

Exam-focused notes on **storage security**: account settings, redundancy, access tiers and lifecycle, SAS, data-plane roles, Azure Files and private endpoints.

## Storage accounts

| Fact | Detail |
|---|---|
| Name | **3–24 lowercase letters and numbers**, globally unique (it becomes a DNS name) |
| Kinds | **StorageV2** (general purpose v2 – the default); **Premium**: BlockBlobStorage, FileStorage, page blobs |
| Performance | **Standard** (HDD-backed, all services) or **Premium** (SSD, one service per account) – can't be changed after creation |
| Endpoints | `https://<name>.blob.core.windows.net`, `.file.`, `.queue.`, `.table.`, `.dfs.` (Data Lake) |
| Hierarchical namespace | Turns on **Data Lake Storage Gen2** – a create-time choice |
| Upgrade | GPv1 → **GPv2** is one-way, no downtime |

### Redundancy

| Option | Copies | Survives | Notes |
|---|---|---|---|
| **LRS** | 3 in one datacenter | Disk/rack failure | Cheapest; supports Archive |
| **ZRS** | 3 across availability zones | Datacenter (zone) failure | **No Archive tier** |
| **GRS** | LRS + LRS in the paired region | Region outage (after failover) | Secondary readable only with **RA-GRS** |
| **GZRS** | ZRS + LRS in the paired region | Zone **and** region | **RA-GZRS** for read access |

- Change LRS ↔ GRS in **Configuration**; to/from ZRS needs a **conversion** (live migration request).
- **Failover** (customer-managed) makes the secondary the primary – the account becomes **LRS** afterwards.

## Security settings (Configuration / Security tab)

| Setting | Secure value | What it does |
|---|---|---|
| **Secure transfer required** | Enabled | **HTTPS only** for REST; SMB must use **3.x with encryption** |
| **Minimum TLS version** | **1.2** | Rejects TLS 1.0/1.1 clients |
| **Allow blob anonymous access** | Disabled | No container can be set to Blob/Container public level |
| **Allow storage account key access** | Disabled in production | Blocks Shared Key **and** account/service SAS – only Entra ID (and user delegation SAS) work |
| **Default to Microsoft Entra authorization in the portal** | Enabled | Portal reads data with **your identity**, not the key |
| **Cross-tenant replication** | Disabled | Object replication only within your tenant |
| **Infrastructure encryption** | Create-time only | **Double encryption** (two layers, two keys) – can't be turned on later |

> ⚠️ **Lesson from this project:** in the current portal **Security** is its **own tab**. Order: Basics → Advanced → Networking → Data protection → **Security** → Encryption → Tags → Review + create.

## Encryption

| Option | Who manages the key | Exam point |
|---|---|---|
| **Microsoft-managed keys (MMK)** | Microsoft | Default, always on (AES-256), can't be turned off |
| **Customer-managed keys (CMK)** | You, in **Key Vault** or Managed HSM | Needs a **managed identity** with key access; Key Vault needs **soft delete + purge protection** |
| **Customer-provided keys** | Client sends the key per request | Blob only |
| **Encryption scopes** | Per container / blob | Different keys inside one account |

## Access tiers and lifecycle management

| Tier | Online? | Min. retention (early-deletion charge) | Use |
|---|---|---|---|
| **Hot** | ✅ | – | Frequent access |
| **Cool** | ✅ | **30 days** | Infrequent, ≥ 30 days |
| **Cold** | ✅ | **90 days** | Rare, ≥ 90 days |
| **Archive** | ❌ **offline** | **180 days** | Backups/compliance; **blob level only** |

- Account default tier: **Hot or Cool** (Cold/Archive can't be the account default).
- **Archive** blobs can't be read: `BlobArchived` / *This operation is not permitted on an archived blob*. **Rehydrate** by changing the tier (or copying) to Hot/Cool/Cold: **Standard** priority up to **15 hours**, **High** under **1 hour** (< 10 GB).
- Archive isn't supported on **ZRS / GZRS / RA-GZRS** accounts.
- **Lifecycle management** (Data management → Lifecycle management): rules with **filters** (blob type, **prefix** = `container/path`, blob index tags) and **actions** (tierToCool, tierToCold, tierToArchive, delete) after *days since modification / creation / last access*. Rules run **once a day** – changes can take **up to 24 hours** to apply.
- **Last access time tracking** must be enabled to use *days after last access*.
- Code View shows the JSON policy – the same JSON `az storage account management-policy create --policy @file.json` takes.

## Authorizing data access

| Method | Signed with | Revoke by | Notes |
|---|---|---|---|
| **Microsoft Entra ID + RBAC** | Your token | Remove the role | **Recommended** |
| **Account key (Shared Key)** | Account key | **Rotate the key** | Full access to everything – two keys for rotation |
| **Account SAS** | Account key | Rotate the key | Several services at once |
| **Service SAS** | Account key | Rotate the key, or delete/change its **stored access policy** | One service |
| **User delegation SAS** | **User delegation key** (from Entra ID) | **Revoke user delegation keys**, or remove the user's role | **Blob only**; max **7 days**; most secure SAS |
| Anonymous | – | Disable anonymous access | Containers: Private / Blob / Container level |

### SAS fields worth recognising

| Field | Meaning |
|---|---|
| `sv` | Service version |
| `sp` | Permissions (r, w, d, l, a, c…) |
| `st` / `se` | Start / expiry time |
| `spr` | Protocol (`https`) |
| `sip` | Allowed IP range |
| `sr` | Resource (b = blob, c = container) |
| `skoid`, `sktid`, `skt`, `ske`, `sks`, `skv` | **User delegation key** – object ID, tenant, key start/expiry… (only in a user delegation SAS) |
| `sig` | Signature – change one character and the request gets **403** |

- **Stored access policy** (on a container): up to **5** per container; lets you change or revoke a **service SAS** without rotating keys.
- **Revoke user delegation keys** invalidates **every** user delegation SAS for the account.

> ⚠️ **Lessons from this project:** the *Generate SAS token and URL* button stays grey until the dates and permissions are valid and **you have a data role**. **User-bound SAS** must be **Disabled** to test the URL in a browser (a user-bound SAS only works for that signed-in user). There's no *Save* for a SAS – it isn't stored in Azure.

## Data-plane roles (Owner is not enough)

| Role | Allows |
|---|---|
| **Storage Blob Data Reader** | Read/list blobs |
| **Storage Blob Data Contributor** | Read/write/delete blobs; generate a **user delegation SAS** |
| **Storage Blob Data Owner** | Contributor + set POSIX ACLs (Data Lake) |
| **Storage File Data SMB Share Reader / Contributor / Elevated Contributor** | Azure Files over **SMB** with identity-based auth (AD DS / Entra Kerberos) |
| **Storage File Data Privileged Reader / Contributor** | Azure Files with Entra ID over **REST / the portal**, ignoring file ACLs |
| **Storage Account Contributor** | Manage the account **and list keys** (so effectively data access via keys) |
| **Reader and Data Access** | View the account and **list keys** |

- **Owner / Contributor** are **management plane** – they can't read blob data with Entra ID unless key access is used.
- Role assignments take a **few minutes** to take effect.

> ⚠️ **Lesson from this project:** the file share upload failed with *not authorized* until I added **Storage File Data Privileged Contributor** (or switched the portal to *Access key*).

## Azure Files

| Fact | Detail |
|---|---|
| Protocols | **SMB** (port **445**, Windows/Linux/macOS) and **NFS** (Premium, Linux) |
| Tiers (Standard) | **Transaction optimized**, **Hot**, **Cool**; **Premium** = SSD (FileStorage account) |
| Identity for SMB | **AD DS**, **Microsoft Entra Domain Services**, **Microsoft Entra Kerberos** (hybrid identities) |
| Port 445 | Often **blocked by ISPs** – use VPN / ExpressRoute or a private endpoint |
| **Share snapshots** | Read-only, point-in-time, up to **200** per share |
| **Soft delete** | Recovers deleted **shares** (1–365 days) |
| **Azure File Sync** | Caches shares on Windows Servers (cloud tiering); **Storage Sync Service** → sync group → cloud + server endpoints |
| Backup | **Azure Backup** (Recovery Services vault) uses share snapshots |

## Network security

| Option | How it works | Exam point |
|---|---|---|
| **Public network access: Enabled from all networks** | Anyone with valid auth | Default |
| **Enabled from selected networks** (firewall) | Allow listed **VNets/subnets** and **public IP ranges** | *Allow trusted Microsoft services* exception |
| **Service endpoint** (Microsoft.Storage) | Subnet traffic goes over the Azure backbone; still the **public IP** of the account | Free; subnet-level; same region (+ paired) |
| **Private endpoint** | A **private IP in your subnet** for one **sub-resource** (blob, file, dfs, queue, table, web) | Needs **private DNS** (`privatelink.<service>.core.windows.net`); one endpoint per sub-resource; billed per hour + data |
| **Public network access: Disabled** | Only private endpoints | The portal and your PC lose data access too (unless they come through the VNet) |

- **Split-horizon DNS:** `account.file.core.windows.net` → CNAME `account.privatelink.file.core.windows.net`. Inside a VNet **linked** to the private zone that resolves to the **private IP**; outside, to the public address.
- The **DNS zone group** on the private endpoint creates and removes the A record automatically.
- A private endpoint for **blob** doesn't cover **file** – each sub-resource needs its own.

## Data protection

| Feature | Protects against |
|---|---|
| **Blob soft delete** (1–365 days) | Deleted or overwritten blobs |
| **Container soft delete** | Deleted containers |
| **Versioning** | Overwrites – every write keeps the previous version |
| **Point-in-time restore** | Restores block blobs to an earlier time (needs versioning, change feed, soft delete) |
| **Immutable storage** (WORM) | **Time-based retention** or **legal hold**; *locked* policies can't be shortened |
| **Resource lock** (CanNotDelete) | Deleting the **storage account** (not the data inside) |
| **Object replication** | Async copy of block blobs to another account (needs versioning + change feed) |

## Tools

| Tool | Use |
|---|---|
| **AzCopy** | Fast copy CLI: `azcopy copy <src> <dst-with-SAS>`; `azcopy login` for Entra ID; `--recursive`; `sync` |
| **Azure Storage Explorer** | Desktop GUI: browse, upload, manage SAS and access policies |
| **Import/Export service** | Ship **disks** to/from a datacenter (Data Box for larger volumes) |
| `az storage ... --auth-mode login` | Use your Entra identity instead of keys |

## Quick-fire exam traps

1. **Archive blob, need it in under an hour** → rehydrate with **High priority**.
2. **SAS leaked, created with the account key** → **rotate the key** used to sign it (or remove the stored access policy).
3. **User delegation SAS leaked** → **revoke user delegation keys** (or remove the user's role).
4. **Owner can't see blobs with "Microsoft Entra user account"** → assign **Storage Blob Data Reader/Contributor**.
5. **Lifecycle rule didn't move blobs today** → rules run **daily**; allow up to **24 hours**.
6. **Need double encryption** → **infrastructure encryption** at **creation** (new account otherwise).
7. **Mount an Azure file share from home fails** → **port 445** blocked by the ISP.
8. **VM resolves the storage account to a public IP despite the private endpoint** → the private DNS zone isn't **linked** to that VNet (or the record is missing).
9. **Archive tier missing** → the account is **ZRS / GZRS**.
10. **Disable Shared Key** → account SAS and service SAS stop working; **user delegation SAS still works**.
