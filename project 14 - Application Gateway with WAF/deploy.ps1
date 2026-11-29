<#
=============================================================================
 Project 14 - Application Gateway with WAF
 Reference deployment method: Azure PowerShell (Az module)

 Deploys the finished design with the portal's names (pool-images, bs-http,
 listener-http, rule-http). Needs an SSH public key at ~/.ssh/id_rsa.pub.
   ./deploy.ps1

 COST: the Application Gateway (WAF_v2) bills ~$0.45/hour + capacity units.
 Clean up with: Remove-AzResourceGroup -Name rg-az104-project14 -Force
=============================================================================
#>
$ErrorActionPreference = 'Stop'

$rg        = 'rg-az104-project14'
$location  = 'eastus2'
$vmSize    = 'Standard_D2s_v3'
$adminUser = 'azureuser'
$sshKey    = Get-Content -Raw (Join-Path $HOME '.ssh/id_rsa.pub')
$cloudInit = Get-Content -Raw (Join-Path $PSScriptRoot 'scripts/cloud-init-web.yaml')
$tags      = @{ Environment='Lab'; CostCenter='IT-Services'; Owner='Harold Nduna'; Project='AZ104-Project14' }

if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }
New-AzResourceGroup -Name $rg -Location $location -Tag $tags -Force | Out-Null

# ----------------------------- NSG -------------------------------------------
$nsg = New-AzNetworkSecurityGroup -Name 'nsg-web' -ResourceGroupName $rg -Location $location -Tag $tags -Force -SecurityRules @(
    New-AzNetworkSecurityRuleConfig -Name 'Allow-HTTP-From-AppGw' -Priority 100 -Direction Inbound -Access Allow -Protocol Tcp `
        -SourceAddressPrefix '10.14.0.0/24' -SourcePortRange '*' -DestinationAddressPrefix '*' -DestinationPortRange 80
    New-AzNetworkSecurityRuleConfig -Name 'Deny-VNet-Inbound' -Priority 4000 -Direction Inbound -Access Deny -Protocol '*' `
        -SourceAddressPrefix 'VirtualNetwork' -SourcePortRange '*' -DestinationAddressPrefix '*' -DestinationPortRange '*'
)

# ----------------------------- VNet ------------------------------------------
$vnet = New-AzVirtualNetwork -Name 'vnet-p14' -ResourceGroupName $rg -Location $location -AddressPrefix '10.14.0.0/16' -Tag $tags -Force -Subnet @(
    New-AzVirtualNetworkSubnetConfig -Name 'snet-appgw' -AddressPrefix '10.14.0.0/24'
    New-AzVirtualNetworkSubnetConfig -Name 'snet-web'   -AddressPrefix '10.14.1.0/24' -NetworkSecurityGroup $nsg -DefaultOutboundAccess $false
)
$snetAppGw = $vnet.Subnets | Where-Object Name -eq 'snet-appgw'
$snetWeb   = $vnet.Subnets | Where-Object Name -eq 'snet-web'

# ----------------------------- WAF policy ------------------------------------
$matchVar  = New-AzApplicationGatewayFirewallMatchVariable -VariableName RequestHeaders -Selector 'User-Agent'
$condition = New-AzApplicationGatewayFirewallCondition -MatchVariable $matchVar -Operator Contains `
                -MatchValue 'badbot' -Transform Lowercase -NegationCondition $false
$badBot    = New-AzApplicationGatewayFirewallCustomRule -Name 'BlockBadBot' -Priority 10 -RuleType MatchRule `
                -MatchCondition $condition -Action Block -State Enabled
$ruleSet   = New-AzApplicationGatewayFirewallPolicyManagedRuleSet -RuleSetType 'Microsoft_DefaultRuleSet' -RuleSetVersion '2.1'
$managed   = New-AzApplicationGatewayFirewallPolicyManagedRule -ManagedRuleSet $ruleSet
$settings  = New-AzApplicationGatewayFirewallPolicySetting -Mode Prevention -State Enabled -EnableRequestBodyCheck
$policy    = New-AzApplicationGatewayFirewallPolicy -Name 'wafp-p14' -ResourceGroupName $rg -Location $location `
                -PolicySetting $settings -ManagedRule $managed -CustomRule $badBot -Tag $tags
Write-Host '   + wafp-p14 (Prevention, DRS 2.1, BlockBadBot)'

# ----------------------------- Web server VMs --------------------------------
$cred = New-Object PSCredential($adminUser, (ConvertTo-SecureString ' ' -AsPlainText -Force))
foreach ($s in @(@{ Name='vm-images'; Ip='10.14.1.4' }, @{ Name='vm-api'; Ip='10.14.1.5' })) {
    $nic = New-AzNetworkInterface -Name "nic-$($s.Name)" -ResourceGroupName $rg -Location $location `
              -SubnetId $snetWeb.Id -PrivateIpAddress $s.Ip -Tag $tags -Force
    $vm = New-AzVMConfig -VMName $s.Name -VMSize $vmSize -SecurityType TrustedLaunch -Tags $tags
    $vm = Set-AzVMOperatingSystem -VM $vm -Linux -ComputerName $s.Name -Credential $cred -DisablePasswordAuthentication -CustomData $cloudInit
    $vm = Add-AzVMSshPublicKey -VM $vm -KeyData $sshKey -Path "/home/$adminUser/.ssh/authorized_keys"
    $vm = Set-AzVMSourceImage -VM $vm -PublisherName 'Canonical' -Offer 'ubuntu-24_04-lts' -Skus 'server' -Version 'latest'
    $vm = Set-AzVMOSDisk -VM $vm -CreateOption FromImage -StorageAccountType Standard_LRS -DeleteOption Delete
    $vm = Set-AzVMUefi -VM $vm -EnableSecureBoot $true -EnableVtpm $true
    $vm = Add-AzVMNetworkInterface -VM $vm -Id $nic.Id -DeleteOption Delete
    $vm = Set-AzVMBootDiagnostic -VM $vm -Enable
    New-AzVM -ResourceGroupName $rg -Location $location -VM $vm | Out-Null
    Write-Host "   + $($s.Name) ($($s.Ip))"
}

# ----------------------------- Public IP -------------------------------------
$pip = New-AzPublicIpAddress -Name 'pip-appgw' -ResourceGroupName $rg -Location $location -Sku Standard `
          -AllocationMethod Static -Zone 1,2,3 -Tag $tags -Force

# ----------------------------- Application Gateway ---------------------------
Write-Host '   Creating agw-p14 (5-15 minutes) - charging starts now...'
$gwIpCfg   = New-AzApplicationGatewayIPConfiguration -Name 'appGatewayIpConfig' -Subnet $snetAppGw
$feIp      = New-AzApplicationGatewayFrontendIPConfig -Name 'appGwPublicFrontendIpIPv4' -PublicIPAddress $pip
$fePort    = New-AzApplicationGatewayFrontendPort -Name 'port_80' -Port 80
$poolImg   = New-AzApplicationGatewayBackendAddressPool -Name 'pool-images' -BackendIPAddresses '10.14.1.4'
$poolApi   = New-AzApplicationGatewayBackendAddressPool -Name 'pool-api'    -BackendIPAddresses '10.14.1.5'
$bsHttp    = New-AzApplicationGatewayBackendHttpSetting -Name 'bs-http' -Port 80 -Protocol Http `
                -CookieBasedAffinity Disabled -RequestTimeout 20
$listener  = New-AzApplicationGatewayHttpListener -Name 'listener-http' -Protocol Http `
                -FrontendIPConfiguration $feIp -FrontendPort $fePort
$pathImg   = New-AzApplicationGatewayPathRuleConfig -Name 'target-images' -Paths '/images/*' `
                -BackendAddressPool $poolImg -BackendHttpSettings $bsHttp
$pathApi   = New-AzApplicationGatewayPathRuleConfig -Name 'target-api' -Paths '/api/*' `
                -BackendAddressPool $poolApi -BackendHttpSettings $bsHttp
$pathMap   = New-AzApplicationGatewayUrlPathMapConfig -Name 'rule-http' -PathRules $pathImg, $pathApi `
                -DefaultBackendAddressPool $poolImg -DefaultBackendHttpSettings $bsHttp
$rule      = New-AzApplicationGatewayRequestRoutingRule -Name 'rule-http' -RuleType PathBasedRouting -Priority 100 `
                -HttpListener $listener -UrlPathMap $pathMap
$sku       = New-AzApplicationGatewaySku -Name WAF_v2 -Tier WAF_v2
$autoscale = New-AzApplicationGatewayAutoscaleConfiguration -MinCapacity 0 -MaxCapacity 2

New-AzApplicationGateway -Name 'agw-p14' -ResourceGroupName $rg -Location $location -Tag $tags `
    -Sku $sku -AutoscaleConfiguration $autoscale -Zone 1,2,3 -FirewallPolicy $policy `
    -GatewayIPConfigurations $gwIpCfg -FrontendIPConfigurations $feIp -FrontendPorts $fePort `
    -BackendAddressPools $poolImg, $poolApi -BackendHttpSettingsCollection $bsHttp `
    -HttpListeners $listener -UrlPathMaps $pathMap -RequestRoutingRules $rule | Out-Null

# ----------------------------- Verification ----------------------------------
$ip = (Get-AzPublicIpAddress -Name 'pip-appgw' -ResourceGroupName $rg).IpAddress
Get-AzApplicationGatewayBackendHealth -Name 'agw-p14' -ResourceGroupName $rg |
    ForEach-Object { $_.BackendAddressPools } | ForEach-Object { $_.BackendHttpSettingsCollection.Servers } |
    Select-Object Address, Health | Format-Table -AutoSize
Write-Host "Test: http://$ip/images/   http://$ip/api/"
Write-Host "Clean up with: Remove-AzResourceGroup -Name $rg -Force"
