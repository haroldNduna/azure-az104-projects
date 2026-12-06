// =============================================================================
// Project 11 - Storage Security (Bicep)
//
// Deploys the FINISHED design into an existing resource group in East US 2:
//   az group create --name rg-az104-project11 --location eastus2
//   az deployment group create --resource-group rg-az104-project11 \
//     --template-file main.bicep --parameters parameters.json \
//     --parameters principalId="$(az ad signed-in-user show --query id -o tsv)" \
//                  adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
//
// Builds: nsg-p11, vnet-p11 (snet-pe, snet-vm), a secure storage account
// (HTTPS only, TLS 1.2, no anonymous access, Entra auth by default, soft delete),
// private container "documents", lifecycle rule hot-cool-archive, file share
// share-p11, private endpoint for "file" + privatelink.file.core.windows.net,
// data-plane roles for YOUR user, and the test VM vm-p11 (deployVm).
//
// Files are NOT uploaded by a template (that's data, not configuration):
// upload them with deploy.sh, or deploy with publicNetworkAccess=Enabled first.
// SAS tokens are never created by templates - they're generated on demand.
//
// COST: storage ~$0; private endpoint ~$0.01/hour; DNS zone ~$0.02/day;
// VM ~$0.10/hour. deployVm=false builds everything except the VM.
// =============================================================================

@description('Azure region.')
param location string = resourceGroup().location

@description('Storage account name: 3-24 lowercase letters and numbers, globally unique.')
@minLength(3)
@maxLength(24)
param storageAccountName string = 'stp11hn${take(uniqueString(resourceGroup().id), 4)}'

@description('Public network access to the storage account. The finished design is Disabled (private endpoint only).')
@allowed([
  'Enabled'
  'Disabled'
])
param publicNetworkAccess string = 'Disabled'

@description('Object ID of the user who gets the data-plane roles (az ad signed-in-user show --query id -o tsv). Empty = no role assignments.')
param principalId string = ''

@description('Deploy the test VM vm-p11 (~$0.10/hour).')
param deployVm bool = true

@description('VM size for the test VM.')
param vmSize string = 'Standard_D2s_v3'

@description('Availability zone for the VM ("" = no zone). Standard_D2als_v6 in East US 2 may need 1 or 3.')
param vmZone string = ''

@description('Admin user name for the test VM.')
param adminUsername string = 'azureuser'

@description('SSH public key for the test VM (only Run command is used in the tests).')
@secure()
param adminPublicKey string = ''

@description('Tags applied to every resource.')
param tags object = {
  Environment: 'Lab'
  CostCenter: 'IT-Services'
  Owner: 'Harold Nduna'
  Project: 'AZ104-Project11'
}

var dnsZoneName = 'privatelink.file.${environment().suffixes.storage}'
var roleIds = {
  blobDataContributor: 'ba92f5b4-2d11-453d-a403-e96b0029c9fe' // Storage Blob Data Contributor
  fileDataPrivilegedContributor: '69566ab7-960f-475b-8e7c-b3118f30c6bd' // Storage File Data Privileged Contributor
}

// ----------------------------- Network ---------------------------------------
resource nsg 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: 'nsg-p11'
  location: location
  tags: tags
  properties: {
    securityRules: [] // default rules only: inbound from the internet is denied
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: 'vnet-p11'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.40.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'snet-pe'
        properties: {
          addressPrefix: '10.40.1.0/24'
        }
      }
      {
        name: 'snet-vm'
        properties: {
          addressPrefix: '10.40.2.0/24'
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
    ]
  }
}

// ----------------------------- Storage account -------------------------------
resource sa 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageAccountName
  location: location
  tags: tags
  kind: 'StorageV2'
  sku: {
    name: 'Standard_LRS'
  }
  properties: {
    accessTier: 'Hot'
    supportsHttpsTrafficOnly: true // secure transfer required
    minimumTlsVersion: 'TLS1_2'
    allowBlobPublicAccess: false // no anonymous access
    allowCrossTenantReplication: false
    allowSharedKeyAccess: true // lab: SMB and the portal's access-key fallback
    defaultToOAuthAuthentication: true // portal uses Entra ID for data
    publicNetworkAccess: publicNetworkAccess
    encryption: {
      keySource: 'Microsoft.Storage' // Microsoft-managed keys
      services: {
        blob: {
          enabled: true
        }
        file: {
          enabled: true
        }
      }
    }
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: sa
  name: 'default'
  properties: {
    deleteRetentionPolicy: {
      enabled: true
      days: 7
    }
    containerDeleteRetentionPolicy: {
      enabled: true
      days: 7
    }
  }
}

resource container 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobService
  name: 'documents'
  properties: {
    publicAccess: 'None'
  }
}

resource lifecycle 'Microsoft.Storage/storageAccounts/managementPolicies@2023-05-01' = {
  parent: sa
  name: 'default'
  properties: {
    policy: {
      rules: [
        {
          enabled: true
          name: 'hot-cool-archive'
          type: 'Lifecycle'
          definition: {
            actions: {
              baseBlob: {
                tierToCool: {
                  daysAfterModificationGreaterThan: 30
                }
                tierToArchive: {
                  daysAfterModificationGreaterThan: 90
                }
                delete: {
                  daysAfterModificationGreaterThan: 365
                }
              }
            }
            filters: {
              blobTypes: [
                'blockBlob'
              ]
              prefixMatch: [
                'documents/'
              ]
            }
          }
        }
      ]
    }
  }
}

resource fileService 'Microsoft.Storage/storageAccounts/fileServices@2023-05-01' = {
  parent: sa
  name: 'default'
  properties: {
    shareDeleteRetentionPolicy: {
      enabled: true
      days: 7
    }
  }
}

resource share 'Microsoft.Storage/storageAccounts/fileServices/shares@2023-05-01' = {
  parent: fileService
  name: 'share-p11'
  properties: {
    shareQuota: 5
    accessTier: 'TransactionOptimized'
  }
}

// ----------------------------- Data-plane roles for you ----------------------
resource blobRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(principalId)) {
  scope: sa
  name: guid(sa.id, principalId, roleIds.blobDataContributor)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleIds.blobDataContributor)
    principalId: principalId
    principalType: 'User'
  }
}

resource fileRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(principalId)) {
  scope: sa
  name: guid(sa.id, principalId, roleIds.fileDataPrivilegedContributor)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleIds.fileDataPrivilegedContributor)
    principalId: principalId
    principalType: 'User'
  }
}

// ----------------------------- Private endpoint + DNS ------------------------
resource dnsZone 'Microsoft.Network/privateDnsZones@2020-06-01' = {
  name: dnsZoneName
  location: 'global'
  tags: tags
}

resource dnsLink 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2020-06-01' = {
  parent: dnsZone
  name: 'link-vnet-p11'
  location: 'global'
  tags: tags
  properties: {
    registrationEnabled: false
    virtualNetwork: {
      id: vnet.id
    }
  }
}

resource pe 'Microsoft.Network/privateEndpoints@2023-11-01' = {
  name: 'pe-stp11-file'
  location: location
  tags: tags
  properties: {
    subnet: {
      id: '${vnet.id}/subnets/snet-pe'
    }
    privateLinkServiceConnections: [
      {
        name: 'pec-stp11-file'
        properties: {
          privateLinkServiceId: sa.id
          groupIds: [
            'file'
          ]
        }
      }
    ]
  }
}

resource dnsGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2023-11-01' = {
  parent: pe
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [
      {
        name: 'file'
        properties: {
          privateDnsZoneId: dnsZone.id
        }
      }
    ]
  }
}

// ----------------------------- Test VM (no public IP) ------------------------
resource nic 'Microsoft.Network/networkInterfaces@2023-11-01' = if (deployVm) {
  name: 'vm-p11-nic'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: '10.40.2.4'
          subnet: {
            id: '${vnet.id}/subnets/snet-vm'
          }
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-03-01' = if (deployVm) {
  name: 'vm-p11'
  location: location
  tags: tags
  zones: empty(vmZone) ? null : [
    vmZone
  ]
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
        offer: 'ubuntu-24_04-lts'
        sku: 'server'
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
      computerName: 'vm-p11'
      adminUsername: adminUsername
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

// ----------------------------- Outputs ---------------------------------------
output storageAccount string = sa.name
output blobEndpoint string = sa.properties.primaryEndpoints.blob
output fileHostPrivate string = '${sa.name}.${dnsZoneName}'
output privateEndpointId string = pe.id
