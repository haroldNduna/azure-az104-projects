// =============================================================================
// Project 12 - VM Backup & Restore (Bicep)
//
// Deploys into an existing resource group in East US 2:
//   az group create --name rg-az104-project12c --location eastus2
//   az deployment group create --resource-group rg-az104-project12c \
//     --template-file main.bicep --parameters parameters.json \
//     --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)" sshSourceIp="$(curl -4 -s ifconfig.me)"
//
// Builds: nsg-p12 (SSH from one IPv4), vnet-p12/snet-vm, vm-p12 (Ubuntu 22.04,
// Trusted Launch, test data + SHA-256 hashes written by cloud-init), the vault
// rsv-az104-p12c (LRS, soft delete Enabled - NOT Always-on, so it can be removed),
// the Enhanced policy pol-p12-enhanced, backup protection for vm-p12 and a
// staging storage account for restores.
//
// Not in the template (they're actions, not resources): Backup now, file recovery,
// Restore VM, soft delete tests - see deploy.ps1 / test-backup.sh.
//
// COST: VM ~$0.10/hour; protected instance ~$0.17/day; snapshots + vault storage: cents.
// =============================================================================

@description('Azure region.')
param location string = resourceGroup().location

@description('Your public IPv4 address - the only source allowed to SSH (curl -4 -s ifconfig.me).')
param sshSourceIp string

@description('SSH public key for azureuser (cat ~/.ssh/id_rsa.pub).')
@secure()
param adminPublicKey string

@description('Admin user name.')
param adminUsername string = 'azureuser'

@description('VM size.')
param vmSize string = 'Standard_D2s_v3'

@description('Recovery Services vault name.')
param vaultName string = 'rsv-az104-p12c'

@description('Soft delete state. Enabled can be switched off later; AlwaysON is irreversible.')
@allowed([
  'Enabled'
  'AlwaysON'
])
param softDeleteState string = 'Enabled'

@description('Staging storage account name for VM restores (3-24 lowercase letters/numbers).')
param stagingAccountName string = 'stp12stg${take(uniqueString(resourceGroup().id), 4)}'

@description('Tags applied to every resource.')
param tags object = {
  Environment: 'Lab'
  CostCenter: 'IT-Services'
  Owner: 'Harold Nduna'
  Project: 'AZ104-Project12'
}

var vmName = 'vm-p12'
var policyName = 'pol-p12-enhanced'
var containerName = 'iaasvmcontainer;iaasvmcontainerv2;${resourceGroup().name};${vmName}'
var protectedItemName = 'vm;iaasvmcontainerv2;${resourceGroup().name};${vmName}'

// cloud-init: test data, its hashes, and the file-recovery prerequisites
var cloudInit = '''#cloud-config
package_update: true
packages:
  - open-iscsi
  - lshw
  - acl
runcmd:
  - mkdir -p /home/azureuser/data
  - printf 'employee,amount\nA. Banda,4200\nT. Phiri,3900\n' > /home/azureuser/data/payroll.csv
  - sh -c 'printf "Project 12 - created %s\n" "$(date)" > /home/azureuser/data/project-notes.txt'
  - sh -c 'sha256sum /home/azureuser/data/* > /home/azureuser/data-hashes.txt'
  - chown -R azureuser:azureuser /home/azureuser/data /home/azureuser/data-hashes.txt
'''

// ----------------------------- Network ---------------------------------------
resource nsg 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: 'nsg-p12'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'Allow-SSH-MyIP'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: sshSourceIp
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '22'
        }
      }
    ]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: 'vnet-p12'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.50.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'snet-vm'
        properties: {
          addressPrefix: '10.50.1.0/24'
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
    ]
  }
}

resource pip 'Microsoft.Network/publicIPAddresses@2023-11-01' = {
  name: 'vm-p12-ip'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource nic 'Microsoft.Network/networkInterfaces@2023-11-01' = {
  name: 'vm-p12-nic'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: '10.50.1.4'
          subnet: {
            id: '${vnet.id}/subnets/snet-vm'
          }
          publicIPAddress: {
            id: pip.id
          }
        }
      }
    ]
  }
}

// ----------------------------- VM --------------------------------------------
resource vm 'Microsoft.Compute/virtualMachines@2024-03-01' = {
  name: vmName
  location: location
  tags: tags
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
    }
    osProfile: {
      computerName: vmName
      adminUsername: adminUsername
      customData: base64(cloudInit)
      linuxConfiguration: {
        disablePasswordAuthentication: true
        ssh: {
          publicKeys: [
            {
              path: '/home/${adminUsername}/.ssh/authorized_keys'
              keyData: adminPublicKey
            }
          ]
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
  }
}

resource autoShutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = {
  name: 'shutdown-computevm-${vmName}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: {
      time: '2200'
    }
    timeZoneId: 'Central European Standard Time'
    targetResourceId: vm.id
  }
}

// ----------------------------- Vault, policy, protection ---------------------
resource vault 'Microsoft.RecoveryServices/vaults@2024-04-01' = {
  name: vaultName
  location: location
  tags: tags
  sku: {
    name: 'RS0'
    tier: 'Standard'
  }
  properties: {
    publicNetworkAccess: 'Enabled'
    redundancySettings: {
      standardTierStorageRedundancy: 'LocallyRedundant' // set BEFORE anything is protected
      crossRegionRestore: 'Disabled'
    }
    securitySettings: {
      softDeleteSettings: {
        softDeleteState: softDeleteState
        enhancedSecurityState: softDeleteState == 'AlwaysON' ? 'AlwaysON' : 'Enabled'
        softDeleteRetentionPeriodInDays: 14
      }
    }
  }
}

resource policy 'Microsoft.RecoveryServices/vaults/backupPolicies@2024-04-01' = {
  parent: vault
  name: policyName
  properties: {
    backupManagementType: 'AzureIaasVM'
    policyType: 'V2' // Enhanced - required for Trusted Launch
    instantRpRetentionRangeInDays: 2
    instantRPDetails: {
      azureBackupRGNamePrefix: 'rg-az104-p12c-rp'
    }
    schedulePolicy: {
      schedulePolicyType: 'SimpleSchedulePolicyV2'
      scheduleRunFrequency: 'Daily'
      dailySchedule: {
        scheduleRunTimes: [
          '2026-01-01T22:00:00Z'
        ]
      }
    }
    retentionPolicy: {
      retentionPolicyType: 'LongTermRetentionPolicy'
      dailySchedule: {
        retentionTimes: [
          '2026-01-01T22:00:00Z'
        ]
        retentionDuration: {
          count: 7
          durationType: 'Days'
        }
      }
    }
    timeZone: 'UTC'
  }
}

#disable-next-line use-parent-property
resource protectedItem 'Microsoft.RecoveryServices/vaults/backupFabrics/protectionContainers/protectedItems@2024-04-01' = {
  name: '${vault.name}/Azure/${containerName}/${protectedItemName}'
  properties: {
    protectedItemType: 'Microsoft.Compute/virtualMachines'
    policyId: policy.id
    sourceResourceId: vm.id
  }
}

// ----------------------------- Staging storage --------------------------------
resource staging 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: stagingAccountName
  location: location
  tags: tags
  kind: 'StorageV2'
  sku: {
    name: 'Standard_LRS'
  }
  properties: {
    minimumTlsVersion: 'TLS1_2'
    allowBlobPublicAccess: false
    supportsHttpsTrafficOnly: true
  }
}

// ----------------------------- Outputs ---------------------------------------
output vmPublicIp string = pip.properties.ipAddress
output vault string = vault.name
output policyId string = policy.id
output stagingAccount string = staging.name
