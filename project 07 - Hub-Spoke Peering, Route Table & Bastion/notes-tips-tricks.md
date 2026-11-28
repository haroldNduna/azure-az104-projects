# Project 07 – AZ-104 Notes, Tips & Tricks: Peering, Routing & Bastion

## VNet peering

| Fact | Detail |
|---|---|
| What it does | Connects two VNets over the Microsoft backbone – private IPs, low latency, no gateway |
| **Regional vs global** | Same region = regional peering; different regions = **global peering**. Both supported |
| Across subscriptions / tenants | Supported (needs permissions on both sides) |
| **Address spaces** | **Must not overlap** |
| **Transitive?** | **No.** A↔B and B↔C does not connect A and C |
| Direction | Each direction is a separate peering object – the portal creates both at once |
| Status | Both sides must show **Connected**; sync status **Fully Synchronized** |
| Changing address space | Allowed on a peered VNet, then **sync** the peering |
| Moving a peered VNet | Not allowed – delete the peering first |
| Cost | Charged **per GB** in and out (more for global peering); no hourly charge |
| Classic VNets | The classic deployment model is retired – everything is Resource Manager |

### Peering settings

| Setting | Meaning | Typical hub-spoke value |
|---|---|---|
| **Allow virtual network access** | Traffic can flow between the VNets | ✅ both sides |
| **Allow forwarded traffic** | Accept traffic that didn't originate in the peered VNet (e.g. relayed by an NVA) | ✅ spokes (and hub) |
| **Allow gateway transit** | Let the peered VNet use **this** VNet's VPN/ExpressRoute gateway | ✅ on the **hub** |
| **Use remote gateways** | Use the **peer's** gateway instead of your own | ✅ on the **spokes** |

You can't use remote gateways if the VNet already has its own gateway.

## Making spokes talk to each other

| Option | How | Notes |
|---|---|---|
| Direct peering spoke↔spoke | Full mesh | Simple, but n×(n−1)/2 peerings; no central inspection |
| **NVA or Azure Firewall in the hub + UDRs** | Spokes route to the hub's IP | Central inspection and logging – the standard design |
| **Azure Virtual WAN** | Microsoft-managed hub | Transitive routing built in; scales to many branches |
| VPN gateway in the hub with gateway transit | Spokes use the hub gateway | For on-premises connectivity |

## Routing

### System routes (always present)

| Prefix | Next hop |
|---|---|
| Your VNet's address space | Virtual network |
| Peered VNet address spaces | VNet peering |
| **10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10** | **None** (drop) |
| 0.0.0.0/0 | Internet |

The **None** routes stop private traffic leaking to the internet – that's why spoke1 → spoke2 showed **Next hop: None** before the UDR.

### User-defined routes (route tables)

- A route table does nothing until it's **associated with a subnet**.
- One route table → many subnets; each subnet → **one** route table.
- Must be in the **same region and subscription** as the subnets.
- **Next hop types:** Virtual appliance (needs an IP), Virtual network gateway, Virtual network, Internet, None.
- **Route selection:** **longest prefix match** first; if equal, **UDR > BGP > system**.
- `0.0.0.0/0 → Virtual appliance` = **forced tunnelling** through a firewall.
- **Propagate gateway routes** (BGP) can be turned off per route table.

### Making a VM a router (NVA)

Both are needed:
1. **Azure:** NIC → IP configurations → **Enable IP forwarding**.
2. **Guest OS:** Linux `net.ipv4.ip_forward = 1`; Windows Routing and Remote Access / `IPEnableRouter`.

Without the Azure setting, the NIC drops packets not addressed to it (Test 7).

### Troubleshooting tools

| Tool | Answers |
|---|---|
| **Effective routes** (NIC) | Every route applied to this NIC and which is active |
| **Next hop** (Network Watcher) | Where will a packet from A to B go – type, IP and route table |
| IP flow verify | Is it allowed by NSGs? |
| Connection troubleshoot | End-to-end reachability |
| `ping -t 1` / `tracepath` | Which router is the first hop |

## Azure Bastion

| | Developer | **Basic** | Standard | Premium |
|---|---|---|---|---|
| Cost | Free | Hourly | Hourly | Hourly |
| **VMs in peered VNets** | ❌ | ✅ | ✅ | ✅ |
| Needs AzureBastionSubnet / public IP | No / No | Yes / Yes | Yes / Yes | Yes / Yes (or private-only) |
| Concurrent sessions | 1 VM at a time | Limited | Scale units | Scale units |
| Native client (az CLI / RDP client) | ❌ | ❌ | ✅ | ✅ |
| Shareable link, IP-based connection, custom port | ❌ | ❌ | ✅ | ✅ |
| Session recording, private-only | ❌ | ❌ | ❌ | ✅ |

- Subnet name **`AzureBastionSubnet`**, minimum **/26**.
- The public IP must be **Standard, static**, and in the **same zone configuration** as Bastion (zonal vs zone-redundant must match).
- VMs need **no public IP**; the NSG on the VM subnet must allow 22/3389 **from the Bastion subnet**.
- An NSG on `AzureBastionSubnet` is optional but, if used, needs Bastion's required rules (443 from Internet and GatewayManager, outbound to the VNet on 22/3389 and to AzureCloud on 443).
- Bastion in the **hub** can reach VMs in **peered spokes** (Basic or higher).
- Deleting Bastion can take a long time – it bills while it exists.

## Bastion vs alternatives

| Option | Security |
|---|---|
| Public IP + open RDP/SSH | ❌ Exposed to the internet |
| Inbound NAT rule on a load balancer | ⚠️ Exposed port, restrict by source IP |
| **Just-in-time (JIT) VM access** (Defender for Cloud) | Opens the port only on request, for a limited time, from one IP |
| Jump box VM | Another server to patch and secure |
| **Azure Bastion** | ✅ No exposed ports, TLS via the portal, Entra ID sign-in with MFA |

## CLI vs PowerShell cheat sheet

| Task | Azure CLI | PowerShell |
|---|---|---|
| Create peering | `az network vnet peering create --allow-forwarded-traffic` | `Add-AzVirtualNetworkPeering -AllowForwardedTraffic` |
| List peerings | `az network vnet peering list` | `Get-AzVirtualNetworkPeering` |
| Sync peering | `az network vnet peering sync` | `Sync-AzVirtualNetworkPeering` |
| Route table | `az network route-table create` | `New-AzRouteTable` |
| Route | `az network route-table route create --next-hop-type VirtualAppliance` | `New-AzRouteConfig` / `Add-AzRouteConfig` |
| Attach to subnet | `az network vnet subnet update --route-table` | `Set-AzVirtualNetworkSubnetConfig -RouteTable` + `Set-AzVirtualNetwork` |
| IP forwarding | `az network nic update --ip-forwarding true` | `$nic.EnableIPForwarding = $true; Set-AzNetworkInterface` |
| Effective routes | `az network nic show-effective-route-table` | `Get-AzEffectiveRouteTable` |
| Next hop | `az network watcher show-next-hop` | `Get-AzNetworkWatcherNextHop` |
| Bastion | `az network bastion create --sku Basic` | `New-AzBastion -Sku Basic` |

## Exam traps

| Trap | Truth |
|---|---|
| "Spoke1 and spoke2 are both peered to the hub, so they can talk" | **No** – peering isn't transitive |
| "Route table created, but traffic unchanged" | It isn't **associated** with the subnet |
| "UDR to an NVA, traffic dropped" | Enable **IP forwarding** on the NIC **and** in the OS; allow forwarded traffic on the peering |
| "Peer two VNets with 10.0.0.0/16 each" | Not possible – overlapping address spaces |
| "Spokes should use the hub's VPN gateway" | Hub: **allow gateway transit**; spokes: **use remote gateways** |
| "Reach VMs in a peered VNet with Bastion Developer" | Not supported – use **Basic** or higher |
| "Bastion subnet called BastionSubnet, /27" | Must be **AzureBastionSubnet**, **/26** or larger |
| "Move a peered VNet to another resource group" | Remove the peering first |
| "Next hop: None" | A system route is dropping it – no peering/UDR covers that destination |
