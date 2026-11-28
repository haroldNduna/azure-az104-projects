// =============================================================================
// Project 07 - Hub-Spoke Peering, Route Table & Bastion (Bicep)
//
// Deploys the FINISHED design (route tables attached, IP forwarding on) into
// an existing resource group in East US 2:
//   az group create --name rg-az104-project07 --location eastus2
//   az deployment group create --resource-group rg-az104-project07 \
//     --template-file main.bicep --parameters parameters.json \
//     --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
//
// Bastion is OFF by default (it bills ~$0.20/hour). Add deployBastion=true to
// include it. Redeploying with false does NOT remove it (incremental mode) -
// delete it with ./bastion.sh delete.
// =============================================================================

@description('Azure region.')
param location string = resourceGroup().location

@description('VM size for all three VMs (non-zonal).')
param vmSize string = 'Standard_D2s_v3'

@description('Admin username.')
param adminUsername string = 'azureuser'

@description('SSH public key (contents of ~/.ssh/id_rsa.pub).')
@secure()
param adminPublicKey string

@description('Deploy Azure Bastion (Basic) in the hub. Costs ~$0.20/hour while it exists.')
param deployBastion bool = false

@description('Daily auto-shutdown time (24h).')
param shutdownTime string = '2200'

@description('Time zone for auto-shutdown.')
param timeZoneId string = 'Central European Standard Time'

@description('Tags applied to every resource.')
param tags object = {
  Environment: 'Lab'
  CostCenter: 'IT-Services'
  Owner: 'Harold Nduna'
  Project: 'AZ104-Project07'
}

var routerIp = '10.0.1.4'
var bastionPrefix = '10.0.254.0/26'

// ----------------------------- NSGs (same rules on all three) ----------------
var nsgRules = [
  {
    name: 'Allow-ICMP-Internal'
    properties: {
      priority: 100
      direction: 'Inbound'
      access: 'Allow'
      protocol: 'Icmp'
      sourceAddressPrefix: '10.0.0.0/8'
      sourcePortRange: '*'
      destinationAddressPrefix: '*'
      destinationPortRange: '*'
      description: 'Ping between hub and spokes (forwarded packets keep their original source)'
    }
  }
  {
    name: 'Allow-SSH-Bastion'
    properties: {
      priority: 110
      direction: 'Inbound'
      access: 'Allow'
      protocol: 'Tcp'
      sourceAddressPrefix: bastionPrefix
      sourcePortRange: '*'
      destinationAddressPrefix: '*'
      destinationPortRange: '22'
    }
  }
  {
    name: 'Deny-VNet-Inbound'
    properties: {
      priority: 4000
      direction: 'Inbound'
      access: 'Deny'
      protocol: '*'
      sourceAddressPrefix: 'VirtualNetwork'
      sourcePortRange: '*'
      destinationAddressPrefix: '*'
      destinationPortRange: '*'
    }
  }
]

resource nsgs 'Microsoft.Network/networkSecurityGroups@2024-05-01' = [for n in ['nsg-hub', 'nsg-spoke1', 'nsg-spoke2']: {
  name: n
  location: location
  tags: tags
  properties: {
    securityRules: nsgRules
  }
}]

// ----------------------------- Route tables ----------------------------------
resource rtSpoke1 'Microsoft.Network/routeTables@2024-05-01' = {
  name: 'rt-spoke1'
  location: location
  tags: tags
  properties: {
    disableBgpRoutePropagation: false
    routes: [
      {
        name: 'to-spoke2-via-hub'
        properties: {
          addressPrefix: '10.20.0.0/16'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: routerIp
        }
      }
    ]
  }
}

resource rtSpoke2 'Microsoft.Network/routeTables@2024-05-01' = {
  name: 'rt-spoke2'
  location: location
  tags: tags
  properties: {
    disableBgpRoutePropagation: false
    routes: [
      {
        name: 'to-spoke1-via-hub'
        properties: {
          addressPrefix: '10.10.0.0/16'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: routerIp
        }
      }
    ]
  }
}

// ----------------------------- VNets -----------------------------------------
resource vnetHub 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-hub'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.0.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'snet-shared'
        properties: {
          addressPrefix: '10.0.1.0/24'
          networkSecurityGroup: { id: nsgs[0].id }
          defaultOutboundAccess: false
        }
      }
      {
        name: 'AzureBastionSubnet'
        properties: {
          addressPrefix: bastionPrefix
        }
      }
    ]
  }
}

resource vnetSpoke1 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-spoke1'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.10.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'snet-workload'
        properties: {
          addressPrefix: '10.10.1.0/24'
          networkSecurityGroup: { id: nsgs[1].id }
          routeTable: { id: rtSpoke1.id }
          defaultOutboundAccess: false
        }
      }
    ]
  }
}

resource vnetSpoke2 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-spoke2'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.20.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'snet-workload'
        properties: {
          addressPrefix: '10.20.1.0/24'
          networkSecurityGroup: { id: nsgs[2].id }
          routeTable: { id: rtSpoke2.id }
          defaultOutboundAccess: false
        }
      }
    ]
  }
}

// ----------------------------- Peerings (hub <-> each spoke only) ------------
var peeringProps = {
  allowVirtualNetworkAccess: true
  allowForwardedTraffic: true
  allowGatewayTransit: false
  useRemoteGateways: false
}

resource peerHubToSpoke1 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = {
  parent: vnetHub
  name: 'peer-hub-to-spoke1'
  properties: union(peeringProps, { remoteVirtualNetwork: { id: vnetSpoke1.id } })
}

resource peerSpoke1ToHub 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = {
  parent: vnetSpoke1
  name: 'peer-spoke1-to-hub'
  properties: union(peeringProps, { remoteVirtualNetwork: { id: vnetHub.id } })
}

resource peerHubToSpoke2 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = {
  parent: vnetHub
  name: 'peer-hub-to-spoke2'
  properties: union(peeringProps, { remoteVirtualNetwork: { id: vnetSpoke2.id } })
  dependsOn: [
    peerHubToSpoke1 // peerings on the same VNet are applied one at a time
  ]
}

resource peerSpoke2ToHub 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = {
  parent: vnetSpoke2
  name: 'peer-spoke2-to-hub'
  properties: union(peeringProps, { remoteVirtualNetwork: { id: vnetHub.id } })
}

// ----------------------------- NICs + VMs ------------------------------------
var vms = [
  {
    name: 'vm-router'
    subnetId: '${vnetHub.id}/subnets/snet-shared'
    ip: routerIp
    ipForwarding: true
    customData: loadFileAsBase64('scripts/cloud-init-router.yaml')
  }
  {
    name: 'vm-spoke1'
    subnetId: '${vnetSpoke1.id}/subnets/snet-workload'
    ip: '10.10.1.4'
    ipForwarding: false
    customData: ''
  }
  {
    name: 'vm-spoke2'
    subnetId: '${vnetSpoke2.id}/subnets/snet-workload'
    ip: '10.20.1.4'
    ipForwarding: false
    customData: ''
  }
]

resource nics 'Microsoft.Network/networkInterfaces@2024-05-01' = [for vm in vms: {
  name: 'nic-${vm.name}'
  location: location
  tags: tags
  properties: {
    enableIPForwarding: vm.ipForwarding // the Azure half of "be a router"
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: { id: vm.subnetId }
          privateIPAllocationMethod: 'Static'
          privateIPAddress: vm.ip
        }
      }
    ]
  }
}]

resource virtualMachines 'Microsoft.Compute/virtualMachines@2024-07-01' = [for (vm, i) in vms: {
  name: vm.name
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
        offer: 'ubuntu-24_04-lts'
        sku: 'server'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'Standard_LRS'
        }
      }
    }
    osProfile: {
      computerName: vm.name
      adminUsername: adminUsername
      customData: empty(vm.customData) ? null : vm.customData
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
          id: nics[i].id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}]

resource shutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = [for (vm, i) in vms: {
  name: 'shutdown-computevm-${vm.name}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: {
      time: shutdownTime
    }
    timeZoneId: timeZoneId
    targetResourceId: virtualMachines[i].id
  }
}]

// ----------------------------- Bastion (optional) ----------------------------
// Bastion and its public IP MUST use the same zone configuration.
resource pipBastion 'Microsoft.Network/publicIPAddresses@2024-05-01' = if (deployBastion) {
  name: 'pip-bastion'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  zones: [
    '1'
  ]
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource bastion 'Microsoft.Network/bastionHosts@2024-05-01' = if (deployBastion) {
  name: 'bas-hub'
  location: location
  tags: tags
  sku: {
    name: 'Basic'
  }
  zones: [
    '1'
  ]
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: { id: '${vnetHub.id}/subnets/AzureBastionSubnet' }
          publicIPAddress: { id: pipBastion.id }
        }
      }
    ]
  }
}

output routerIp string = routerIp
output bastionDeployed bool = deployBastion
