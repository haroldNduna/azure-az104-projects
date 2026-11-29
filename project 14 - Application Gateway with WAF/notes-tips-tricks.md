# Project 14 – AZ-104 Notes, Tips & Tricks: Application Gateway & WAF

## Load Balancer vs Application Gateway vs Front Door vs Traffic Manager

| | **Load Balancer** | **Application Gateway** | **Front Door** | **Traffic Manager** |
|---|---|---|---|---|
| OSI layer | **4** (TCP/UDP) | **7** (HTTP/HTTPS) | **7** | DNS |
| Scope | Regional | **Regional** | **Global** | Global |
| Routes by | 5-tuple hash | **URL path, host name**, headers | Path, host, latency | DNS answer (priority, weighted, performance, geographic) |
| TLS termination | ❌ | ✅ | ✅ | ❌ |
| WAF | ❌ | ✅ (WAF_v2) | ✅ (Premium for managed rules) | ❌ |
| Non-HTTP traffic | ✅ | ❌ (TCP/TLS proxy is preview-level) | ❌ | ✅ (any – it's DNS) |
| Typical use | VMs, any protocol | Web apps in one region | Global web apps, CDN | DNS failover between regions |

**Exam shortcut:** *"route `/images` and `/video` to different servers"* → **Application Gateway**. *"Protect against SQL injection"* → **WAF** (Application Gateway or Front Door). *"Any TCP port"* → **Load Balancer**.

## Application Gateway components

| Component | What it is | This project |
|---|---|---|
| **Frontend IP** | Public and/or private IP the gateway listens on | `pip-appgw` |
| **Listener** | Frontend IP + **port** + **protocol** (+ host name for multi-site) | `listener-http` – HTTP 80, Basic |
| **Routing rule** | Joins a listener to backend targets; **priority** required on v2 | `rule-http` – PathBasedRouting, priority 100 |
| **URL path map** | Path rules + a **default** target | `/images/*`, `/api/*`, default → pool-images |
| **Backend pool** | VMs, VMSS, IPs, FQDNs, App Services | `pool-images`, `pool-api` |
| **Backend settings** (HTTP settings) | Port, protocol, cookie affinity, timeout, host name override, probe | `bs-http` – HTTP 80, 20 s |
| **Health probe** | Default probe on the backend settings' port/protocol, or a custom probe | Default (GET `/` on port 80) |

### Listener types

| Type | Use |
|---|---|
| **Basic** | One site per frontend IP + port |
| **Multi-site** | Several host names (`www.contoso.com`, `api.contoso.com`) on the same IP and port – **host-based routing**. Wildcards allowed (`*.contoso.com`) |

### Rule types

| Type | Behaviour |
|---|---|
| **Basic** | Everything from the listener → one backend pool |
| **Path-based** | `/images/*` → pool A, `/api/*` → pool B, **default** for anything else |

- Paths **must start with `/`**; `*` is only allowed at the **end** (`/images/*`).
- Within a path map, the **first matching path** wins; nothing matches → **default target**.
- Rules also support **redirection** (e.g. HTTP → HTTPS, or to an external site) and **rewrites** (headers, URL).

## SKUs and sizing

| | **Standard_v2** | **WAF_v2** | v1 (Standard/WAF) |
|---|---|---|---|
| Status | Current | Current | **Retiring** (April 2026) |
| WAF | ❌ | ✅ | WAF tier only |
| Autoscaling | ✅ min 0–125, max 2–125 | ✅ | ❌ |
| Zone redundancy | ✅ | ✅ | ❌ |
| Static VIP | ✅ | ✅ | ❌ |
| Key Vault certificates, header rewrite | ✅ | ✅ | ❌ |

- v2 needs a **dedicated subnet** – only Application Gateways in it. **/24 recommended** (Microsoft's guidance) so it can scale.
- If you put an NSG on the gateway subnet, it **must allow** inbound **TCP 65200–65535 from `GatewayManager`** and **AzureLoadBalancer**, plus the listener ports from clients.
- Cost: fixed hourly charge **+ capacity units** (CU). Minimum instance count 0 doesn't make it free – the fixed charge applies whenever the gateway exists.
- Public IP must be **Standard, static**, and in the **same zones** as the gateway.
- **Every configuration change is a full update** of the gateway (1–3 minutes on v2).

## Health probes and 502 errors

| Symptom | Likely cause |
|---|---|
| **502 Bad Gateway** | **All** backends in the pool are **unhealthy** (or the pool is empty) |
| Backend **Unhealthy** | NSG on the backend blocks the gateway subnet; app not listening; probe path returns non-2xx/3xx; wrong port/protocol in backend settings |
| Backend **Unknown** | NSG/UDR on the **gateway subnet** is blocking management traffic (GatewayManager 65200–65535) |
| 504 Gateway Timeout | Backend slower than the **request timeout** in backend settings |

**Default probe:** `GET /` on the backend settings' port, every 30 s, healthy = **200–399**. Use a **custom probe** for a different path (`/health`), host name or status codes.

Tool: **Backend health** blade (or `az network application-gateway show-backend-health`).

## Web Application Firewall

### Policy basics

| Fact | Detail |
|---|---|
| **Regional vs global** | Application Gateway policy = **regional**; Front Door policy = **global**. **Not interchangeable** |
| Association | A policy can be attached to the **gateway**, a **listener** (per-site), or a **path rule** (per-URI). The most specific wins |
| Region | The policy must be in the **same region** as the gateway to appear in the dropdown |
| Cost | The policy itself is free; you pay for the **WAF_v2** gateway |

### Modes

| Mode | Behaviour | Security+ term |
|---|---|---|
| **Detection** | Logs matches, **lets the request through** | **IDS** |
| **Prevention** | **Blocks** matches with **403 Forbidden** | **IPS** |

Start in **Detection** to find false positives, then switch to **Prevention**. Logs need **diagnostic settings** → Log Analytics (Project 13).

### Rule types

| | **Managed rules** | **Custom rules** |
|---|---|---|
| Written by | Microsoft | You |
| Content | **DRS 2.x** (Microsoft Default Rule Set) or **OWASP CRS 3.x** – SQL injection, XSS, LFI, RCE, protocol violations, bots (Bot Manager) | Match conditions on IP, geo, headers, query string, body, cookies, method; or **rate limits** |
| Order | Evaluated **after** custom rules | Evaluated **first**, lowest priority number first |
| Tuning | Disable individual rules, **exclusions** for specific fields | – |
| Scoring | **Anomaly scoring** in CRS 3.2+ / DRS 2.x – requests are blocked when the total score reaches the threshold | – |

### Custom rule anatomy

| Part | Options |
|---|---|
| Rule type | **Match** or **Rate limit** (requests per 1 or 5 minutes per client) |
| Match variable | RemoteAddr, RequestMethod, QueryString, PostArgs, RequestUri, **RequestHeaders** (+ header name), RequestBody, RequestCookies |
| Operator | IPMatch, **GeoMatch**, Equal, **Contains**, BeginsWith, EndsWith, Regex, LessThan, GreaterThan… (+ *Not*) |
| Transforms | **Lowercase**, Uppercase, Trim, UrlDecode, UrlEncode, RemoveNulls, HtmlEntityDecode |
| Action | **Allow** (skip remaining rules), **Block** (403), **Log** |

> ⚠️ **Lesson from this project:** a **transform changes the request, not your match value.** With *Lowercase*, `User-Agent: BadBot` becomes `badbot` – so a match value of `BadBot` never matches. Write match values in lowercase.

## CLI vs PowerShell cheat sheet

| Task | Azure CLI | PowerShell |
|---|---|---|
| WAF policy | `az network application-gateway waf-policy create --type Microsoft_DefaultRuleSet --version 2.1` | `New-AzApplicationGatewayFirewallPolicy` |
| Mode | `az network application-gateway waf-policy policy-setting update --mode Prevention` | `New-AzApplicationGatewayFirewallPolicySetting -Mode Prevention` |
| Custom rule | `az network application-gateway waf-policy custom-rule create` | `New-AzApplicationGatewayFirewallCustomRule` |
| Gateway | `az network application-gateway create --sku WAF_v2 --waf-policy` | `New-AzApplicationGateway -Sku -FirewallPolicy` |
| Backend pool | `az network application-gateway address-pool create --servers` | `New-AzApplicationGatewayBackendAddressPool` |
| Path map | `az network application-gateway url-path-map create` / `url-path-map rule create` | `New-AzApplicationGatewayUrlPathMapConfig` / `New-AzApplicationGatewayPathRuleConfig` |
| Rule | `az network application-gateway rule update --rule-type PathBasedRouting --url-path-map` | `New-AzApplicationGatewayRequestRoutingRule -RuleType PathBasedRouting` |
| Backend health | `az network application-gateway show-backend-health` | `Get-AzApplicationGatewayBackendHealth` |
| Stop / start (stop billing) | `az network application-gateway stop` / `start` | `Stop-AzApplicationGateway` / `Start-AzApplicationGateway` |

**CLI default names** when `application-gateway create` builds the first pool/listener/rule: `appGatewayBackendPool`, `appGatewayBackendHttpSettings`, `appGatewayHttpListener`, `appGatewayFrontendPort`, `rule1`.

## Exam traps

| Trap | Truth |
|---|---|
| "Route `/images/*` and `/api/*` to different servers with a Load Balancer" | Not possible – Layer 4. Use **Application Gateway** |
| "Put the gateway in the same subnet as the web VMs" | Needs a **dedicated** subnet |
| "WAF policy isn't in the dropdown" | Wrong **region**, or it's a **Front Door** (global) policy, or the tier isn't **WAF_v2** |
| "WAF is in Detection mode – SQL injection gets a 403" | No – Detection **only logs**; it returns **200** |
| "All requests return 502" | All backends **unhealthy** – check NSG on the backend subnet, the app, and the probe |
| "Custom rule with Lowercase transform and value `BadBot`" | Never matches – match values must be lowercase |
| "Managed rules run before custom rules" | **Custom rules first**, lowest priority number first |
| "Min instances 0 = no cost" | The **fixed hourly charge** still applies – stop or delete the gateway |
| "v1 for a new deployment" | v1 is retiring – use **v2** |
| "Host-based routing on a Basic listener" | Needs **Multi-site** listeners |
| "Front Door WAF policy on an Application Gateway" | Not allowed – regional and global policies are separate |
