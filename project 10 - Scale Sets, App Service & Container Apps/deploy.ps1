<#
=============================================================================
 Project 10 - Scale Sets & Container Apps
 Reference deployment method: Azure PowerShell (Az module)

 Registers the resource providers and builds the network with Az cmdlets, then
 deploys the Container App, VM Scale Set and autoscale setting from the compiled
 ARM template (azuredeploy.json) - the same finished design as main.bicep.
 Needs an SSH public key at ~/.ssh/id_rsa.pub.
   ./deploy.ps1

 COST: Container App inside the monthly free grant; scale set ~$0.10/hour per
 instance (1-3). Clean up with: Remove-AzResourceGroup -Name rg-az104-project10 -Force
=============================================================================
#>
$ErrorActionPreference = 'Stop'

$rg       = 'rg-az104-project10'
$location = 'eastus2'
$sshKey   = Get-Content -Raw (Join-Path $HOME '.ssh/id_rsa.pub')
$tags     = @{ Environment='Lab'; CostCenter='IT-Services'; Owner='Harold Nduna'; Project='AZ104-Project10' }

if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }

# ----------------------------- Resource providers ----------------------------
foreach ($ns in 'Microsoft.App', 'Microsoft.Insights') {
    if ((Get-AzResourceProvider -ProviderNamespace $ns)[0].RegistrationState -ne 'Registered') {
        Register-AzResourceProvider -ProviderNamespace $ns | Out-Null
        do { Start-Sleep -Seconds 10 } until ((Get-AzResourceProvider -ProviderNamespace $ns)[0].RegistrationState -eq 'Registered')
    }
    Write-Host "   + $ns registered"
}

# ----------------------------- Resource group + network ----------------------
New-AzResourceGroup -Name $rg -Location $location -Tag $tags -Force | Out-Null
$nsg = New-AzNetworkSecurityGroup -Name 'nsg-p10' -ResourceGroupName $rg -Location $location -Tag $tags -Force
New-AzVirtualNetwork -Name 'vnet-p10' -ResourceGroupName $rg -Location $location -AddressPrefix '10.30.0.0/16' `
    -Tag $tags -Force -Subnet @(
        New-AzVirtualNetworkSubnetConfig -Name 'snet-vmss' -AddressPrefix '10.30.1.0/24' -NetworkSecurityGroup $nsg
    ) | Out-Null
Write-Host '   + nsg-p10, vnet-p10 / snet-vmss 10.30.1.0/24'

# ----------------------------- Container App + scale set + autoscale ---------
Write-Host '   Deploying azuredeploy.json (Container App, scale set, autoscale) - charging starts for the scale set...'
$deployment = New-AzResourceGroupDeployment -ResourceGroupName $rg -Name 'project10' `
    -TemplateFile (Join-Path $PSScriptRoot 'azuredeploy.json') `
    -TemplateParameterFile (Join-Path $PSScriptRoot 'parameters.json') `
    -adminPublicKey (ConvertTo-SecureString $sshKey -AsPlainText -Force)

# ----------------------------- Verification ----------------------------------
Write-Host "   App URL: $($deployment.Outputs.appUrl.Value)"
Get-AzVmss -ResourceGroupName $rg -VMScaleSetName 'vmss-az104-p10' |
    Select-Object Name, OrchestrationMode, @{ n='Instances'; e={ $_.Sku.Capacity } } | Format-Table -AutoSize
Get-AzAutoscaleSetting -ResourceGroupName $rg |
    Select-Object Name, Enabled | Format-Table -AutoSize
Write-Host "Clean up with: Remove-AzResourceGroup -Name $rg -Force"
