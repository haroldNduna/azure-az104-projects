<#
=============================================================================
 Project 11 - Storage Security
 Reference deployment method: Azure PowerShell (Az module)

 Builds the resource group, network and secure storage account with Az cmdlets,
 uploads the files in "text files" with your Entra identity, then deploys the
 rest (lifecycle rule, file share, private endpoint + DNS, roles, test VM) from
 the compiled ARM template (azuredeploy.json) - the same finished design as
 main.bicep. Public network access is disabled at the end.
 Needs an SSH public key at ~/.ssh/id_rsa.pub.
   ./deploy.ps1

 COST: storage ~$0; private endpoint ~$0.01/hour; DNS zone ~$0.02/day;
 VM ~$0.10/hour. Clean up with: Remove-AzResourceGroup -Name rg-az104-project11 -Force
=============================================================================
#>
$ErrorActionPreference = 'Stop'

$rg        = 'rg-az104-project11'
$location  = 'eastus2'
$container = 'documents'
$filesDir  = Join-Path $PSScriptRoot 'text files'
$files     = 'report.txt', 'invoice-2023.txt', 'contract-2020.txt'
$sshKey    = Get-Content -Raw (Join-Path $HOME '.ssh/id_rsa.pub')
$tags      = @{ Environment='Lab'; CostCenter='IT-Services'; Owner='Harold Nduna'; Project='AZ104-Project11' }

foreach ($f in $files) { if (-not (Test-Path (Join-Path $filesDir $f))) { throw "Missing file: $filesDir/$f" } }
if (-not (Get-AzContext)) { Connect-AzAccount | Out-Null }
$me = (Get-AzADUser -SignedIn).Id

# ----------------------------- Resource group --------------------------------
New-AzResourceGroup -Name $rg -Location $location -Tag $tags -Force | Out-Null
Write-Host "   + $rg"

# ----------------------------- Storage account (public access on for now) ----
$name = (Get-AzStorageAccount -ResourceGroupName $rg -ErrorAction SilentlyContinue | Select-Object -First 1).StorageAccountName
if (-not $name) {
    $name = 'stp11hn' + (Get-Random -Minimum 1000 -Maximum 9999)
    New-AzStorageAccount -ResourceGroupName $rg -Name $name -Location $location `
        -SkuName Standard_LRS -Kind StorageV2 -AccessTier Hot `
        -EnableHttpsTrafficOnly $true -MinimumTlsVersion TLS1_2 `
        -AllowBlobPublicAccess $false -AllowCrossTenantReplication $false `
        -AllowSharedKeyAccess $true -PublicNetworkAccess Enabled -Tag $tags | Out-Null
}
Write-Host "   + $name (HTTPS only, TLS 1.2, no anonymous access)"

# ----------------------------- Template: roles, container, lifecycle, PE, VM -
# publicNetworkAccess stays Enabled for the upload; it's disabled at the end.
Write-Host '   Deploying azuredeploy.json - private endpoint and VM charges start now...'
$deployment = New-AzResourceGroupDeployment -ResourceGroupName $rg -Name 'project11' `
    -TemplateFile (Join-Path $PSScriptRoot 'azuredeploy.json') `
    -TemplateParameterFile (Join-Path $PSScriptRoot 'parameters.json') `
    -storageAccountName $name -publicNetworkAccess 'Enabled' -principalId $me `
    -adminPublicKey (ConvertTo-SecureString $sshKey -AsPlainText -Force)

# ----------------------------- Upload with Entra ID (roles take a few minutes)
$ctx = New-AzStorageContext -StorageAccountName $name -UseConnectedAccount
foreach ($f in $files) {
    for ($i = 1; $i -le 20; $i++) {
        try {
            Set-AzStorageBlobContent -Context $ctx -Container $container -Blob $f `
                -File (Join-Path $filesDir $f) -Force | Out-Null
            break
        } catch { Write-Host "     role not active yet ($i/20) - waiting 15 s"; Start-Sleep -Seconds 15 }
    }
    Write-Host "   + $container/$f"
}

# ----------------------------- Close the public endpoint ---------------------
Set-AzStorageAccount -ResourceGroupName $rg -Name $name -PublicNetworkAccess Disabled | Out-Null
Write-Host '   + Public network access: Disabled (data only through the private endpoint)'

# ----------------------------- Verification ----------------------------------
Get-AzStorageAccount -ResourceGroupName $rg -Name $name |
    Select-Object StorageAccountName, EnableHttpsTrafficOnly, MinimumTlsVersion, AllowBlobPublicAccess, PublicNetworkAccess |
    Format-Table -AutoSize
Get-AzPrivateEndpoint -ResourceGroupName $rg |
    Select-Object Name, @{ n='Status'; e={ $_.PrivateLinkServiceConnections[0].PrivateLinkServiceConnectionState.Status } } |
    Format-Table -AutoSize
Write-Host "   Private file host: $($deployment.Outputs.fileHostPrivate.Value)"
Write-Host "Clean up with: Remove-AzResourceGroup -Name $rg -Force"
