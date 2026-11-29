<#
=============================================================================
 Project 08 - Azure DNS (Private & Public Zones)
 Reference deployment method: Azure PowerShell (Az module)

 Deploys the FINISHED design (all three VNets linked, manual records added).
 Needs an SSH public key at ~/.ssh/id_rsa.pub.
   ./deploy.ps1

 COST: VMs ~$0.10/hour each; each DNS zone ~$0.50/month charged per day.
 Clean up with: Remove-AzResourceGroup -Name rg-az104-project08 -Force
=============================================================================
#>
$ErrorActionPreference = 'Stop'

$rg          = 'rg-az104-project08'
$location    = 'eastus2'
$vmSize      = 'Standard_D2s_v3'
$adminUser   = 'azureuser'
$publicZone  = 'haroldnduna-az104lab.com'
$privateZone = 'az104.internal'
$sshKey      = Get-Content -Raw (Join-Path $HOME '.ssh/id_rsa.pub')
$tags        = @{ Environment='Lab'; CostCenter='IT-Services'; Owner='Harold Nduna'; Project='AZ104-Project08' }

if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }
New-AzResourceGroup -Name $rg -Location $location -Tag $tags -Force | Out-Null

# ----------------------------- NSG -------------------------------------------
$nsg = New-AzNetworkSecurityGroup -Name 'nsg-p08' -ResourceGroupName $rg -Location $location -Tag $tags -Force
Write-Host '   + nsg-p08 (default rules only)'

# ----------------------------- VNets -----------------------------------------
$vnets = @{}
foreach ($v in @(
    @{ Name='vnet-hub';    Space='10.0.0.0/16';  Subnet='snet-shared';   Prefix='10.0.1.0/24'  },
    @{ Name='vnet-spoke1'; Space='10.10.0.0/16'; Subnet='snet-workload'; Prefix='10.10.1.0/24' },
    @{ Name='vnet-spoke2'; Space='10.20.0.0/16'; Subnet='snet-workload'; Prefix='10.20.1.0/24' })) {
    $vnets[$v.Name] = New-AzVirtualNetwork -Name $v.Name -ResourceGroupName $rg -Location $location `
        -AddressPrefix $v.Space -Tag $tags -Force -Subnet @(
            New-AzVirtualNetworkSubnetConfig -Name $v.Subnet -AddressPrefix $v.Prefix -NetworkSecurityGroup $nsg
        )
    Write-Host "   + $($v.Name) $($v.Space) -> $($v.Subnet) $($v.Prefix)"
}

# ----------------------------- Peerings (one per direction) ------------------
foreach ($n in 1, 2) {
    $hub   = Get-AzVirtualNetwork -Name 'vnet-hub' -ResourceGroupName $rg
    $spoke = Get-AzVirtualNetwork -Name "vnet-spoke$n" -ResourceGroupName $rg
    Add-AzVirtualNetworkPeering -Name "peer-hub-to-spoke$n" -VirtualNetwork $hub   -RemoteVirtualNetworkId $spoke.Id | Out-Null
    Add-AzVirtualNetworkPeering -Name "peer-spoke$n-to-hub" -VirtualNetwork $spoke -RemoteVirtualNetworkId $hub.Id   | Out-Null
    Write-Host "   + peer-hub-to-spoke$n / peer-spoke$n-to-hub"
}

# ----------------------------- Public DNS zone -------------------------------
New-AzDnsZone -Name $publicZone -ResourceGroupName $rg -Tag $tags | Out-Null
New-AzDnsRecordSet -ZoneName $publicZone -ResourceGroupName $rg -Name 'www' -RecordType A -Ttl 3600 `
    -DnsRecords (New-AzDnsRecordConfig -IPv4Address '203.0.113.10') | Out-Null
New-AzDnsRecordSet -ZoneName $publicZone -ResourceGroupName $rg -Name 'app' -RecordType CNAME -Ttl 3600 `
    -DnsRecords (New-AzDnsRecordConfig -Cname "www.$publicZone") | Out-Null
New-AzDnsRecordSet -ZoneName $publicZone -ResourceGroupName $rg -Name '@' -RecordType TXT -Ttl 3600 `
    -DnsRecords (New-AzDnsRecordConfig -Value 'az104-project08-verification') | Out-Null
Write-Host "   + $publicZone (www A, app CNAME, @ TXT)"

# ----------------------------- Private DNS zone ------------------------------
New-AzPrivateDnsZone -Name $privateZone -ResourceGroupName $rg -Tag $tags | Out-Null
New-AzPrivateDnsVirtualNetworkLink -ZoneName $privateZone -ResourceGroupName $rg -Name 'link-hub' `
    -VirtualNetworkId $vnets['vnet-hub'].Id -EnableRegistration -Tag $tags | Out-Null
New-AzPrivateDnsVirtualNetworkLink -ZoneName $privateZone -ResourceGroupName $rg -Name 'link-spoke1' `
    -VirtualNetworkId $vnets['vnet-spoke1'].Id -EnableRegistration -Tag $tags | Out-Null
New-AzPrivateDnsVirtualNetworkLink -ZoneName $privateZone -ResourceGroupName $rg -Name 'link-spoke2' `
    -VirtualNetworkId $vnets['vnet-spoke2'].Id -Tag $tags | Out-Null      # no -EnableRegistration = resolution only
New-AzPrivateDnsRecordSet -ZoneName $privateZone -ResourceGroupName $rg -Name 'web' -RecordType CNAME -Ttl 3600 `
    -PrivateDnsRecords (New-AzPrivateDnsRecordConfig -Cname "vm-hub.$privateZone") | Out-Null
New-AzPrivateDnsRecordSet -ZoneName $privateZone -ResourceGroupName $rg -Name 'db' -RecordType A -Ttl 3600 `
    -PrivateDnsRecords (New-AzPrivateDnsRecordConfig -IPv4Address '10.20.1.10') | Out-Null
Write-Host "   + $privateZone (links: hub + spoke1 auto-registration, spoke2 resolution only; web CNAME, db A)"

# ----------------------------- VMs -------------------------------------------
Write-Host '   Creating VMs - charging starts now...'
$cred = New-Object PSCredential($adminUser, (ConvertTo-SecureString ' ' -AsPlainText -Force))
foreach ($s in @(@{ Name='vm-hub'; VNet='vnet-hub'; Ip='10.0.1.4' }, @{ Name='vm-spoke1'; VNet='vnet-spoke1'; Ip='10.10.1.4' })) {
    $subnetId = $vnets[$s.VNet].Subnets[0].Id
    $nic = New-AzNetworkInterface -Name "nic-$($s.Name)" -ResourceGroupName $rg -Location $location `
              -SubnetId $subnetId -PrivateIpAddress $s.Ip -Tag $tags -Force
    $vm = New-AzVMConfig -VMName $s.Name -VMSize $vmSize -SecurityType TrustedLaunch -Tags $tags
    $vm = Set-AzVMOperatingSystem -VM $vm -Linux -ComputerName $s.Name -Credential $cred -DisablePasswordAuthentication
    $vm = Add-AzVMSshPublicKey -VM $vm -KeyData $sshKey -Path "/home/$adminUser/.ssh/authorized_keys"
    $vm = Set-AzVMSourceImage -VM $vm -PublisherName 'Canonical' -Offer 'ubuntu-24_04-lts' -Skus 'server' -Version 'latest'
    $vm = Set-AzVMOSDisk -VM $vm -CreateOption FromImage -StorageAccountType StandardSSD_LRS -DeleteOption Delete
    $vm = Set-AzVMUefi -VM $vm -EnableSecureBoot $true -EnableVtpm $true
    $vm = Add-AzVMNetworkInterface -VM $vm -Id $nic.Id -DeleteOption Delete
    $vm = Set-AzVMBootDiagnostic -VM $vm -Enable
    New-AzVM -ResourceGroupName $rg -Location $location -VM $vm | Out-Null
    Write-Host "   + $($s.Name) ($($s.Ip))"
}

# ----------------------------- Verification ----------------------------------
Start-Sleep -Seconds 60
Get-AzPrivateDnsRecordSet -ZoneName $privateZone -ResourceGroupName $rg |
    Where-Object { $_.Name -ne '@' } |
    Select-Object Name, RecordType, IsAutoRegistered | Format-Table -AutoSize
(Get-AzDnsZone -Name $publicZone -ResourceGroupName $rg).NameServers
Write-Host "Clean up with: Remove-AzResourceGroup -Name $rg -Force"
