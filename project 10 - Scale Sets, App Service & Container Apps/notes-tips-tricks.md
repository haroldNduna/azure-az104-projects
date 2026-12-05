# Project 10 – AZ-104 Notes, Tips & Tricks: Scale Sets, App Service & Container Apps

> AZ-104 domain: **Deploy and manage Azure compute resources (20–25 %)**.

## Which compute service?

| | **VM Scale Set** | **App Service** | **Container Apps** | **Container Instances (ACI)** | **AKS** |
|---|---|---|---|---|---|
| What you manage | The VMs (OS, patches) | Only your code / container | Only your container | Only your container | The cluster + workloads |
| Scaling | **Autoscale** on metrics or schedule | Scale up (tier) / scale out (instances, autoscale on Standard+) | **Rules**: HTTP, events (KEDA), CPU, memory – **to zero** | None – one container group | Cluster + pod autoscalers |
| Scale to zero | ❌ (min 0 possible, but no traffic handling) | ❌ | ✅ | n/a (pay while running) | ❌ (nodes) |
| Blue/green | Image upgrade policy | **Deployment slots** | **Revisions + traffic split** | ❌ | Deployments |
| Typical use | Lift-and-shift, custom OS | Web apps and APIs | Microservices, APIs, event-driven | Short tasks, quick tests | Full Kubernetes |

**Exam shortcut:** *"identical VMs that grow and shrink with load"* → **VM Scale Set + autoscale**. *"Web app with a staging environment and zero-downtime swap"* → **App Service deployment slots (Standard+)**. *"Containers that scale to zero on HTTP traffic"* → **Container Apps**. *"Run one container quickly with no orchestration"* → **ACI**.

## VM Scale Sets

| Fact | Detail |
|---|---|
| **Flexible** orchestration | Instances are normal VMs you can manage individually; mix sizes; spread across fault domains/zones. **Recommended** for new scale sets |
| **Uniform** orchestration | Identical instances from one model; managed as a set |
| **Upgrade policy** | **Manual** (you update instances), **Automatic** (all at once), **Rolling** (in batches) |
| **Scale-in policy** | Which instance goes first: **Default** (balance zones/FDs, then highest ID), **NewestVM**, **OldestVM** |
| **Instance protection** | Protect specific instances from scale-in or scale-set actions |
| Public IPs | Only if the network configuration asks for one (**public IP per instance**). The configuration is a **template** for every new instance |
| Availability | Zones (spread across 1-2-3) and fault domains; Flexible default = **max spreading** |
| Load balancing | Optional – Azure Load Balancer or Application Gateway in front |

### Autoscale

| Fact | Detail |
|---|---|
| Needs | The **Microsoft.Insights** resource provider (metrics/autoscale) |
| Profile | **Minimum**, **Maximum**, **Default** instance counts (default used if metrics are unavailable) |
| Rules | Metric (e.g. **Percentage CPU**), aggregation, operator, threshold, **duration** (time window), action (+/– count or %), **cool down** |
| Schedules | Profiles can also apply on a **schedule** or specific dates (e.g. more instances on weekdays 9–17) |
| Best practice | **Always pair** a scale-out rule with a scale-in rule; leave a gap between thresholds (here 50 % / 20 %) to avoid **flapping** |
| Evidence | **Scaling → Run history**, and the **Activity log** (Autoscale scale up / scale down) |
| Predictive autoscale | Uses CPU history to scale out **before** expected load (VMSS, CPU only) |

> ⚠️ **Lessons from this project:** saving autoscale failed with **MissingSubscriptionRegistration – microsoft.insights** until the provider was registered (Subscription → Resource providers). The scale set's NIC also **defaulted to a public IP** in the portal – set **Public IP: Disabled** in the NIC configuration for private instances.

## App Service

| Tier | Slots | Autoscale | Custom domain + TLS | Notes |
|---|---|---|---|---|
| **Free (F1) / Shared (D1)** | ❌ | ❌ | Shared: domain only | Learning only, CPU-minute limits |
| **Basic (B1–B3)** | ❌ | ❌ (manual, up to 3) | ✅ | No slots, no autoscale |
| **Standard (S1–S3)** | **5** | ✅ (up to 10) | ✅ | Backups |
| **Premium v3 (P0v3–P3v3)** | **20** | ✅ (up to 30) | ✅ | Faster hardware, zone redundancy |
| **Isolated v2** | 20 | ✅ | ✅ | App Service Environment (single tenant, VNet) |

| Fact | Detail |
|---|---|
| The **plan** is billed | Per instance per hour, **even with no app or a stopped app**. Delete the **plan** to stop charges |
| Scale **up** vs **out** | Up = bigger tier; out = more instances (manual or **autoscale**) |
| **Deployment slots** | Separate live apps (own URL `app-staging.azurewebsites.net`) on the same plan |
| **Swap** | Warms up the source slot first → **zero downtime**; **swap back** to roll back; **swap with preview**; **auto-swap** |
| **Slot settings (sticky)** | App settings / connection strings ticked *Deployment slot setting* **stay with the slot**; the rest **move with the swap** |
| **Testing in production** | Route a % of traffic to a slot |
| Deployment Center | GitHub Actions, Azure Repos, container registries, ZIP deploy |
| Networking | **VNet integration** (outbound), **private endpoints** (inbound), **access restrictions** (IP rules) |

> ⚠️ **Lesson from this project:** creating the plan failed with **"Current Limit (P0v3 App Service instances): 0"**, then the same for **S1**. New / trial subscriptions can have **zero App Service quota** per tier and region. Fix: **Quotas → App Service → New quota request**, or another region – or a lower SKU (but Basic has no slots).

## Container Apps

| Fact | Detail |
|---|---|
| **Environment** | Secure boundary for a group of apps (shared VNet, logs). **Consumption** (serverless) or **workload profiles** (dedicated) |
| **Free grant** (Consumption) | 180,000 vCPU-seconds, 360,000 GiB-seconds and 2 million requests per subscription per month |
| **Ingress** | External (internet) or internal (environment/VNet only); **HTTPS automatic** |
| **Scale rules** | HTTP concurrency, TCP, **KEDA** event scalers (queues, Service Bus, Kafka…), CPU, memory; **min replicas 0** = scale to zero |
| **Revisions** | Immutable snapshots; every change to the **template** (image, scale, env vars) creates a new revision |
| **Revision modes** | **Single** – the new revision replaces the old one; **Multiple** – several active, **traffic splitting** by %; (**Labels** – named URLs per revision) |
| Traffic | Default **latest revision = 100 %**; pin traffic to **named revisions** for a controlled rollout |
| Revision URL | Each revision has its own URL – test a new version before it gets traffic |
| Cold start | With min 0, the first request after idle waits while a replica starts |
| Storage | Container filesystem is temporary – mount **Azure Files** for persistence |
| Logs | Log Analytics (cost), Azure Monitor, or **don't save logs** |

> ⚠️ **Lesson from this project:** with traffic set to **latest revision**, the new **v2 took 100 % the moment it was created**. Pin traffic to named revisions first (`az containerapp ingress traffic set --revision-weight app--v1=100`), test v2 on its revision URL, then shift gradually (80/20 → 100 %).

## Bicep essentials

| Concept | Example |
|---|---|
| Parameter / secure parameter | `param vmSize string = 'Standard_D2s_v3'` · `@secure() param adminPublicKey string` |
| Variable | `var appName = 'ca-az104-p10'` |
| Resource | `resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = { … }` |
| Reference another resource | `vnet.properties.subnets[0].id` (creates an implicit dependency) |
| Conditional | `resource vmss … = if (deployVmss) { … }` |
| Loop | `[for v in vnets: { … }]` |
| Module | `module rg 'modules/x.bicep' = { scope: rg … }` |
| Compile / deploy | `az bicep build` → ARM JSON · `az deployment group create --template-file main.bicep` |
| Preview | `az deployment group what-if` |
| Deployment modes | **Incremental** (default – adds/updates, leaves others) vs **Complete** (deletes resources not in the template) |

## CLI vs PowerShell cheat sheet

| Task | Azure CLI | PowerShell |
|---|---|---|
| Scale set | `az vmss create --orchestration-mode Flexible` | `New-AzVmss` |
| Instances | `az vmss list-instances` | `Get-AzVmssVM` / `Get-AzVM` (Flexible) |
| Autoscale | `az monitor autoscale create` / `autoscale rule create` | `New-AzAutoscaleSetting` / `New-AzAutoscaleScaleRuleObject` |
| Register provider | `az provider register --namespace Microsoft.Insights` | `Register-AzResourceProvider -ProviderNamespace Microsoft.Insights` |
| Container App | `az containerapp create --min-replicas 0 --revisions-mode multiple` | `New-AzContainerApp` |
| Revision mode | `az containerapp revision set-mode --mode multiple` | `Update-AzContainerApp -ConfigurationActiveRevisionsMode Multiple` |
| Traffic split | `az containerapp ingress traffic set --revision-weight a=80 b=20` | `Update-AzContainerApp` (ingress traffic) |
| App Service plan | `az appservice plan create --sku P0V3 --is-linux` | `New-AzAppServicePlan -Tier PremiumV3` |
| Slot / swap | `az webapp deployment slot create` / `slot swap` | `New-AzWebAppSlot` / `Switch-AzWebAppSlot` |
| Bicep deploy | `az deployment group create --template-file main.bicep` | `New-AzResourceGroupDeployment -TemplateFile main.bicep` |

## Exam traps

| Trap | Truth |
|---|---|
| "Basic App Service plan with a staging slot" | Slots need **Standard, Premium or Isolated** |
| "Delete the web app to stop App Service charges" | The **plan** is billed – delete or scale down the plan |
| "App settings always move with a swap" | Settings marked **Deployment slot setting** are **sticky** |
| "Autoscale with only a scale-out rule" | It never scales in – always add a **scale-in** rule |
| "Scale-out and scale-in thresholds 50 % / 45 %" | Too close – causes **flapping**; leave a gap |
| "Autoscale fails to save on a new subscription" | Register **Microsoft.Insights** |
| "Container Apps can't scale to zero" | They can: **min replicas 0** |
| "A new Container App revision gets 0 % traffic" | Only if traffic is pinned; **latest revision** gets **100 %** by default |
| "Single revision mode supports traffic splitting" | Use **Multiple** revision mode |
| "Data written inside a container survives a restart" | No – mount **Azure Files** |
| "Uniform scale sets let you mix VM sizes" | That's **Flexible** |
| "Complete deployment mode is safe to re-run" | It **deletes** resources not in the template |
