// =============================================================================
// Project 14 - Application Gateway with WAF (Bicep)
//
// Deploys the finished design into an existing resource group in East US 2:
//   az group create --name rg-az104-project14 --location eastus2
//   az deployment group create --resource-group rg-az104-project14 \
//     --template-file main.bicep --parameters parameters.json \
//     --parameters adminPublicKey="$(cat ~/.ssh/id_rsa.pub)"
//
// Uses the same names as the portal build (pool-images, bs-http,
// listener-http, rule-http...). The CLI build uses the CLI's default names.
//
// COST: the Application Gateway (WAF_v2) bills ~$0.45/hour + capacity units
// from the moment it exists. Delete the resource group straight after testing.
// =============================================================================

@description('Azure region.')
param location string = resourceGroup().location

@description('VM size for both web servers.')
param vmSize string = 'Standard_D2s_v3'

@description('Availability zone for the VMs ("" = no zone). Some sizes in East US 2 need a zone.')
param vmZone string = ''

@description('Admin username.')
param adminUsername string = 'azureuser'

@description('SSH public key (contents of ~/.ssh/id_rsa.pub).')
@secure()
param adminPublicKey string

@description('WAF mode: Prevention blocks attacks, Detection only logs them.')
@allowed([
  'Prevention'
  'Detection'
])
param wafMode string = 'Prevention'

@description('Daily auto-shutdown time (24h).')
param shutdownTime string = '2200'

@description('Time zone for auto-shutdown.')
param timeZoneId string = 'Central European Standard Time'

@description('Tags applied to every resource.')
param tags object = {
  Environment: 'Lab'
  CostCenter: 'IT-Services'
  Owner: 'Harold Nduna'
  Project: 'AZ104-Project14'
}

var agwName = 'agw-p14'
var appGwSubnetPrefix = '10.14.0.0/24'
var isV6 = endsWith(vmSize, '_v6')

// ----------------------------- NSG -------------------------------------------
resource nsgWeb 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-web'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'Allow-HTTP-From-AppGw'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: appGwSubnetPrefix // only the gateway's subnet
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '80'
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
  }
}

// ----------------------------- VNet ------------------------------------------
resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-p14'
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [ '10.14.0.0/16' ] }
    subnets: [
      {
        name: 'snet-appgw' // dedicated to the Application Gateway
        properties: { addressPrefix: appGwSubnetPrefix }
      }
      {
        name: 'snet-web'
        properties: {
          addressPrefix: '10.14.1.0/24'
          networkSecurityGroup: { id: nsgWeb.id }
          defaultOutboundAccess: false // private subnet
        }
      }
    ]
  }
}

var appGwSubnetId = resourceId('Microsoft.Network/virtualNetworks/subnets', vnet.name, 'snet-appgw')
var webSubnetId = resourceId('Microsoft.Network/virtualNetworks/subnets', vnet.name, 'snet-web')

// ----------------------------- WAF policy ------------------------------------
resource wafPolicy 'Microsoft.Network/ApplicationGatewayWebApplicationFirewallPolicies@2024-05-01' = {
  name: 'wafp-p14'
  location: location
  tags: tags
  properties: {
    policySettings: {
      state: 'Enabled'
      mode: wafMode
      requestBodyCheck: true
      maxRequestBodySizeInKb: 128
      fileUploadLimitInMb: 100
    }
    managedRules: {
      managedRuleSets: [
        {
          ruleSetType: 'Microsoft_DefaultRuleSet'
          ruleSetVersion: '2.1'
        }
      ]
    }
    customRules: [
      {
        name: 'BlockBadBot'
        priority: 10 // custom rules run before managed rules; lowest number first
        ruleType: 'MatchRule'
        action: 'Block'
        state: 'Enabled'
        matchConditions: [
          {
            matchVariables: [
              {
                variableName: 'RequestHeaders'
                selector: 'User-Agent'
              }
            ]
            operator: 'Contains'
            negationConditon: false // (sic) - the API's own spelling
            transforms: [ 'Lowercase' ] // applied to the REQUEST, so the value must be lowercase
            matchValues: [ 'badbot' ]
          }
        ]
      }
    ]
  }
}

// ----------------------------- Web server VMs --------------------------------
var vms = [
  { name: 'vm-images', ip: '10.14.1.4' }
  { name: 'vm-api', ip: '10.14.1.5' }
]

resource nics 'Microsoft.Network/networkInterfaces@2024-05-01' = [for vm in vms: {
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
          subnet: { id: webSubnetId }
          // no public IP - the gateway is the only way in
        }
      }
    ]
  }
}]

resource virtualMachines 'Microsoft.Compute/virtualMachines@2024-07-01' = [for (vm, i) in vms: {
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
        managedDisk: { storageAccountType: 'Standard_LRS' }
      }
    }
    osProfile: {
      computerName: vm.name
      adminUsername: adminUsername
      customData: loadFileAsBase64('scripts/cloud-init-web.yaml')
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
}]

resource shutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = [for (vm, i) in vms: {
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

// ----------------------------- Public IP -------------------------------------
resource pip 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-appgw'
  location: location
  tags: tags
  sku: { name: 'Standard' }
  zones: [ '1', '2', '3' ] // must match the gateway's zones
  properties: { publicIPAllocationMethod: 'Static' }
}

// ----------------------------- Application Gateway ---------------------------
var agwId = resourceId('Microsoft.Network/applicationGateways', agwName)

resource agw 'Microsoft.Network/applicationGateways@2024-05-01' = {
  name: agwName
  location: location
  tags: tags
  zones: [ '1', '2', '3' ]
  properties: {
    sku: {
      name: 'WAF_v2'
      tier: 'WAF_v2'
    }
    autoscaleConfiguration: {
      minCapacity: 0
      maxCapacity: 2
    }
    firewallPolicy: { id: wafPolicy.id }
    gatewayIPConfigurations: [
      {
        name: 'appGatewayIpConfig'
        properties: { subnet: { id: appGwSubnetId } }
      }
    ]
    frontendIPConfigurations: [
      {
        name: 'appGwPublicFrontendIpIPv4'
        properties: { publicIPAddress: { id: pip.id } }
      }
    ]
    frontendPorts: [
      {
        name: 'port_80'
        properties: { port: 80 }
      }
    ]
    backendAddressPools: [
      {
        name: 'pool-images'
        properties: { backendAddresses: [ { ipAddress: '10.14.1.4' } ] }
      }
      {
        name: 'pool-api'
        properties: { backendAddresses: [ { ipAddress: '10.14.1.5' } ] }
      }
    ]
    backendHttpSettingsCollection: [
      {
        name: 'bs-http'
        properties: {
          port: 80
          protocol: 'Http'
          cookieBasedAffinity: 'Disabled'
          requestTimeout: 20
          pickHostNameFromBackendAddress: false
        }
      }
    ]
    httpListeners: [
      {
        name: 'listener-http'
        properties: {
          frontendIPConfiguration: { id: '${agwId}/frontendIPConfigurations/appGwPublicFrontendIpIPv4' }
          frontendPort: { id: '${agwId}/frontendPorts/port_80' }
          protocol: 'Http'
        }
      }
    ]
    urlPathMaps: [
      {
        name: 'rule-http'
        properties: {
          // anything that doesn't match a path below goes here
          defaultBackendAddressPool: { id: '${agwId}/backendAddressPools/pool-images' }
          defaultBackendHttpSettings: { id: '${agwId}/backendHttpSettingsCollection/bs-http' }
          pathRules: [
            {
              name: 'target-images'
              properties: {
                paths: [ '/images/*' ]
                backendAddressPool: { id: '${agwId}/backendAddressPools/pool-images' }
                backendHttpSettings: { id: '${agwId}/backendHttpSettingsCollection/bs-http' }
              }
            }
            {
              name: 'target-api'
              properties: {
                paths: [ '/api/*' ]
                backendAddressPool: { id: '${agwId}/backendAddressPools/pool-api' }
                backendHttpSettings: { id: '${agwId}/backendHttpSettingsCollection/bs-http' }
              }
            }
          ]
        }
      }
    ]
    requestRoutingRules: [
      {
        name: 'rule-http'
        properties: {
          ruleType: 'PathBasedRouting'
          priority: 100
          httpListener: { id: '${agwId}/httpListeners/listener-http' }
          urlPathMap: { id: '${agwId}/urlPathMaps/rule-http' }
        }
      }
    ]
  }
}

output gatewayPublicIp string = pip.properties.ipAddress
output testUrls array = [
  'http://${pip.properties.ipAddress}/'
  'http://${pip.properties.ipAddress}/images/'
  'http://${pip.properties.ipAddress}/api/'
]
