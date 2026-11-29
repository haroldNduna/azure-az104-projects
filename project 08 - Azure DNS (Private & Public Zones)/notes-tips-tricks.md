# Project 08 – AZ-104 Notes, Tips & Tricks: Azure DNS (Private & Public Zones)

## Name resolution options in Azure

| | **Azure-provided DNS** | **Private DNS zone** | **Custom DNS servers** | **DNS Private Resolver** |
|---|---|---|---|---|
| What it is | Default resolver at **168.63.129.16** | Your own internal zone, answered by Azure DNS | Your DNS VMs / domain controllers set on the VNet | Managed inbound/outbound DNS endpoints |
| Names | `vm.internal.cloudapp.net` | Your name (`az104.internal`) | Anything | Forwarding to/from on-premises |
| Across VNets | ❌ same VNet only | ✅ every **linked** VNet | ✅ | ✅ |
| On-premises | ❌ | ❌ on its own | ✅ | ✅ **inbound** (on-prem → Azure), **outbound** + ruleset (Azure → on-prem) |
| Auto-registration | Hostnames in the VNet | ✅ with a registration link | ❌ | – |

**Exam shortcut:** *"VMs in different VNets resolve each other by custom names"* → **private DNS zone + links**. *"On-premises must resolve Azure private names, no VMs to manage"* → **DNS Private Resolver inbound endpoint**.

## Public DNS zones

| Fact | Detail |
|---|---|
| What it is | Azure hosts the **authoritative** records for a domain. Azure DNS **doesn't sell domains** – buy them at a registrar (or App Service Domains) |
| Owning the domain | **Not required** to create the zone – it just isn't reachable publicly until delegated |
| **Delegation** | Copy the zone's **4 name servers** (`ns1-0X.azure-dns.com/.net/.org/.info`) into the **NS records at the registrar** |
| Child zone | Create `sub.contoso.com` as its own zone, then add an **NS record set `sub`** in the parent with the child's name servers |
| Default records | **SOA** and **NS** at the apex (`@`), created automatically, can't be deleted |
| Same zone name | Allowed in **different RGs or subscriptions** – each gets **different name servers**. Not twice in the same RG |
| Record set | All records with the **same name + type** share **one TTL** (e.g. two A records for `www`) |
| Cost | Per zone per month (charged per day) + per million queries |

### Record types

| Type | Use | This project |
|---|---|---|
| **A** / **AAAA** | Name → IPv4 / IPv6 | `www` → 203.0.113.10 |
| **CNAME** | Name → another name | `app` → `www.<zone>` |
| **TXT** | Free text – domain verification, SPF | `@` → `az104-project08-verification` |
| **MX** | Mail servers (with priority) | – |
| **NS** / **SOA** | Delegation / zone authority | Created by Azure |
| **SRV** | Service + port (e.g. SIP, LDAP) | – |
| **PTR** | IP → name (reverse zone `in-addr.arpa`) | – |
| **CAA** | Which certificate authorities may issue certificates | – |

### CNAME vs alias record

| | **CNAME** | **Alias record** |
|---|---|---|
| At the apex (`contoso.com`) | ❌ not allowed | ✅ |
| Points to | Any name | An **Azure resource**: public IP, **Traffic Manager**, **Front Door**, CDN |
| If the resource's IP changes | Manual update | **Updates automatically** – no dangling record |
| Records per set | **One** | – |

## Private DNS zones

| Fact | Detail |
|---|---|
| Visibility | Resolves **only inside linked VNets**, via **168.63.129.16** |
| **Global** | Link VNets in **any region** (and other subscriptions with permission) |
| **Virtual network link** | Required for a VNet to resolve the zone. **Peering does NOT share zones** |
| **Auto-registration** | Link option: VMs get **A records automatically** (hostname → primary private IP); records **deleted with the VM** |
| One registration zone | A VNet can have **only ONE** registration-enabled zone link, but many resolution-only links |
| Auto-registered records | **Managed by Azure** – can't be edited or deleted by hand. Add manual records alongside |
| Private endpoints | **Don't** auto-register – they use `privatelink.*` zones (e.g. `privatelink.blob.core.windows.net`) through a **DNS zone group** (Project 11) |
| Names | Use a name you control or `.internal`. Avoid `.local` (mDNS). Single-label names aren't allowed |
| **Split-horizon** | Same name as a public zone and a private zone: inside a linked VNet the **private** answer wins |
| Reverse lookup | PTR records need a reverse zone (`1.0.10.in-addr.arpa`) |

> ⚠️ **Lesson from this project:** peering and DNS are **separate**. Spoke1 was peered with the hub and could **ping 10.0.1.4**, but `vm-hub.az104.internal` **didn't resolve** until vnet-spoke1 was **linked** to the zone.

## Custom DNS servers on a VNet

| Fact | Detail |
|---|---|
| Where | VNet → **DNS servers** → Custom (or per NIC – NIC setting wins) |
| Change takes effect | After the VM **restarts** (or renews its DHCP lease) |
| Forwarding | Custom servers should forward unknown names to **168.63.129.16** so Azure names and private zones still work |
| 168.63.129.16 | Also used for DHCP, health probes and the VM agent – **never block it** in the OS firewall |

## Testing and troubleshooting

| Tool | Use |
|---|---|
| `nslookup name server` / `dig @server name` | Ask a **specific** name server, e.g. Azure's NS before delegation |
| `resolvectl query name` (Ubuntu) | Ask the VM's own resolver (Azure DNS) |
| **Run command** | Run scripts inside a VM through the Azure control plane – no SSH, no public IP |
| `record-set list` → `isAutoRegistered` | Shows which records Azure manages |
| `link vnet list` → `registrationEnabled` | Shows which VNets are linked and how |
| **Next hop** / effective routes | If a name **resolves but traffic fails**, it's routing or an NSG, not DNS |

## CLI vs PowerShell cheat sheet

| Task | Azure CLI | PowerShell |
|---|---|---|
| Public zone | `az network dns zone create` | `New-AzDnsZone` |
| Public record | `az network dns record-set a add-record` / `cname set-record` / `txt add-record` | `New-AzDnsRecordSet -DnsRecords (New-AzDnsRecordConfig ...)` |
| Name servers | `az network dns zone show --query nameServers` | `(Get-AzDnsZone).NameServers` |
| Private zone | `az network private-dns zone create` | `New-AzPrivateDnsZone` |
| VNet link | `az network private-dns link vnet create --registration-enabled true` | `New-AzPrivateDnsVirtualNetworkLink -EnableRegistration` |
| Private record | `az network private-dns record-set a add-record` | `New-AzPrivateDnsRecordSet -PrivateDnsRecords (New-AzPrivateDnsRecordConfig ...)` |
| List records | `az network private-dns record-set list` | `Get-AzPrivateDnsRecordSet` |
| Run inside a VM | `az vm run-command invoke --command-id RunShellScript` | `Invoke-AzVMRunCommand -CommandId RunShellScript` |

## Exam traps

| Trap | Truth |
|---|---|
| "VNet2 is peered with VNet1, so it can resolve VNet1's private zone" | No – VNet2 needs its **own virtual network link** |
| "Enable auto-registration for VNet1 in a second private zone" | Not possible – **one** registration zone per VNet; link it for resolution only |
| "Point `contoso.com` (apex) to an Azure public IP with a CNAME" | CNAME isn't allowed at the apex – use an **alias record** |
| "The zone answers from `ns1-01.azure-dns.com` but not from the internet" | **Delegation** missing – update the NS records at the registrar |
| "Edit the auto-registered record for vm1" | Not allowed – it's **managed by Azure** |
| "Delete the VM – its manual A record goes too" | Only **auto-registered** records are removed; manual ones are left **dangling** |
| "Changed the VNet's DNS servers – VMs still use the old ones" | **Restart** the VMs (or renew DHCP) |
| "Private zones are regional" | They're **global** – link VNets in any region |
| "Private endpoints auto-register in my private zone" | They use **privatelink.*** zones through a DNS zone group |
| "Azure DNS can register my domain" | No – it **hosts** zones; buy the domain from a registrar |
