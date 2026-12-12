targetScope = 'resourceGroup'

@description('Name of the existing Azure API Management (Consumption tier) service.')
param apimServiceName string = 'apim-task19-AZ'

@description('Key Vault secret URI for the gateway shared secret header (without version to auto-rotate).')
param gatewaySecretUri string = 'https://kv-task19-az.vault.azure.net/secrets/gateway-secret-header'

@description('Optional Client ID of a User-Assigned Managed Identity for Key Vault access. Leave empty to use System-Assigned Managed Identity.')
param keyVaultIdentityClientId string = ''

@description('Backend service base URL for the Tasks API.')
param backendUrl string = 'https://apim-cloud-gateway-backend.onrender.com'

@description('Optional flag to attach policies/gateway-security-and-resilience.xml at the Tasks API scope.')
param applyApiGatewayPolicy bool = false

// Reference existing APIM service (Consumption tier in IBA / eastasia)
resource apim 'Microsoft.ApiManagement/service@2023-05-01' existing = {
  name: apimServiceName
}

// Key Vault-backed Named Value for Zero-Trust backend secret header injection
resource gatewaySecretNamedValue 'Microsoft.ApiManagement/service/namedValues@2023-05-01' = {
  parent: apim
  name: 'gateway-secret-header'
  properties: {
    displayName: 'gateway-secret-header'
    secret: true
    keyVault: empty(keyVaultIdentityClientId)
      ? {
          secretIdentifier: gatewaySecretUri
        }
      : {
          secretIdentifier: gatewaySecretUri
          identityClientId: keyVaultIdentityClientId
        }
  }
}

// Product: Starter Tier (3 calls per 60 seconds)
resource starterTierProduct 'Microsoft.ApiManagement/service/products@2023-05-01' = {
  parent: apim
  name: 'starter-tier'
  properties: {
    displayName: 'Starter Tier'
    description: 'Starter subscription tier with 3 calls per 60 seconds rate limit.'
    subscriptionRequired: true
    approvalRequired: false
    state: 'published'
  }
}

resource starterTierPolicy 'Microsoft.ApiManagement/service/products/policies@2023-05-01' = {
  parent: starterTierProduct
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: '''<policies>
    <inbound>
        <base />
        <rate-limit calls="3" renewal-period="60" />
    </inbound>
    <backend>
        <base />
    </backend>
    <outbound>
        <base />
    </outbound>
    <on-error>
        <base />
    </on-error>
</policies>'''
  }
}

// Product: Pro Tier (20 calls per 60 seconds)
resource proTierProduct 'Microsoft.ApiManagement/service/products@2023-05-01' = {
  parent: apim
  name: 'pro-tier'
  properties: {
    displayName: 'Pro Tier'
    description: 'Pro subscription tier with 20 calls per 60 seconds rate limit.'
    subscriptionRequired: true
    approvalRequired: false
    state: 'published'
  }
}

resource proTierPolicy 'Microsoft.ApiManagement/service/products/policies@2023-05-01' = {
  parent: proTierProduct
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: '''<policies>
    <inbound>
        <base />
        <rate-limit calls="20" renewal-period="60" />
    </inbound>
    <backend>
        <base />
    </backend>
    <outbound>
        <base />
    </outbound>
    <on-error>
        <base />
    </on-error>
</policies>'''
  }
}

// API: tasks-api
resource tasksApi 'Microsoft.ApiManagement/service/apis@2023-05-01' = {
  parent: apim
  name: 'tasks-api'
  properties: {
    displayName: 'Cloud Gateway Tasks API'
    description: 'Cloud Gateway Tasks API and Admin Audit API routed through APIM.'
    path: 'tasks-api'
    serviceUrl: backendUrl
    protocols: [
      'https'
    ]
    subscriptionRequired: true
    subscriptionKeyParameterNames: {
      header: 'Ocp-Apim-Subscription-Key'
      query: 'subscription-key'
    }
  }
}

// Associate tasks-api with Starter Tier and Pro Tier products
resource starterTierTasksApi 'Microsoft.ApiManagement/service/products/apis@2023-05-01' = {
  parent: starterTierProduct
  name: tasksApi.name
}

resource proTierTasksApi 'Microsoft.ApiManagement/service/products/apis@2023-05-01' = {
  parent: proTierProduct
  name: tasksApi.name
}

// Operation: GET /tasks
resource getTasksOperation 'Microsoft.ApiManagement/service/apis/operations@2023-05-01' = {
  parent: tasksApi
  name: 'get-tasks'
  properties: {
    displayName: 'Get Tasks'
    method: 'GET'
    urlTemplate: '/tasks'
    description: 'List tasks from the backend service.'
  }
}

// Operation: GET /admin/audit
resource getAdminAuditOperation 'Microsoft.ApiManagement/service/apis/operations@2023-05-01' = {
  parent: tasksApi
  name: 'get-admin-audit'
  properties: {
    displayName: 'Get Admin Audit'
    method: 'GET'
    urlTemplate: '/admin/audit'
    description: 'Retrieve admin audit records. Requires a valid Entra ID JWT with the Admin.Audit role.'
  }
}

// Operation-level policy: Entra ID JWT validation on GET /admin/audit
resource getAdminAuditPolicy 'Microsoft.ApiManagement/service/apis/operations/policies@2023-05-01' = {
  parent: getAdminAuditOperation
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('policies/admin-audit-jwt.xml')
  }
}

// Optional API-level policy: Zero-Trust secret header injection, outbound hardening, and scoped 503 fallback.
// Enable by deploying with `-p applyApiGatewayPolicy=true` (or apply at All-APIs global scope if preferred).
resource tasksApiGatewayPolicy 'Microsoft.ApiManagement/service/apis/policies@2023-05-01' = if (applyApiGatewayPolicy) {
  parent: tasksApi
  name: 'policy'
  dependsOn: [
    gatewaySecretNamedValue
  ]
  properties: {
    format: 'rawxml'
    value: loadTextContent('policies/gateway-security-and-resilience.xml')
  }
}

output apimGatewayUrl string = apim.properties.gatewayUrl
output tasksApiEndpoint string = '${apim.properties.gatewayUrl}/${tasksApi.properties.path}'
output namedValueResourceId string = gatewaySecretNamedValue.id
