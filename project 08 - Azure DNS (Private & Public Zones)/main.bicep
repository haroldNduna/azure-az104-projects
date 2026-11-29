// =============================================================================
// Project 08 - Azure DNS (Private & Public Zones) (Bicep)
//
// Deploys the FINISHED design into an existing resource group in East US 2:
//   az group create --name rg-az104-project08 --location eastus2
//   az deployment group create --resource-group rg-az104-project08 \
//     --template-file main.bicep --parameters parameters.json \
//     --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
//
// Finished = all three VNets linked to the private zone (hub + spoke1 with
// auto-registration, spoke2 resolution only) plus the manual records web and db.
// The CLI build (deploy.sh) starts with spoke1 UNLINKED so test-dns.sh can
// prove the before/after.
//
// COST: VMs ~$0.10/hour each; each DNS zone ~$0.50/month charged per day.
// deployVms=false builds only the free / cents-per-day parts.
// =============================================================================

@description('Azure region for VNets, NSG and VMs (DNS zones are always global).')
param location string = resourceGroup().location

@description('Public zone - a made-up domain you do NOT own.')
param publicZoneName string = 'haroldnduna-az104lab.com'

@description('Private zone name.')
param privateZoneName string = 'az104.internal'

@description('Deploy the two test VMs (charged by the hour).')
param deployVms bool = true

@description('VM size for both VMs.')
param vmSize string = 'Standard_D2s_v3'

@description('Availability zone for the VMs ("" = no zone). Some sizes in East US 2 need a zone.')
param vmZone string = ''

@description('Admin username.')
param adminUsername string = 'azureuser'

@description('SSH public key (contents of ~/.ssh/id_rsa.pub).')
@secure()
param adminPublicKey string

@description('Daily auto-shutdown time (24h).')
param shutdownTime string = '2200'

@description('Time zone for auto-shutdown.')
param timeZoneId string = 'Central European Standard Time'

@description('Tags applied to every resource.')
param tags object = {
  Environment: 'Lab'
  CostCenter: 'IT-Services'
  Owner: 'Harold Nduna'
  Project: 'AZ104-Project08'
}

var isV6 = endsWith(vmSize, '_v6')
var vnets = [
  { name: 'vnet-hub', space: '10.0.0.0/16', subnet: 'snet-shared', prefix: '10.0.1.0/24', link: 'link-hub', register: true }
  { name: 'vnet-spoke1', space: '10.10.0.0/16', subnet: 'snet-workload', prefix: '10.10.1.0/24', link: 'link-spoke1', register: true }
  { name: 'vnet-spoke2', space: '10.20.0.0/16', subnet: 'snet-workload', prefix: '10.20.1.0/24', link: 'link-spoke2', register: false }
]
var vms = [
  { name: 'vm-hub', vnet: 0, ip: '10.0.1.4' }
  { name: 'vm-spoke1', vnet: 1, ip: '10.10.1.4' }
]

// ----------------------------- NSG -------------------------------------------
resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-p08'
  location: location
  tags: tags
  properties: {
    securityRules: [] // default rules only: AllowVnetInBound also covers peered VNets
  }
}

// ----------------------------- VNets -----------------------------------------
resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = [for v in vnets: {
  name: v.name
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [ v.space ] }
    subnets: [
      {
        name: v.subnet
        properties: {
          addressPrefix: v.prefix
          networkSecurityGroup: { id: nsg.id }
        }
      }
    ]
  }
}]

// ----------------------------- Peerings (one per direction) ------------------
resource hubToSpoke 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = [for i in range(1, 2): {
  parent: vnet[0]
  name: 'peer-hub-to-spoke${i}'
  properties: {
    remoteVirtualNetwork: { id: vnet[i].id }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: false // no router in this project - VMs talk directly
    allowGatewayTransit: false
    useRemoteGateways: false
  }
}]

resource spokeToHub 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-05-01' = [for i in range(1, 2): {
  parent: vnet[i]
  name: 'peer-spoke${i}-to-hub'
  properties: {
    remoteVirtualNetwork: { id: vnet[0].id }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: false
    allowGatewayTransit: false
    useRemoteGateways: false
  }
}]

// ----------------------------- Public DNS zone -------------------------------
resource publicZone 'Microsoft.Network/dnsZones@2018-05-01' = {
  name: publicZoneName
  location: 'global'
  tags: tags
}

resource wwwA 'Microsoft.Network/dnsZones/A@2018-05-01' = {
  parent: publicZone
  name: 'www'
  properties: {
    TTL: 3600
    ARecords: [ { ipv4Address: '203.0.113.10' } ] // documentation-only address (TEST-NET-3)
  }
}

resource appCname 'Microsoft.Network/dnsZones/CNAME@2018-05-01' = {
  parent: publicZone
  name: 'app'
  properties: {
    TTL: 3600
    CNAMERecord: { cname: 'www.${publicZoneName}' }
  }
}

resource apexTxt 'Microsoft.Network/dnsZones/TXT@2018-05-01' = {
  parent: publicZone
  name: '@'
  properties: {
    TTL: 3600
    TXTRecords: [ { value: [ 'az104-project08-verification' ] } ]
  }
}

// ----------------------------- Private DNS zone ------------------------------
resource privateZone 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: privateZoneName
  location: 'global'
  tags: tags
}

resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (v, i) in vnets: {
  parent: privateZone
  name: v.link
  location: 'global'
  tags: tags
  properties: {
    virtualNetwork: { id: vnet[i].id }
    registrationEnabled: v.register // a VNet can have only ONE registration-enabled zone
  }
}]

resource webCname 'Microsoft.Network/privateDnsZones/CNAME@2024-06-01' = {
  parent: privateZone
  name: 'web'
  properties: {
    ttl: 3600
    cnameRecord: { cname: 'vm-hub.${privateZoneName}' }
  }
}

resource dbA 'Microsoft.Network/privateDnsZones/A@2024-06-01' = {
  parent: privateZone
  name: 'db'
  properties: {
    ttl: 3600
    aRecords: [ { ipv4Address: '10.20.1.10' } ] // manual record - spoke2 has no auto-registration
  }
}

// ----------------------------- VMs -------------------------------------------
resource nics 'Microsoft.Network/networkInterfaces@2024-05-01' = [for vm in vms: if (deployVms) {
  name: 'nic-${vm.name}'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: vm.ip
          subnet: { id: vnet[vm.vnet].properties.subnets[0].id }
          // no public IP - tests use Run command
        }
      }
    ]
  }
}]

resource virtualMachines 'Microsoft.Compute/virtualMachines@2024-07-01' = [for (vm, i) in vms: if (deployVms) {
  name: vm.name
  location: location
  tags: tags
  zones: empty(vmZone) ? null : [ vmZone ]
  properties: {
    hardwareProfile: { vmSize: vmSize }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    storageProfile: {
      diskControllerType: isV6 ? 'NVMe' : null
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
    osProfile: {
      computerName: vm.name // this hostname becomes the auto-registered DNS name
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
          id: nics[i].id
          properties: { deleteOption: 'Delete' }
        }
      ]
    }
    diagnosticsProfile: { bootDiagnostics: { enabled: true } }
  }
  dependsOn: [
    links // link first, so each VM registers as soon as it boots
  ]
}]

resource shutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = [for (vm, i) in vms: if (deployVms) {
  name: 'shutdown-computevm-${vm.name}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: { time: shutdownTime }
    timeZoneId: timeZoneId
    targetResourceId: virtualMachines[i].id
    notificationSettings: { status: 'Disabled' }
  }
}]

output publicNameServers array = publicZone.properties.nameServers
output testCommands array = [
  'nslookup www.${publicZoneName} ${publicZone.properties.nameServers[0]}'
  'az vm run-command invoke -g ${resourceGroup().name} -n vm-spoke1 --command-id RunShellScript --scripts "resolvectl query vm-hub.${privateZoneName}"'
]
