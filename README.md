# Azure AZ-104 Projects – Security+ Aligned

##  Purpose

This repository contains **modular hands-on projects** for the **Microsoft Azure Administrator (AZ-104)** certification exam. Each project is designed to be self-contained, progressively challenging, and aligned with **CompTIA Security+ (SY0-701)** principles to demonstrate security-conscious cloud administration.

---

##  Why This Portfolio Is Different

| Aspect | What It Shows Recruiters |
|--------|--------------------------|
| **Azure Proficiency** | Hands-on experience with core AZ-104 services |
| **Infrastructure as Code** | Bicep and ARM template skills (modern cloud practices) |
| **Security Awareness** | Security+ concepts applied in Azure (least privilege, defense-in-depth, governance) |
| **Version Control** | Professional Git practices with proper documentation |
| **Cost Awareness** | Each project includes a `cleanup.sh` teardown script |
| **Portal + Code** | Each project is built in the Azure Portal first, then automated with CLI, PowerShell and Bicep |

---

##  Project Index

Projects are numbered in the order they are built. From Project 04 onwards they follow the study schedule below, grouped by AZ-104 exam domain. Planned projects get a link once their folder exists.

| # | Project | Difficulty | AZ-104 Domain | Security+ Domains | Status |
|---|---------|------------|---------------|-------------------|--------|
| 01 | [Resource Groups & Tags](./project%2001%20-%20Resource%20Groups%20and%20Tags/) | ⭐ | Manage subscriptions & resources | 3.0, 5.0 | ✅ Complete |
| 02 | [Azure Storage Account](./project%2002%20-%20Storage%20Account/) | ⭐⭐ | Manage storage | 2.0, 4.0, 5.0 | ✅ Complete |
| 03 | [Virtual Network & Subnets](./project%2003%20-%20Virtual%20Network%20%28VNet%29%20with%20Subnets/) | ⭐⭐ | Manage networking | 2.0 | ✅ Complete |
| 04 | [Network Security Groups](./project%2004%20-%20Network%20Security%20Groups/) | ⭐⭐⭐ | Implement and manage virtual networking | 2.0, 3.0 | ✅ Complete |
| 05 | [Virtual Machines, ASGs & Extensions](./project%2005%20-%20Virtual%20Machines%2C%20ASGs%20%26%20Extensions/) | ⭐⭐⭐ | Deploy and manage compute resources | 2.0, 4.0 | ✅ Complete |
| 06 | [Standard Load Balancer with Two VMs](./project%2006%20-%20Standard%20Load%20Balancer%20with%20Two%20VMs/) | ⭐⭐⭐⭐ | Implement and manage virtual networking | 3.0 | ✅ Complete |
| 07 | [Hub-Spoke Peering, Route Table & Bastion](./project%2007%20-%20Hub-Spoke%20Peering%2C%20Route%20Table%20%26%20Bastion/) | ⭐⭐⭐⭐ | Implement and manage virtual networking | 2.0, 3.0 | ✅ Complete |
| 08 | [Azure DNS (Private & Public Zones)](./project%2008%20-%20Azure%20DNS%20%28Private%20%26%20Public%20Zones%29/) | ⭐⭐⭐⭐ | Implement and manage virtual networking | 3.0, 4.0 | ✅ Complete |
| 09 | [Identity & Governance](./project%2009%20-%20Identity%20%26%20Governance/) | ⭐⭐⭐⭐⭐ | Manage Azure identities and governance | 4.0, 5.0 | ✅ Complete |
| 10 | [Scale Sets, App Service & Container Apps](./project%2010%20-%20Scale%20Sets%2C%20App%20Service%20%26%20Container%20Apps/) | ⭐⭐⭐⭐ | Deploy and manage compute resources | 3.0 | ✅ Complete |
| 11 | [Storage Security](./project%2011%20-%20Storage%20Security/) | ⭐⭐⭐ | Implement and manage storage | 1.0, 3.0, 4.0 | ✅ Complete |
| 12 | [VM Backup & Restore](./project%2012%20-%20VM%20Backup%20%26%20Restore/) | ⭐⭐⭐⭐ | Monitor and maintain Azure resources | 3.0, 4.0 | ✅ Complete |
| 13 | Azure Monitor & Log Analytics | ⭐⭐⭐⭐⭐ | Monitor and maintain Azure resources | 4.0 | ⏳ Planned |
| 14 | [Application Gateway with WAF](./project%2014%20-%20Application%20Gateway%20with%20WAF/) | ⭐⭐⭐⭐⭐ | Implement and manage virtual networking | 3.0, 4.0 | ✅ Complete |
| 15 | Capstone: Secure Web App on Hub-Spoke | ⭐⭐⭐⭐⭐ | All domains | 2.0, 3.0, 4.0, 5.0 | ⏳ Planned |

### What Each Project Covers (04 onwards)

| # | Project | Hands-on scope | Key Security+ concepts |
|---|---------|----------------|------------------------|
| 04 | **Network Security Groups** | One NSG per tier (web, app, data); priority-based allow/deny rules; overriding the default `AllowVnetInBound` rule; service tags; outbound deny on the data tier; rules verified with a live test VM, **IP flow verify** and **effective security rules** | Segmentation, ACLs, implicit deny, least privilege, stateful filtering, defense in depth |
| 05 | **Virtual Machines, ASGs & Extensions** | Linux/Windows VM with managed disks and no public IP; **Application Security Groups** in NSG rules; NIC-level vs subnet-level NSGs; **VM extensions** (Custom Script) | Host hardening, secure baselines, encryption at rest, attack surface reduction |
| 06 | **Standard Load Balancer with Two VMs** | Standard SKU public load balancer; backend pool of two small VMs; health probe; load-balancing rule; outbound rule | Availability (CIA triad), redundancy, secure by default (Standard LB is closed until allowed) |
| 07 | **Hub-Spoke Peering, Route Table & Bastion** | Hub VNet and two spoke VNets; hub-spoke peering and why peering is **not transitive**; **route table (UDR)** to steer spoke traffic via the hub; **Azure Bastion** in the hub for VMs in both spokes | Network architecture, segmentation, secure remote access, no exposed RDP/SSH |
| 08 | **Azure DNS (Private & Public Zones)** | Public zone records (A, CNAME, TXT) queried through Azure's name servers, and why an undelegated domain gets NXDOMAIN; private zone linked to the hub and spokes with **auto-registration** (hub, spoke1) and resolution only (spoke2); before/after test proving **peering ≠ name resolution**; manual CNAME and A records; auto-registered records removed with the VM | Name resolution integrity, internal vs external zones, DNS as a security control |
| 09 | **Identity & Governance** | Entra ID users and groups (assigned and dynamic); **custom RBAC role**; **management groups**; **Azure Policy** (deny and audit); **resource locks**; **budget** with alerts | Identity and access management, least privilege, governance, policy enforcement, cost control |
| 10 | **Scale Sets, App Service & Container Apps** | **VM Scale Set with autoscale** rules; Bicep deployment; **App Service with a deployment slot** and slot swap; **Container App** | Availability and elasticity, change management (staging slots), secure deployment |
| 11 | **Storage Security** | **Lifecycle management** rules (Hot → Cool → Archive); **user delegation SAS**; Azure Files; **private endpoint** with private DNS | Data protection, encryption in transit, least-privilege access tokens, data lifecycle |
| 12 | **VM Backup & Restore** | Recovery Services vault (LRS set before protecting); **Enhanced policy** for a Trusted Launch VM; on-demand backup; **file-level restore** with the recovery script and **full VM restore** to a new VM, both proved with **SHA-256** hashes; **soft delete, undelete and Always-on**; Site Recovery concepts | Availability, RPO/RTO, integrity, business continuity, ransomware resilience |
| 13 | **Azure Monitor & Log Analytics** | Log Analytics workspace; **diagnostic settings**; metric and log **alerts** with action groups; **saved KQL queries**; Activity Log auditing; IP flow verify | Monitoring, auditing, log aggregation, incident detection and response |
| 14 | **Application Gateway with WAF** | **Application Gateway WAF_v2** (Layer 7) with autoscaling and zone redundancy; **path-based routing** (`/images/*` and `/api/*` to different VMs); **WAF policy** with managed rules and a **custom rule** (User-Agent); SQL injection and XSS blocked with 403; **Detection vs Prevention** compared. Built last and deleted first, because App Gateway is the most expensive service in the series. | Web application security, injection attacks, IDS vs IPS, defense in depth, least privilege |
| 15 | **Capstone: Secure Web App on Hub-Spoke** | End-to-end build: a web app behind a load balancer on the hub-spoke network, with NSGs/ASGs, Bastion, private DNS, monitoring and backup. README with diagram and design choices. | All of the above, combined in one secure architecture |


---

##  Security+ (SY0-701) Domain Reference

| Domain | Name |
|--------|------|
| 1.0 | General Security Concepts |
| 2.0 | Threats, Vulnerabilities, and Mitigations |
| 3.0 | Security Architecture |
| 4.0 | Security Operations |
| 5.0 | Security Program Management and Oversight |

---

##  Project Folder Structure

Every project folder follows the same layout:

| File | Purpose |
|------|---------|
| `README.md` | Overview, architecture, Security+ alignment, deployment steps, screenshots, key takeaways |
| `deploy.sh` | Azure CLI (Bash) deployment – primary method |
| `deploy.ps1` | Azure PowerShell deployment – reference |
| `main.bicep` | Bicep template |
| `azuredeploy.json` | ARM template (compiled from Bicep) |
| `parameters.json` | Deployment parameters |
| `cleanup.sh` | Teardown script with typed confirmation |
| `notes-tips-tricks.md` | AZ-104 exam notes and traps |
| `architecture-diagram.png` | Architecture diagram |
| `screenshots/` | Portal and terminal evidence |

---

##  Technologies Used

| Technology | Purpose |
|------------|---------|
| **Azure Portal** | Visual management and verification |
| **Azure CLI (Bash)** | Primary deployment method (exam-relevant) |
| **Azure PowerShell** | Alternative deployment method  |
| **Bicep** | Primary Infrastructure as Code |
| **ARM Templates (JSON)** | Reference Infrastructure as Code |
| **Git / GitHub** | Version control and portfolio hosting |
| **Draw.io** | Architecture diagram creation |

---

##  Getting Started

### Prerequisites

- Azure subscription
- Azure CLI installed
- Git installed locally
- GitHub account

### Cost Management

Every project ends with a `cleanup.sh` script that deletes its resource group. Run it as soon as you have taken your screenshots. Removing unused resources avoids charges and reduces the attack surface: no orphaned, unmonitored resources are left behind.
