# Project 11 – Storage Security – Portal Walkthrough

> Personal notes – **not committed** (`portal-walkthrough.*` is in `.gitignore`).
> Repo folder: `project 11 - Storage Security`, screenshots in **lowercase** `screenshots/00 gui/`.
> Each 📸 is a file name in `screenshots/00 gui/`. Blur the subscription ID, tenant ID, email, **SAS tokens (`sig=…`)** and **account keys**.

## What you're building

| Item | Name | Details |
|---|---|---|
| Resource group | `rg-az104-project11` | East US 2, 4 tags |
| VNet | `vnet-p11` 10.40.0.0/16 | `snet-pe` 10.40.1.0/24 (private endpoint) · `snet-vm` 10.40.2.0/24 (test VM) · `nsg-p11` |
| Storage account | `stp11hn<4 digits>` (globally unique, lowercase) | StorageV2, Standard **LRS**, Hot, **HTTPS only, TLS 1.2**, **no anonymous blob access** |
| Container | `documents` | Private; 3 small test files |
| Lifecycle rule | `hot-cool-archive` | Cool after 30 days · Archive after 90 · delete after 365 |
| User delegation SAS | on `documents/report.txt` | Signed with **your Entra ID**, read-only, HTTPS, 1 hour |
| File share | `share-p11` | Azure Files (SMB 445), 5 GiB quota |
| Private endpoint | `pe-stp11-file` | Sub-resource **file**, in `snet-pe`, private DNS zone `privatelink.file.core.windows.net` |
| Public network access | **Disabled** (at the end) | Storage reachable only through the private endpoint |
| Test VM | `vm-p11` 10.40.2.4 | Ubuntu 24.04, no public IP – tests DNS and port 445 with **Run command** |

**Office building analogy:** a **storage account** is the company's **records archive**. **Access tiers** are shelves: **Hot** at the front desk (quick, pricier rent), **Cool** in the back room, **Archive** in an **off-site warehouse** (cheap, but hours to fetch). **Lifecycle management** is the **filing policy** that moves boxes back automatically as they age. A **user delegation SAS** is a **visitor pass signed by a named employee** – limited to one room, one hour, read-only, and cancelled if that employee's signing rights are revoked. A **private endpoint** is a **private corridor** from your office straight into the archive; **disabling public access** **bricks up the street door**, so only people inside the building can get in.

---

## ⏱ Time and 💲 cost by stage

| Stage | Parts | Hands-on | Waiting | Cost of the stage |
|---|---|---|---|---|
| 🟢 **A – Prep**: RG, VNet, NSG | 0–2 | 15 min | – | **$0** |
| 🟢 **B – Secure storage account + container** | 3–5 | 20 min | 1 min | **~$0** (a few KB of data = fractions of a cent) |
| 🟢 **C – Lifecycle management + access tiers** | 6–8 | 20 min | – | **~$0** (tiny Cool/Archive early-deletion fee on KB-sized files) |
| 🟢 **D – User delegation SAS** | 9–12 | 25 min | 2–5 min (role) | **$0** |
| 🟡 **E – Azure Files + private endpoint + private DNS** | 13–16 | 25 min | 2–3 min | **~$0.01/hour** (endpoint) + **~$0.02/day** (DNS zone) |
| 🔴 **F – Test VM inside the VNet** | 17–19 | 30 min | 5 min | **~$0.10/hour** → about **$0.05–0.10** |
| 🟢 **G – Clean up** | 20 | 10 min | 5–10 min | **$0** |
| **Total** | | **~2 h 25 min** | **~15 min** | **≈ $0.10–0.20** if done in one go |

### What each item costs

| Item | Cost |
|---|---|
| Resource group, VNet, subnets, NSG | **Free** |
| Storage account (Hot LRS) with a few KB of blobs and files | **Fractions of a cent** (per GB-month + per 10,000 operations) |
| Cool / Archive tiers | Cheaper storage, but **minimum durations** (Cool 30 days, Archive 180 days) – deleting earlier charges the rest of the period. For KB-sized files: **fractions of a cent** |
| Archive **rehydration** | Charged per GB + takes **hours** – **not done** in this project |
| Lifecycle management rules | **Free** (you pay only for the tier changes they make) |
| SAS tokens, role assignments | **Free** |
| **Private endpoint** | **~$0.01/hour** + ~$0.01 per GB processed |
| **Private DNS zone** | **~$0.50/month**, charged per day → **~$0.02/day** |
| **Test VM** (Standard_D2s_v3 + Standard SSD) | **~$0.10/hour** – the main cost |

*Prices are approximate pay-as-you-go for East US 2.*

> **Order matters:** do the **SAS tests (Stage D) before disabling public access (Stage E)** – once public access is off, your browser and Cloud Shell can't reach the storage account either.

---

# 🟢 STAGE A – PREP (Parts 0–2) · ~15 min · $0

## Part 0 – Pre-checks · ⏱ 5 min · 🟢 Free

1. **Subscriptions → Usage + quotas** → East US 2 → *Total Regional vCPUs*: **2 free** (for the test VM in Stage F).
2. **Virtual machines**: nothing else running.

## Part 1 – Resource group · ⏱ 5 min · 🟢 Free

**Resource groups → + Create** → `rg-az104-project11`, **East US 2**
Tags: `Environment=Lab` · `CostCenter=IT-Services` · `Owner=Harold Nduna` · `Project=AZ104-Project11`
📸 `00 Resource Group Creation.png`

## Part 2 – NSG and VNet with two subnets · ⏱ 5 min · 🟢 Free

1. **Network security groups → + Create** → `nsg-p11`, RG `rg-az104-project11`, East US 2, tags → Create (default rules).
2. **Virtual networks → + Create** → `vnet-p11`, East US 2:
   - **IP addresses**: address space `10.40.0.0/16`; delete the default subnet if it doesn't match, then add:

| Subnet | Range | NSG |
|---|---|---|
| `snet-pe` | 10.40.1.0/24 | none (private endpoints) |
| `snet-vm` | 10.40.2.0/24 | **nsg-p11** |

   - Security tab: Bastion, Firewall, DDoS **off** · Tags → **Create**
3. Check **vnet-p11 → Subnets** shows **both** subnets (the Project 08 lesson).
📸 `01 VNet And Subnets.png`

---

# 🟢 STAGE B – SECURE STORAGE ACCOUNT (Parts 3–5) · ~20 min · ~$0

## Part 3 – Create the storage account · ⏱ 10 min · 🟢 ~$0

**Storage accounts → + Create**

### Tab 1 – Basics

| Field | Enter |
|---|---|
| Resource group | **rg-az104-project11** |
| Storage account name | `stp11hn` + 4 digits, e.g. `stp11hn4821` – **3–24 lowercase letters and numbers, globally unique** |
| Region | **East US 2** |
| Primary service | *Azure Blob Storage or Azure Data Lake Storage Gen 2* (or leave empty) |
| Performance | **Standard** |
| Redundancy | **Locally-redundant storage (LRS)** – cheapest, and Archive works with LRS (not ZRS) |

### Tab 2 – Advanced

| Field | Enter | Why |
|---|---|---|
| Require secure transfer for REST API operations | ✅ | **HTTPS only** – encryption in transit |
| Allow enabling anonymous access on individual containers | ⬜ **unticked** | No public/anonymous blobs |
| Enable storage account key access | ✅ (leave on for this lab) | Azure Files over SMB and the portal's *Access key* fallback use it; production often disables it |
| Default to Microsoft Entra authorization in the Azure portal | ✅ **ticked** | The portal uses **your identity** for data, not the account key |
| Minimum TLS version | **Version 1.2** | |
| Permitted scope for copy operations | From any storage account | |
| Hierarchical namespace | ⬜ | Not needed |
| Access tier | **Hot** | Starting tier for new blobs |
| Large file shares / SFTP / NFS | leave off | |

### Tab 3 – Networking

| Field | Enter |
|---|---|
| Network access | **Enable public access from all networks** (for now – it's **disabled** in Part 16) |
| Routing preference | Microsoft network routing |

### Tab 4 – Data protection → leave the defaults (blob soft delete 7 days, container soft delete 7 days, file share soft delete 7 days). Leave versioning and change feed **off**.
### Tab 5 – Encryption → **Microsoft-managed keys (MMK)** · Infrastructure encryption **off** (can't be changed later – note for the exam)
### Tab 6 – Tags → the 4 tags
### **Review + create → Create** (about 30 seconds)

📸 `02 Storage Account Security Settings.png` (storage account → **Settings → Configuration**: secure transfer **Enabled**, anonymous access **Disabled**, TLS **1.2**)

## Part 4 – Private container · ⏱ 5 min · 🟢 Free

1. Storage account → **Data storage → Containers → + Container** → Name `documents` → Anonymous access level **Private (no anonymous access)** (the only option, because anonymous access is disabled) → **Create**.
📸 `03 Container Private.png`

## Part 5 – Upload three small test files · ⏱ 5 min · 🟢 ~$0

1. On your laptop, create three tiny text files:
   ```bash
   echo "Quarterly report - Project 11" > report.txt
   echo "Old invoice - move to Cool"    > invoice-2023.txt
   echo "Old contract - move to Archive" > contract-2020.txt
   ```
2. **documents → Upload** → select all three → **Upload**.
   *If you see "You do not have permissions to list the data using your user account with Microsoft Entra ID"* – that's the lesson in Part 9: as an **Owner** you manage the account, but **reading data** needs a **Storage Blob Data** role. Click **Switch to Access key** for now, or do Part 9's role assignment first.
📸 `04 Blobs Uploaded.png` (all three in Hot tier)

---

# 🟢 STAGE C – LIFECYCLE MANAGEMENT AND ACCESS TIERS (Parts 6–8) · ~20 min · ~$0

## Part 6 – Lifecycle management rule · ⏱ 10 min · 🟢 Free

Storage account → **Data management → Lifecycle management → + Add a rule**

### Details tab

| Field | Enter |
|---|---|
| Rule name | `hot-cool-archive` |
| Rule scope | **Limit blobs with filters** |
| Blob type | **Block blobs** |
| Blob subtype | **Base blobs** |

### Base blobs tab (**+ Add conditions** for each row)

| If base blobs were… | More than (days ago) | Then |
|---|---|---|
| **Last modified** | `30` | **Move to cool storage** |
| **Last modified** | `90` | **Move to archive storage** |
| **Last modified** | `365` | **Delete the blob** |

### Filter set tab
- Blob prefix: `documents/` (only this container)

**Add**.
📸 `05 Lifecycle Rule.png` (the rule list) · 📸 `06 Lifecycle Rule Code View.png` (**Code View** tab – the JSON policy)

> The policy runs **about once a day**, so the 30/90/365-day rules won't act on today's files. Part 7 shows the same tiers by hand.

## Part 7 – Change tiers by hand · ⏱ 5 min · 🟢 ~$0

1. **documents** → tick **invoice-2023.txt** → **Change tier** → **Cool** → Save.
2. Tick **contract-2020.txt** → **Change tier** → **Archive** → Save.
3. Show the **Access tier** column (column options if hidden): report = **Hot**, invoice = **Cool**, contract = **Archive**.
📸 `07 Access Tiers Hot Cool Archive.png`

## Part 8 – Archive is offline · ⏱ 5 min · 🟢 Free

1. Click **contract-2020.txt** → **Download** → it fails: *This operation is not permitted on an archived blob* (or **Edit** is greyed out).
📸 `08 Archive Blob Offline.png`
2. Click **Change tier** on it → look at the **Rehydrate priority** options (**Standard** up to 15 hours · **High** under 1 hour for small blobs) → **Cancel** (don't rehydrate – it costs and takes hours).
📸 `09 Rehydrate Options.png`

> **Exam points:** Hot → Cool → **Cold** → Archive; Archive is **offline** (rehydrate first, **hours**); minimum days: **Cool 30, Cold 90, Archive 180**; Archive isn't supported on **ZRS/GZRS** accounts; lifecycle rules can also use **last accessed** time (enable access tracking) and act on **versions/snapshots**.

---

# 🟢 STAGE D – USER DELEGATION SAS (Parts 9–12) · ~25 min · $0

## Part 9 – Give yourself a data role · ⏱ 5 min (+2–5 min to apply) · 🟢 Free

A **user delegation SAS** is signed with **your Entra ID** – you need a role that can **generate a user delegation key** and **read the data**. Being **Owner** isn't enough (Owner = **management plane**; blobs = **data plane**).

Storage account → **Access control (IAM) → + Add → Add role assignment**
- Role: **Storage Blob Data Contributor** → Next
- Members: **User, group, or service principal** → **+ Select members** → **your own account** → Select
- **Review + assign**
📸 `10 Storage Blob Data Role.png`

Wait **2–5 minutes**, then in **documents** make sure **Authentication method** (top of the container page) says **Microsoft Entra user account** – the blob list still loads.

## Part 10 – Generate the user delegation SAS · ⏱ 5 min · 🟢 Free

**documents → report.txt → Generate SAS**

| Field | Enter |
|---|---|
| **Signing method** | **User delegation key** ← not *Account key* |
| Permissions | **Read** only |
| Start | now |
| Expiry | **1 hour** from now |
| Allowed IP addresses | empty (or your public IP) |
| Allowed protocols | **HTTPS only** |

**Generate SAS token and URL** → copy the **Blob SAS URL**.
📸 `11 User Delegation SAS.png` – **blur the `sig=` value**. Note the `skoid`, `sktid`, `skt`, `ske` parameters in the token: they identify **your user** and the **delegation key** – an account-key SAS doesn't have them.

> If *User delegation key* is greyed out, the role from Part 9 hasn't applied yet – wait a few minutes and reopen Generate SAS.

## Part 11 – Use it, and break it · ⏱ 10 min · 🟢 Free

1. Paste the **Blob SAS URL** into a private browser window → the text *Quarterly report - Project 11* appears – no sign-in needed.
📸 `12 SAS Works In Browser.png` (blur the token in the address bar)
2. **Tamper test:** change one letter of the `sig=` value → Enter → **403** *AuthenticationFailed / Signature did not match*.
📸 `13 SAS Tampered 403.png`
3. **Permission test:** with the original URL, the token only allows **read** – nothing in it allows writing or listing. (Removing `report.txt` from the URL to list the container gives an error.)

## Part 12 – Revoke all user delegation keys · ⏱ 5 min · 🟢 Free

Open **Cloud Shell (Bash)** – *No storage account required* – and paste **only** this (use your account name):
```bash
az storage account revoke-delegation-keys -g rg-az104-project11 -n stp11hn4821
```
Wait **1–2 minutes**, then reload the **original, untampered** SAS URL → **403** *AuthenticationFailed*. Every user delegation SAS signed with the old keys is now dead – without touching the account keys.
📸 `14 SAS Revoked 403.png`

> **Exam points:** SAS types: **user delegation** (Entra ID, blob only, **max 7 days**, recommended), **service** and **account** SAS (signed with the **account key** – revoke by **rotating the key** or a **stored access policy**). Always use **HTTPS only**, **short expiry**, **least permissions**.

---

# 🟡 STAGE E – AZURE FILES + PRIVATE ENDPOINT (Parts 13–16) · ~25 min · ~$0.01/hour + ~$0.02/day

> ## 🟡 SMALL CHARGES START HERE
> The **private endpoint** (~$0.01/hour) and **private DNS zone** (~$0.02/day) bill from creation until the resource group is deleted.

## Part 13 – File share · ⏱ 5 min · 🟢 ~$0

Storage account → **Data storage → File shares → + File share**
- Name `share-p11` · Access tier **Transaction optimized** (or *Hot*) · Quota / provisioned size **5 GiB** if asked · Backup: **untick** *Enable backup* (Project 12 covers backup) → **Create**
- Open `share-p11` → **Upload** `report.txt`.
📸 `15 File Share.png`

## Part 14 – Private endpoint for Files · ⏱ 10 min (+2 min deploy) · 🟡 ~$0.01/hour

Storage account → **Security + networking → Networking → Private endpoint connections → + Private endpoint**

| Tab | Field | Enter |
|---|---|---|
| Basics | Name | `pe-stp11-file` · NIC name auto · Region **East US 2** |
| Resource | Target sub-resource | **file** |
| Virtual Network | Virtual network / Subnet | **vnet-p11 / snet-pe** · Dynamic IP |
| DNS | Integrate with private DNS zone | **Yes** → zone **privatelink.file.core.windows.net** (new) in rg-az104-project11 |
| Tags | | the 4 tags |

**Review + create → Create**.
📸 `16 Private Endpoint.png` (endpoint **Approved**, private IP e.g. **10.40.1.4**)

## Part 15 – Check private DNS · ⏱ 5 min · 🟡

**Private DNS zones → privatelink.file.core.windows.net**:
- **Record sets**: an **A** record `stp11hn4821` → **10.40.1.4** (added automatically by the endpoint's DNS zone group)
- **Virtual Network Links**: linked to **vnet-p11**
📸 `17 Private DNS Zone Record.png`

## Part 16 – Disable public network access · ⏱ 5 min · 🟡

1. Storage account → **Networking** → **Public network access: Disabled** → **Save**.
2. Open **File shares → share-p11** (or **Containers → documents**) in the portal → you now get an **access/authorization error** – the portal reaches data over the public endpoint, which is closed.
📸 `18 Public Access Disabled.png` · 📸 `19 Portal Data Access Blocked.png`
3. Cloud Shell → paste **only** this (your account name):
   ```bash
   nslookup stp11hn4821.file.core.windows.net
   ```
   From the internet it resolves to the **public** address (via `privatelink`) – but the account refuses public traffic now.

---

# 🔴 STAGE F – TEST VM INSIDE THE VNET (Parts 17–19) · ~30 min · ~$0.10/hour

> ## 🔴 CHARGES START HERE
> The VM bills ~$0.10/hour from **Create** until it's deleted in Part 19.

## Part 17 – Create vm-p11 · ⏱ 10 min (+3 min deploy) · 🔴

**Virtual machines → + Create → Azure virtual machine**

| Setting | Enter |
|---|---|
| Resource group / Name / Region | rg-az104-project11 · `vm-p11` · **East US 2** |
| Availability | No infrastructure redundancy required |
| Image / Size | **Ubuntu Server 24.04 LTS - x64 Gen2** · **Standard_D2s_v3** (fallback Standard_D2als_v6, zone 1 or 3) |
| Authentication | SSH public key · `azureuser` · **Use existing public key** → paste `cat ~/.ssh/id_rsa.pub` |
| Public inbound ports | **None** |
| Disks | **Standard SSD** · Delete with VM ✅ |
| Networking | **vnet-p11 / snet-vm** · Public IP **None** · NIC NSG **None** · Delete NIC with VM ✅ |
| Management | Auto-shutdown **On**, earlier than your bedtime, (UTC+01:00) Warsaw |
| Tags | the 4 tags |

**Review + create → Create** ← 💰
📸 `20 Test VM.png` (private IP **10.40.2.4**, no public IP)

## Part 18 – Private DNS and port 445 from inside the VNet · ⏱ 10 min · 🔴

**vm-p11 → Operations → Run command → RunShellScript** → paste **only** this (your account name) → **Run**:
```bash
H=stp11hn4821.file.core.windows.net
resolvectl query $H
timeout 5 bash -c "</dev/tcp/$H/445" && echo "SMB 445 reachable via private endpoint" || echo "445 blocked"
```
Expected:
- `stp11hn4821.file.core.windows.net` → **10.40.1.4** (via `stp11hn4821.privatelink.file.core.windows.net`)
- **SMB 445 reachable via private endpoint**

📸 `21 VM Resolves Private IP.png`

> The same name resolves to a **private IP inside the VNet** and a **public IP outside** – that's **split-horizon DNS** through the `privatelink` zone. Many home ISPs **block port 445** to the internet – private endpoints (or VPN/ExpressRoute) are how SMB shares are used safely.

## Part 19 – Delete the VM (charges stop) · ⏱ 5 min · 🔴 → 🟡

**Virtual machines → vm-p11 → Delete** → tick OS disk and NIC → Delete. Check **Disks** in the RG is empty.

> ## 🔴 VM CHARGES END HERE
> Only the private endpoint and DNS zone (cents) remain – Stage G removes them.

---

# 🟢 STAGE G – CLEAN UP (Part 20) · ~10 min + 5–10 min · $0

## Part 20 – Delete everything · ⏱ 10 min · 🟢

1. **Storage account → Access control (IAM) → Role assignments** → remove your **Storage Blob Data Contributor** assignment (it would go with the account anyway, but tidy habit).
2. **Resource groups → rg-az104-project11 → Delete resource group** → type the name → Delete (storage account, blobs incl. Archive, file share, private endpoint, DNS zone, VNet, NSG).
3. **NetworkWatcherRG** – leave it.
📸 `22 Clean Up.png`

> Deleting the Archive and Cool blobs before 180/30 days triggers a tiny **early-deletion charge** – fractions of a cent for KB-sized files.

---

## Screenshot checklist (`screenshots/00 gui/`)

| # | File | Stage |
|---|---|---|
| 00 | Resource Group Creation | 🟢 A |
| 01 | VNet And Subnets | 🟢 A |
| 02 | Storage Account Security Settings | 🟢 B |
| 03 | Container Private | 🟢 B |
| 04 | Blobs Uploaded | 🟢 B |
| 05 | Lifecycle Rule | 🟢 C |
| 06 | Lifecycle Rule Code View | 🟢 C |
| 07 | Access Tiers Hot Cool Archive | 🟢 C |
| 08 | Archive Blob Offline | 🟢 C |
| 09 | Rehydrate Options | 🟢 C |
| 10 | Storage Blob Data Role | 🟢 D |
| 11 | User Delegation SAS | 🟢 D |
| 12 | SAS Works In Browser | 🟢 D |
| 13 | SAS Tampered 403 | 🟢 D |
| 14 | SAS Revoked 403 | 🟢 D |
| 15 | File Share | 🟡 E |
| 16 | Private Endpoint | 🟡 E |
| 17 | Private DNS Zone Record | 🟡 E |
| 18 | Public Access Disabled | 🟡 E |
| 19 | Portal Data Access Blocked | 🟡 E |
| 20 | Test VM | 🔴 F |
| 21 | VM Resolves Private IP | 🔴 F |
| 22 | Clean Up | 🟢 G |
