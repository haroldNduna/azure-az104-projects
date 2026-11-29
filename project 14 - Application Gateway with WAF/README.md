# Project 14 – Application Gateway with WAF (Security+ Aligned)

## Overview

This project puts two private web servers behind an **Azure Application Gateway (WAF_v2)**, a **Layer 7** load balancer, and proves two things with real traffic:

1. **Path-based routing:** `/images/*` goes to one server and `/api/*` to another, chosen by the **URL**. The Layer 4 Standard Load Balancer from Project 06 can't do this.
2. **The Web Application Firewall blocks attacks before they reach the servers.** SQL injection, cross-site scripting and a "bad bot" (blocked by my own custom rule) all get **403 Forbidden**. Switching to **Detection** mode lets the same attacks through, which shows the difference between an IDS and an IPS.

```
Internet ──▶ pip-appgw ──▶ agw-p14 (Application Gateway WAF_v2, zones 1-2-3, autoscale 0-2)
                             │  WAF policy wafp-p14: Prevention · DRS 2.1 · custom rule BlockBadBot
                             │
                             ├── /images/*      ──▶ pool-images ──▶ vm-images 10.14.1.4
                             ├── /api/*         ──▶ pool-api    ──▶ vm-api    10.14.1.5
                             └── anything else  ──▶ pool-images (default)

vnet-p14 10.14.0.0/16
├── snet-appgw 10.14.0.0/24   dedicated to the gateway
└── snet-web   10.14.1.0/24   private subnet · nsg-web: HTTP only from snet-appgw
```

## Project Objectives

- Build a **dedicated subnet** for the Application Gateway and a **private** subnet for the web servers
- Lock the web servers down with an NSG that only accepts HTTP **from the gateway's subnet**
- Create a **regional WAF policy** in **Prevention** mode with the Microsoft managed rule set
- Write a **custom WAF rule** that blocks a client by its **User-Agent** header
- Deploy **Application Gateway WAF_v2** with autoscaling and zone redundancy
- Configure a **listener**, **backend pools**, **backend settings** and a **path-based routing rule**
- Prove routing, check **backend health**, and test the WAF with SQL injection, XSS and the custom rule
- Compare **Detection** and **Prevention** modes
- Build it in the Azure Portal, then with Azure CLI, Bicep/ARM and PowerShell

## How It Works – The Office Building Analogy

| Azure | Office building |
|---|---|
| Application Gateway | A **receptionist who reads each visitor's request**: *"images enquiries to the Images team, API enquiries to the API team"* |
| Project 06 Load Balancer (for comparison) | A receptionist who sends each visitor to **any free desk** without asking what they want |
| Listener | The **front door and reception desk**, listening on one entrance (port 80) |
| Path-based rule | The **directory board** that maps each enquiry type to a team |
| Backend pools | The **teams** (Images team, API team) |
| Health probe | The receptionist **phoning each team** every 30 seconds to check someone is there |
| WAF | A **security guard who searches every bag** at the door and turns away anyone carrying something dangerous |
| Managed rules | The guard's **official list of banned items** (SQL injection, scripts) |
| Custom rule | **My own instruction** to the guard: *"don't let anyone in who calls themselves BadBot"* |
| Detection mode | The guard **writes down** suspicious visitors but lets them in (IDS) |
| Prevention mode | The guard **stops them at the door** (IPS) |
| nsg-web | The team offices only accept visitors **escorted from reception** |

## Architecture

![Architecture diagram](architecture-diagram.png)

| Component | Name | Details |
|---|---|---|
| Region | East US 2 | |
| Resource group | `rg-az104-project14` | Tagged: Environment, CostCenter, Owner, Project |
| VNet | `vnet-p14` | 10.14.0.0/16 |
| Gateway subnet | `snet-appgw` | 10.14.0.0/24, **dedicated** to the gateway, no NSG |
| Web subnet | `snet-web` | 10.14.1.0/24, **private** (no default outbound access), `nsg-web` |
| Web servers | `vm-images`, `vm-api` | 10.14.1.4, 10.14.1.5 · Ubuntu 24.04 · **no public IPs** · cloud-init web server on port 80 |
| WAF policy | `wafp-p14` | Regional, **Prevention**, Microsoft DRS 2.1, custom rule **BlockBadBot** |
| Public IP | `pip-appgw` | Standard, static, zones 1-2-3 |
| Application Gateway | `agw-p14` | **WAF_v2**, autoscale **0–2**, zones 1-2-3 |

### Application Gateway configuration

| Component | Portal / Bicep name | CLI name | Setting |
|---|---|---|---|
| Listener | `listener-http` | `appGatewayHttpListener` | Public IP, HTTP, port 80, Basic |
| Routing rule | `rule-http` | `rule1` (+ path map `pathmap-p14`) | **Path-based**, priority 100 |
| Path `/images/*` | `target-images` | `images` | → pool-images / vm-images |
| Path `/api/*` | `target-api` | `api` | → pool-api / vm-api |
| Default target | – | – | → pool-images / vm-images |
| Backend pools | `pool-images`, `pool-api` | `appGatewayBackendPool`, `pool-api` | 10.14.1.4, 10.14.1.5 |
| Backend settings | `bs-http` | `appGatewayBackendHttpSettings` | HTTP 80, no cookie affinity, 20 s timeout |

The CLI's `application-gateway create` uses its own default names. Renaming them would mean extra gateway updates (1–3 minutes each, billed), so the script keeps them.

### WAF policy

| Setting | Value |
|---|---|
| Policy for | Regional WAF (Application Gateway) |
| Mode | **Prevention** (Detection tested and reverted) |
| Managed rules | Microsoft Default Rule Set 2.1 |
| Request body inspection | On |

**Custom rule BlockBadBot**

| Priority | Type | Match variable | Operator | Transform | Value | Action |
|---|---|---|---|---|---|---|
| 10 | Match | RequestHeaders → `User-Agent` | Contains | **Lowercase** | **`badbot`** | **Block (Deny)** |

### NSG rules – nsg-web

| Priority | Name | Source | Port | Action | Why |
|---|---|---|---|---|---|
| 100 | Allow-HTTP-From-AppGw | 10.14.0.0/24 | TCP 80 | Allow | Only the gateway (and its health probes) can reach the web servers |
| 4000 | Deny-VNet-Inbound | VirtualNetwork | Any | **Deny** | Overrides the default AllowVnetInBound, so nothing else internal gets in |

## Security+ Alignment

| Security+ concept | How this project demonstrates it |
|---|---|
| **Web application firewall** | WAF_v2 inspects every HTTP request and blocks OWASP Top 10 attacks |
| **Injection attacks (SQLi, XSS)** | Real SQL injection and XSS payloads blocked with 403 Forbidden |
| **IDS vs IPS** | Detection mode = IDS (log only); Prevention mode = IPS (block) |
| **Defense in depth** | WAF at the edge → NSG on the subnet → private subnet with no public IPs |
| **Least privilege** | Web servers accept HTTP **only** from the gateway subnet |
| **Attack surface reduction** | One public entry point (the gateway); no public IPs or open management ports on the VMs |
| **Segmentation** | The gateway and web servers are in separate subnets with different controls |
| **Availability (CIA triad)** | Zone-redundant gateway, autoscaling, health probes remove failed backends |
| **Signature-based detection** | Managed rule sets are signatures for known attack patterns |
| **Allow/deny lists** | Custom rule = a deny list based on the User-Agent header |
| **Change management** | Tune in Detection first, then enforce in Prevention, to avoid blocking real users |
| **Asset management** | Every resource tagged with Environment, CostCenter, Owner, Project |

## Tools Used

| Tool | Purpose |
|---|---|
| Azure Portal | Manual build and tests |
| Azure CLI (Bash) | `deploy.sh`, `test-waf.sh`, `cleanup.sh` |
| Bicep / ARM | `main.bicep`, `azuredeploy.json` |
| Azure PowerShell | `deploy.ps1` (reference) |
| cloud-init | Starts a small Python web server on each VM (no internet needed) |
| Run command | Checks the web servers without SSH |
| curl | Sends normal and malicious requests and prints the HTTP status codes |
| Browser DevTools | Changes the User-Agent to test the custom rule |
| draw.io | Architecture diagram |

## Repository Contents

| File | Description |
|---|---|
| `deploy.sh` | Azure CLI build with verification output |
| `test-waf.sh` | Tests 1–11: backend health, path routing, WAF tests, Detection vs Prevention; saves `test-results.txt` with the public IP masked |
| `cleanup.sh` | Deletes `rg-az104-project14` (leaves `NetworkWatcherRG` alone) |
| `main.bicep` / `azuredeploy.json` | Bicep and compiled ARM template |
| `parameters.json` | Parameters (SSH public key passed at deploy time) |
| `deploy.ps1` | Azure PowerShell equivalent |
| `scripts/cloud-init-web.yaml` | Web server on port 80 with Home, Images and API pages that show the VM's name |
| `notes-tips-tricks.md` | AZ-104 exam notes on Application Gateway and WAF |
| `architecture-diagram.drawio` / `.png` | Architecture diagram |
| `screenshots/00 gui/` | Portal build and test evidence |
| `screenshots/01 cli/` | CLI build and test evidence |

## Deployment Instructions

### Prerequisites

- Azure subscription, logged in: `az login --tenant <tenant-id>`
- Azure CLI, Git and curl (Ubuntu or Cloud Shell)
- Quota for 2 × 2-vCPU VMs (`az vm list-usage --location eastus2 -o table`)

### Cost

| Item | Approx. cost |
|---|---|
| NSG, VNet, WAF policy | **Free** (a WAF policy costs nothing until it's attached to a gateway) |
| 2 × Standard_D2s_v3 | ~$0.10/hour each |
| **Application Gateway WAF_v2** | **~$0.45/hour fixed + capacity units**, from the moment it exists, even with 0 minimum instances |
| Public IP (Standard) | ~$0.005/hour |
| **Total** | **~$0.65/hour**. The whole lab costs about $1.50–2 if everything is deleted straight after testing |

This is the most expensive service in the series, so the gateway is created last and deleted first.

### Method 1: Azure Portal

1. **Free:** resource group, `nsg-web`, `vnet-p14` with both subnets, WAF policy `wafp-p14` with the BlockBadBot custom rule.
2. **Charged from here:** `vm-images` (created first so it gets 10.14.1.4), then `vm-api`, both with the cloud-init file as custom data. Check each web server with Run command.
3. **Biggest charge:** Application Gateway WAF_v2 with `pip-appgw`, two backend pools, `listener-http`, `bs-http` and the path-based rule `rule-http`.
4. Tests: backend health, the three URLs, then curl and browser WAF tests.
5. Detection mode → attacks get through → back to Prevention.
6. Delete the resource group.

### Method 2: Azure CLI (Bash) – Primary

```bash
chmod +x *.sh
./deploy.sh      # ~25-35 minutes - the gateway takes the longest
./test-waf.sh    # ~10 minutes - Tests 1-11, saves test-results.txt
./cleanup.sh     # straight away
```

Key commands:

```bash
# WAF policy: Prevention mode + custom rule (lowercase value because of the Lowercase transform)
az network application-gateway waf-policy create -g rg-az104-project14 -n wafp-p14 \
  --type Microsoft_DefaultRuleSet --version 2.1
az network application-gateway waf-policy policy-setting update -g rg-az104-project14 \
  --policy-name wafp-p14 --mode Prevention --state Enabled

# Zone-redundant public IP and the gateway
az network public-ip create -g rg-az104-project14 -n pip-appgw --sku Standard \
  --allocation-method Static --zone 1 2 3
az network application-gateway create -g rg-az104-project14 -n agw-p14 \
  --sku WAF_v2 --min-capacity 0 --max-capacity 2 --zones 1 2 3 \
  --vnet-name vnet-p14 --subnet snet-appgw --public-ip-address pip-appgw \
  --waf-policy wafp-p14 --servers 10.14.1.4 --priority 100

# Path-based routing
az network application-gateway address-pool create -g rg-az104-project14 \
  --gateway-name agw-p14 -n pool-api --servers 10.14.1.5
az network application-gateway url-path-map create -g rg-az104-project14 --gateway-name agw-p14 \
  -n pathmap-p14 --rule-name images --paths "/images/*" \
  --address-pool appGatewayBackendPool --http-settings appGatewayBackendHttpSettings \
  --default-address-pool appGatewayBackendPool --default-http-settings appGatewayBackendHttpSettings
az network application-gateway url-path-map rule create -g rg-az104-project14 --gateway-name agw-p14 \
  --path-map-name pathmap-p14 -n api --paths "/api/*" \
  --address-pool pool-api --http-settings appGatewayBackendHttpSettings
az network application-gateway rule update -g rg-az104-project14 --gateway-name agw-p14 \
  -n rule1 --rule-type PathBasedRouting --url-path-map pathmap-p14

# Is the gateway able to reach the servers?
az network application-gateway show-backend-health -g rg-az104-project14 -n agw-p14

# WAF tests: print only the HTTP status code
curl -s -o /dev/null -w "%{http_code}\n" "http://<AGW-IP>/api/?id=1%27%20OR%20%271%27%3D%271"   # 403
curl -s -o /dev/null -w "%{http_code}\n" -A "BadBot" "http://<AGW-IP>/"                          # 403
curl -s -o /dev/null -w "%{http_code}\n" -A "GoodBrowser" "http://<AGW-IP>/"                     # 200
```

### Method 3: Bicep / ARM

```bash
az group create --name rg-az104-project14 --location eastus2
az deployment group create --resource-group rg-az104-project14 \
  --template-file main.bicep --parameters parameters.json \
  --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
# If D2s_v3 isn't available:  --parameters vmSize=Standard_D2als_v6 vmZone=1
```

The Bicep template uses the portal's names (`pool-images`, `bs-http`, `listener-http`, `rule-http`).

### Method 4: Azure PowerShell

```powershell
./deploy.ps1
```

## Test Results

| # | Test | Expected | Result |
|---|---|---|---|
| 1 | Backend health | Both servers **Healthy** | ✅ |
| 2 | `GET /` | Home page from **vm-images** (default target) | ✅ |
| 3 | `GET /images/` | Images page from **vm-images** | ✅ |
| 4 | `GET /api/` | API page from **vm-api** | ✅ |
| 5 | Normal request | **200** | ✅ |
| 6 | SQL injection `?id=1' OR '1'='1` | **403** (managed rules) | ✅ |
| 7 | XSS `?q=<script>alert(1)</script>` | **403** (managed rules) | ✅ |
| 8 | User-Agent `BadBot` | **403** (custom rule) | ✅ after fix (see Lessons Learned) |
| 9 | User-Agent `GoodBrowser` | **200** (only the bad bot is blocked) | ✅ |
| 10 | SQL injection in **Detection** mode | **200**: logged, not blocked | ✅ |
| 11 | SQL injection back in **Prevention** | **403** | ✅ |

## Screenshots

```
screenshots/
├── 00 gui/   ← built and tested by hand in the Azure Portal
└── 01 cli/   ← the same build automated with the scripts in this folder
```

Each folder is numbered in the order the steps were done. Subscription IDs, tenant IDs, email addresses and public IPs are blurred, including the gateway's IP in browser address bars and terminal output. Only the URL **paths** (`/images/`, `/api/`, the attack strings) are left visible, because they are the evidence for each test.

<!-- SCREENSHOTS:START -->
<!-- SCREENSHOTS:END -->

## Key Takeaways

1. **Application Gateway is Layer 7.** It reads the URL, so it can send `/images/*` and `/api/*` to different servers. A Layer 4 Load Balancer only sees IPs and ports.
2. **A routing rule = listener + backend targets + backend settings.** Path rules need a **default** target for anything that doesn't match.
3. **The gateway needs its own subnet.** Nothing else may be deployed in it; a /24 leaves room to scale.
4. **WAF Prevention returns 403 Forbidden** before the request reaches the server. **Detection** only logs it, and the request gets through with a 200.
5. **Custom rules run before managed rules**, lowest priority number first.
6. **A transform changes the request, not the match value.** With *Lowercase*, the match value must be lowercase too.
7. **WAF policies are regional or global.** Only a regional policy in the same region can be attached to an Application Gateway.
8. **The gateway bills from the moment it exists**, even with minimum instances set to 0, so it should be created last and deleted first.

## Test Yourself

1. You need `/video/*` on one set of servers and everything else on another. Load Balancer or Application Gateway?
2. All requests to the gateway return **502 Bad Gateway**. What is the most likely cause?
3. The WAF is in Detection mode and you send a SQL injection. What status code comes back?
4. A custom rule uses the Lowercase transform with match value `EvilBot`. A client sends `User-Agent: EvilBot`. Is it blocked?
5. The WAF policy you created doesn't appear in the gateway's dropdown. Name two possible reasons.
6. Which runs first: managed rules or custom rules?
7. Can you put the web VMs in the gateway's subnet?
8. You set minimum instances to 0. Does the gateway stop costing money when idle?

<details>
<summary>Answers</summary>

1. **Application Gateway.** Path-based routing is Layer 7. A Load Balancer can't see URLs.
2. **Every backend is unhealthy**, for example because an NSG blocks the gateway subnet, the app is down, or the probe fails. Check **Backend health**.
3. **200**. Detection only logs the attack.
4. **No.** The header becomes `evilbot`, which never contains `EvilBot`. The value must be `evilbot`.
5. It's in a **different region**, it's a **Front Door (global)** policy, or the gateway tier isn't **WAF_v2**.
6. **Custom rules**, by priority (lowest number first), then managed rules.
7. **No.** The gateway subnet is dedicated to Application Gateways.
8. **No.** The fixed hourly charge applies while the gateway exists. Stop it (`az network application-gateway stop`) or delete it.
</details>

## Lessons Learned

- **Choose "Regional WAF (Application Gateway)" first when creating the policy.** The form defaults to *Global WAF (Front Door)*, which shows a *Front Door tier* field. A Front Door policy can never be attached to an Application Gateway.
- **The policy's Custom rules tab wasn't in the create wizard.** I created the policy first and added BlockBadBot afterwards under **Settings → Custom rules**, then clicked **Save**.
- **The WAF policy only appears in the gateway's dropdown when the tier is WAF V2** and the policy is in the same region.
- **My custom rule didn't block anything at first.** `BadBot` and `GoodBrowser` both returned 200, while SQL injection returned 403, so the policy was attached and in Prevention mode. `az network application-gateway waf-policy custom-rule list` showed the cause: the **Lowercase** transform turned the header into `badbot`, and my match value was `BadBot`. Changing the value to `badbot` fixed it, and the rule now catches any capitalisation.
- **Custom error pages are optional.** The 502 and 403 boxes on the listener are URL fields for your own HTML pages; left empty, the gateway shows its default pages.
- **A browser can send a custom User-Agent.** DevTools → Network conditions lets the custom rule be tested without curl.
- **Blur identifiers before publishing, not after.** The gateway's public IP showed up in more places than expected: browser address bars, tab titles, curl commands and the portal Overview pages. I went back and blurred it, along with the subscription ID (which also hides inside resource IDs: `/subscriptions/<id>/...`). `test-waf.sh` now masks the IP in `test-results.txt` automatically.
- **The CLI uses default names** (`rule1`, `appGatewayBackendPool`…). Every change to a gateway is a full update that takes minutes, so the script keeps the defaults rather than renaming them.

### Next Project

**Project 08 – **Azure DNS (Private & Public Zones)** | Private DNS zone linked to the hub and spokes with **auto-registration**; public zone records (A, CNAME, TXT) | Name resolution integrity, internal vs external zones, DNS as a security control
