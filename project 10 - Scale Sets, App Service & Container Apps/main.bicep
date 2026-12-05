// =============================================================================
// Project 10 - Scale Sets & Container Apps (Bicep)
//
// Deploys the FINISHED design into an existing resource group in East US 2:
//   az group create --name rg-az104-project10 --location eastus2
//   az deployment group create --resource-group rg-az104-project10 \
//     --template-file main.bicep --parameters parameters.json \
//     --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
//
// Needs the Microsoft.App and Microsoft.Insights resource providers registered
// (deploy.sh does it; or: az provider register --namespace Microsoft.App).
// No App Service: this subscription has 0 App Service quota (P0v3 and S1).
//
// Revision v1 gets 100% through "latest revision" here, because a template can't
// pin traffic to a revision it is creating in the same deployment. deploy.sh pins
// traffic to the named revision afterwards.
//
// COST: Container App inside the monthly free grant; scale set ~$0.10/hour PER
// instance (1-3). deployVmss=false builds only the free parts.
// =============================================================================

@description('Azure region.')
param location string = resourceGroup().location

@description('VM size for the scale set instances.')
param vmSize string = 'Standard_D2s_v3'

@description('Availability zone for the scale set ("" = no zone). D2als_v6 needs zone 1 or 3 in East US 2.')
param vmZone string = ''

@description('Admin username.')
param adminUsername string = 'azureuser'

@description('SSH public key (contents of ~/.ssh/id_rsa.pub).')
@secure()
param adminPublicKey string

@description('Deploy the VM Scale Set and its autoscale setting (charged by the hour).')
param deployVmss bool = true

@description('Tags applied to every resource.')
param tags object = {
  Environment: 'Lab'
  CostCenter: 'IT-Services'
  Owner: 'Harold Nduna'
  Project: 'AZ104-Project10'
}

var appName = 'ca-az104-p10'
var vmssName = 'vmss-az104-p10'

// ----------------------------- Network ---------------------------------------
resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-p10'
  location: location
  tags: tags
  properties: {
    securityRules: [] // default rules only: inbound from the internet is denied
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-p10'
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [ '10.30.0.0/16' ] }
    subnets: [
      {
        name: 'snet-vmss'
        properties: {
          addressPrefix: '10.30.1.0/24'
          networkSecurityGroup: { id: nsg.id }
        }
      }
    ]
  }
}

// ----------------------------- Container Apps --------------------------------
resource env 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: 'cae-az104-p10'
  location: location
  tags: tags
  properties: {
    zoneRedundant: false
    // no appLogsConfiguration = "Don't save logs" -> no Log Analytics cost
  }
}

resource app 'Microsoft.App/containerApps@2024-03-01' = {
  name: appName
  location: location
  tags: tags
  properties: {
    managedEnvironmentId: env.id
    configuration: {
      activeRevisionsMode: 'Multiple' // several revisions active -> traffic splitting
      ingress: {
        external: true
        targetPort: 80
        transport: 'auto'
        traffic: [
          {
            latestRevision: true
            weight: 100
          }
        ]
      }
    }
    template: {
      revisionSuffix: 'v1'
      containers: [
        {
          name: 'main'
          image: 'mcr.microsoft.com/k8se/quickstart:latest'
          resources: {
            cpu: json('0.25')
            memory: '0.5Gi'
          }
        }
      ]
      scale: {
        minReplicas: 0 // scale to zero = nothing billed when idle
        maxReplicas: 3
        rules: [
          {
            name: 'http-rule'
            http: { metadata: { concurrentRequests: '10' } }
          }
        ]
      }
    }
  }
}

// ----------------------------- VM Scale Set ----------------------------------
resource vmss 'Microsoft.Compute/virtualMachineScaleSets@2024-07-01' = if (deployVmss) {
  name: vmssName
  location: location
  tags: tags
  zones: empty(vmZone) ? null : [ vmZone ]
  sku: {
    name: vmSize
    capacity: 1
  }
  properties: {
    orchestrationMode: 'Flexible'
    platformFaultDomainCount: 1
    virtualMachineProfile: {
      securityProfile: {
        securityType: 'TrustedLaunch'
        uefiSettings: {
          secureBootEnabled: true
          vTpmEnabled: true
        }
      }
      osProfile: {
        computerNamePrefix: 'vmssp10'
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
          managedDisk: { storageAccountType: 'StandardSSD_LRS' }
        }
      }
      networkProfile: {
        networkApiVersion: '2020-11-01' // required for Flexible orchestration
        networkInterfaceConfigurations: [
          {
            name: 'nic-vmss-p10'
            properties: {
              primary: true
              deleteOption: 'Delete'
              ipConfigurations: [
                {
                  name: 'ipconfig1'
                  properties: {
                    subnet: { id: vnet.properties.subnets[0].id }
                    // no publicIPAddressConfiguration -> NO public IP per instance
                  }
                }
              ]
            }
          }
        ]
      }
      diagnosticsProfile: { bootDiagnostics: { enabled: true } }
    }
  }
}

// ----------------------------- Autoscale -------------------------------------
resource autoscale 'Microsoft.Insights/autoscalesettings@2022-10-01' = if (deployVmss) {
  name: 'autoscale-vmss-p10'
  location: location
  tags: tags
  properties: {
    enabled: true
    targetResourceUri: vmss.id
    profiles: [
      {
        name: 'default'
        capacity: {
          minimum: '1'
          maximum: '3'
          default: '1'
        }
        rules: [
          {
            metricTrigger: {
              metricName: 'Percentage CPU'
              metricResourceUri: vmss.id
              timeGrain: 'PT1M'
              statistic: 'Average'
              timeWindow: 'PT5M'
              timeAggregation: 'Average'
              operator: 'GreaterThan'
              threshold: 50
            }
            scaleAction: {
              direction: 'Increase'
              type: 'ChangeCount'
              value: '1'
              cooldown: 'PT5M'
            }
          }
          {
            metricTrigger: {
              metricName: 'Percentage CPU'
              metricResourceUri: vmss.id
              timeGrain: 'PT1M'
              statistic: 'Average'
              timeWindow: 'PT5M'
              timeAggregation: 'Average'
              operator: 'LessThan'
              threshold: 20
            }
            scaleAction: {
              direction: 'Decrease'
              type: 'ChangeCount'
              value: '1'
              cooldown: 'PT5M'
            }
          }
        ]
      }
    ]
  }
}

output appUrl string = 'https://${app.properties.configuration.ingress.fqdn}'
output scaleSet string = deployVmss ? vmssName : 'not deployed'
