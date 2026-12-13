<#
=============================================================================
 Project 12 - VM Backup & Restore
 Reference deployment method: Azure PowerShell (Az module) - run on your LAPTOP

 1. Deploys azuredeploy.json (network, vm-p12, vault rsv-az104-p12c with LRS and
    soft delete Enabled, Enhanced policy, backup protection, staging storage)
 2. Triggers Backup now and waits for the snapshot restore point
 3. Restores the restore point to a NEW VM (vm-p12-restored) in vnet-p12/snet-vm
 Needs ~/.ssh/id_rsa.pub.
   ./deploy.ps1

 COST: VM ~$0.10/hour each; protected instance ~$0.17/day; snapshots: cents.
 Clean up: disable soft delete, delete the backup data, then
   Remove-AzResourceGroup -Name rg-az104-project12c -Force
=============================================================================
#>
$ErrorActionPreference = 'Stop'

$rg       = 'rg-az104-project12c'
$location = 'eastus2'
$vmName   = 'vm-p12'
$tags     = @{ Environment='Lab'; CostCenter='IT-Services'; Owner='Harold Nduna'; Project='AZ104-Project12' }
$sshKey   = Get-Content -Raw (Join-Path $HOME '.ssh/id_rsa.pub')
$myIp     = (Invoke-RestMethod -Uri 'https://api.ipify.org').Trim()   # IPv4 only

if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }

# ----------------------------- 1. Template -----------------------------------
New-AzResourceGroup -Name $rg -Location $location -Tag $tags -Force | Out-Null
Write-Host "   + $rg"
$d = New-AzResourceGroupDeployment -ResourceGroupName $rg -Name 'project12' `
    -TemplateFile (Join-Path $PSScriptRoot 'azuredeploy.json') `
    -TemplateParameterFile (Join-Path $PSScriptRoot 'parameters.json') `
    -adminPublicKey (ConvertTo-SecureString $sshKey -AsPlainText -Force) `
    -sshSourceIp $myIp
Write-Host "   + vm-p12 public IP: (masked)  vault: $($d.Outputs.vault.Value)  staging: $($d.Outputs.stagingAccount.Value)"

# ----------------------------- 2. Backup now ---------------------------------
$vault = Get-AzRecoveryServicesVault -ResourceGroupName $rg -Name $d.Outputs.vault.Value
$container = Get-AzRecoveryServicesBackupContainer -ContainerType AzureVM -FriendlyName $vmName -VaultId $vault.ID
$item = Get-AzRecoveryServicesBackupItem -Container $container -WorkloadType AzureVM -VaultId $vault.ID
Backup-AzRecoveryServicesBackupItem -Item $item -VaultId $vault.ID `
    -ExpiryDateTimeUTC (Get-Date).ToUniversalTime().AddDays(7) | Out-Null
Write-Host '   Backup now triggered - waiting for the snapshot restore point...'
do {
    Start-Sleep -Seconds 60
    $rp = Get-AzRecoveryServicesBackupRecoveryPoint -Item $item -VaultId $vault.ID |
          Sort-Object RecoveryPointTime -Descending | Select-Object -First 1
} until ($rp)
Write-Host "   + restore point $($rp.RecoveryPointTime) ($($rp.RecoveryPointType))"

# ----------------------------- 3. Restore to a new VM ------------------------
$vnet = Get-AzVirtualNetwork -ResourceGroupName $rg -Name 'vnet-p12'
$job = Restore-AzRecoveryServicesBackupItem -RecoveryPoint $rp -VaultId $vault.ID `
    -StorageAccountName $d.Outputs.stagingAccount.Value -StorageAccountResourceGroupName $rg `
    -TargetResourceGroupName $rg -TargetVMName 'vm-p12-restored' `
    -TargetVNetName $vnet.Name -TargetVNetResourceGroup $rg -TargetSubnetName 'snet-vm'
Write-Host '   Restore job started - waiting (15-40 min)...'
$job = Wait-AzRecoveryServicesBackupJob -Job $job -VaultId $vault.ID -Timeout 3600
Write-Host "   + restore job: $($job.Status)"

Get-AzVM -ResourceGroupName $rg -Status |
    Select-Object Name, @{ n='State'; e={ $_.PowerState } } | Format-Table -AutoSize
Write-Host 'Next: check the data on vm-p12-restored (Run command: sha256sum -c /home/azureuser/data-hashes.txt)'
