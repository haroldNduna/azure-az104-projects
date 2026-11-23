<#
=============================================================================
 Project 07 - Hub-Spoke Peering, Route Table & Bastion
 Reference deployment method: Azure PowerShell (Az module)

 Deploys the FINISHED design (route tables attached, NIC IP forwarding on).
 Bastion is not included - use ./bastion.sh or the portal for Test 8.
 Needs an SSH public key at ~/.ssh/id_rsa.pub.
   ./deploy.ps1
=============================================================================
#>
$ErrorActionPreference = 'Stop'

$rg        = 'rg-az104-project07'
$location  = 'eastus2'
$vmSize    = 'Standard_D2s_v3'
$adminUser = 'azureuser'
$sshKey    = Get-Content -Raw (Join-Path $HOME '.ssh/id_rsa.pub')
$cloudInit = Get-Content -Raw (Join-Path $PSScriptRoot 'scripts/cloud-init-router.yaml')
$tags      = @{ Environment='Lab'; CostCenter='IT-Services'; Owner='Harold Nduna'; Project='AZ104-Project07' }

if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }
New-AzResourceGroup -Name $rg -Location $location -Tag $tags -Force | Out-Null

# ----------------------------- NSGs ------------------------------------------
function New-LabNsg($Name) {
    New-AzNetworkSecurityGroup -Name $Name -ResourceGroupName $rg -Location $location -Tag $tags -Force -SecurityRules @(
        New-AzNetworkSecurityRuleConfig -Name 'Allow-ICMP-Internal' -Priority 100 -Direction Inbound -Access Allow -Protocol Icmp `
            -SourceAddressPrefix '10.0.0.0/8' -SourcePortRange '*' -DestinationAddressPrefix '*' -DestinationPortRange '*'
        New-AzNetworkSecurityRuleConfig -Name 'Allow-SSH-Bastion' -Priority 110 -Direction Inbound -Access Allow -Protocol Tcp `
            -SourceAddressPrefix '10.0.254.0/26' -SourcePortRange '*' -DestinationAddressPrefix '*' -DestinationPortRange 22
        New-AzNetworkSecurityRuleConfig -Name 'Deny-VNet-Inbound' -Priority 4000 -Direction Inbound -Access Deny -Protocol '*' `
            -SourceAddressPrefix 'VirtualNetwork' -SourcePortRange '*' -DestinationAddressPrefix '*' -DestinationPortRange '*'
    )
}
$nsgHub = New-LabNsg 'nsg-hub'; $nsgS1 = New-LabNsg 'nsg-spoke1'; $nsgS2 = New-LabNsg 'nsg-spoke2'

# ----------------------------- Route tables ----------------------------------
$rt1 = New-AzRouteTable -Name 'rt-spoke1' -ResourceGroupName $rg -Location $location -Tag $tags -Force -Route @(
    New-AzRouteConfig -Name 'to-spoke2-via-hub' -AddressPrefix '10.20.0.0/16' -NextHopType VirtualAppliance -NextHopIpAddress '10.0.1.4'
)
$rt2 = New-AzRouteTable -Name 'rt-spoke2' -ResourceGroupName $rg -Location $location -Tag $tags -Force -Route @(
    New-AzRouteConfig -Name 'to-spoke1-via-hub' -AddressPrefix '10.10.0.0/16' -NextHopType VirtualAppliance -NextHopIpAddress '10.0.1.4'
)

# ----------------------------- VNets -----------------------------------------
$hub = New-AzVirtualNetwork -Name 'vnet-hub' -ResourceGroupName $rg -Location $location -AddressPrefix '10.0.0.0/16' -Tag $tags -Force -Subnet @(
    New-AzVirtualNetworkSubnetConfig -Name 'snet-shared' -AddressPrefix '10.0.1.0/24' -NetworkSecurityGroup $nsgHub -DefaultOutboundAccess $false
    New-AzVirtualNetworkSubnetConfig -Name 'AzureBastionSubnet' -AddressPrefix '10.0.254.0/26'
)
$s1 = New-AzVirtualNetwork -Name 'vnet-spoke1' -ResourceGroupName $rg -Location $location -AddressPrefix '10.10.0.0/16' -Tag $tags -Force -Subnet @(
    New-AzVirtualNetworkSubnetConfig -Name 'snet-workload' -AddressPrefix '10.10.1.0/24' -NetworkSecurityGroup $nsgS1 -RouteTable $rt1 -DefaultOutboundAccess $false
)
$s2 = New-AzVirtualNetwork -Name 'vnet-spoke2' -ResourceGroupName $rg -Location $location -AddressPrefix '10.20.0.0/16' -Tag $tags -Force -Subnet @(
    New-AzVirtualNetworkSubnetConfig -Name 'snet-workload' -AddressPrefix '10.20.1.0/24' -NetworkSecurityGroup $nsgS2 -RouteTable $rt2 -DefaultOutboundAccess $false
)

# ----------------------------- Peerings (each direction is separate) ---------
Add-AzVirtualNetworkPeering -Name 'peer-hub-to-spoke1' -VirtualNetwork $hub -RemoteVirtualNetworkId $s1.Id -AllowForwardedTraffic | Out-Null
Add-AzVirtualNetworkPeering -Name 'peer-spoke1-to-hub' -VirtualNetwork $s1  -RemoteVirtualNetworkId $hub.Id -AllowForwardedTraffic | Out-Null
$hub = Get-AzVirtualNetwork -Name 'vnet-hub' -ResourceGroupName $rg
Add-AzVirtualNetworkPeering -Name 'peer-hub-to-spoke2' -VirtualNetwork $hub -RemoteVirtualNetworkId $s2.Id -AllowForwardedTraffic | Out-Null
Add-AzVirtualNetworkPeering -Name 'peer-spoke2-to-hub' -VirtualNetwork $s2  -RemoteVirtualNetworkId $hub.Id -AllowForwardedTraffic | Out-Null

# ----------------------------- VMs -------------------------------------------
$cred = New-Object PSCredential($adminUser, (ConvertTo-SecureString ' ' -AsPlainText -Force))
$specs = @(
    @{ Name='vm-router'; Vnet='vnet-hub';    Subnet='snet-shared';   Ip='10.0.1.4';  Fwd=$true;  Init=$cloudInit },
    @{ Name='vm-spoke1'; Vnet='vnet-spoke1'; Subnet='snet-workload'; Ip='10.10.1.4'; Fwd=$false; Init=$null },
    @{ Name='vm-spoke2'; Vnet='vnet-spoke2'; Subnet='snet-workload'; Ip='10.20.1.4'; Fwd=$false; Init=$null }
)
foreach ($s in $specs) {
    $subnet = (Get-AzVirtualNetwork -Name $s.Vnet -ResourceGroupName $rg).Subnets | Where-Object Name -eq $s.Subnet
    $nicParams = @{ Name="nic-$($s.Name)"; ResourceGroupName=$rg; Location=$location; SubnetId=$subnet.Id; PrivateIpAddress=$s.Ip; Tag=$tags; Force=$true }
    if ($s.Fwd) { $nicParams.EnableIPForwarding = $true }   # the Azure half of "be a router"
    $nic = New-AzNetworkInterface @nicParams

    $os = @{ Linux=$true; ComputerName=$s.Name; Credential=$cred; DisablePasswordAuthentication=$true }
    if ($s.Init) { $os.CustomData = $s.Init }
    $vm = New-AzVMConfig -VMName $s.Name -VMSize $vmSize -SecurityType TrustedLaunch -Tags $tags
    $vm = Set-AzVMOperatingSystem -VM $vm @os
    $vm = Add-AzVMSshPublicKey -VM $vm -KeyData $sshKey -Path "/home/$adminUser/.ssh/authorized_keys"
    $vm = Set-AzVMSourceImage -VM $vm -PublisherName 'Canonical' -Offer 'ubuntu-24_04-lts' -Skus 'server' -Version 'latest'
    $vm = Set-AzVMOSDisk -VM $vm -CreateOption FromImage -StorageAccountType Standard_LRS -DeleteOption Delete
    $vm = Set-AzVMUefi -VM $vm -EnableSecureBoot $true -EnableVtpm $true
    $vm = Add-AzVMNetworkInterface -VM $vm -Id $nic.Id -DeleteOption Delete
    $vm = Set-AzVMBootDiagnostic -VM $vm -Enable
    New-AzVM -ResourceGroupName $rg -Location $location -VM $vm | Out-Null
    Write-Host "   + $($s.Name) ($($s.Ip))"
}

Get-AzVirtualNetworkPeering -VirtualNetworkName 'vnet-hub' -ResourceGroupName $rg |
    Select-Object Name, PeeringState, AllowForwardedTraffic | Format-Table -AutoSize
Write-Host "Clean up with: Remove-AzResourceGroup -Name $rg -Force"
