# Service Plan for the Function App
resource "azurerm_service_plan" "function_app" {
  name                = "asp-${local.root_resource_group_name}"
  resource_group_name = azurerm_resource_group.root.name
  location            = azurerm_resource_group.root.location
  os_type             = "Linux"
  sku_name            = "FC1"
}

# Flex Consumption deployment packages require a blob container and an identity
# with storage access before the Function App is created.
resource "azurerm_storage_container" "function_app" {
  name                  = "function-deployments"
  storage_account_id    = azurerm_storage_account.storage_account.id
  container_access_type = "private"
}

resource "azurerm_user_assigned_identity" "function_app_deployment" {
  name                = "id-${local.root_resource_group_name}-function-deployment"
  resource_group_name = azurerm_resource_group.root.name
  location            = azurerm_resource_group.root.location
}

resource "azurerm_role_assignment" "function_app_deployment_storage" {
  scope                            = azurerm_storage_account.storage_account.id
  role_definition_name             = "Storage Blob Data Contributor"
  principal_id                     = azurerm_user_assigned_identity.function_app_deployment.principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

moved {
  from = azurerm_function_app_flex_consumption.function_app
  to   = azapi_resource.function_app
}

resource "azapi_resource" "function_app" {
  type      = "Microsoft.Web/sites@2024-04-01"
  name      = "fnc-${local.root_resource_group_name}"
  parent_id = azurerm_resource_group.root.id
  location  = azurerm_resource_group.root.location

  identity {
    type         = "SystemAssigned, UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.function_app_deployment.id]
  }

  body = {
    kind = "functionapp,linux"
    properties = {
      serverFarmId           = azurerm_service_plan.function_app.id
      virtualNetworkSubnetId = azurerm_subnet.outbound_subnet.id
      publicNetworkAccess    = "Enabled"
      httpsOnly              = true
      functionAppConfig = {
        deployment = {
          storage = {
            type  = "blobContainer"
            value = "${azurerm_storage_account.storage_account.primary_blob_endpoint}${azurerm_storage_container.function_app.name}"
            authentication = {
              type                           = "UserAssignedIdentity"
              userAssignedIdentityResourceId = azurerm_user_assigned_identity.function_app_deployment.id
            }
          }
        }
        runtime = {
          name    = "python"
          version = "3.14"
        }
        scaleAndConcurrency = {
          instanceMemoryMB     = 2048
          maximumInstanceCount = 100
        }
      }
      siteConfig = {
        appSettings = [
          for name, value in local.function_app_settings : {
            name  = name
            value = value
          }
        ]
      }
    }
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [azurerm_role_assignment.function_app_deployment_storage]
}

locals {
  function_app_settings = {
    APPLICATIONINSIGHTS_CONNECTION_STRING = azurerm_application_insights.app_insights.connection_string
    AzureWebJobsStorage__accountName      = azurerm_storage_account.storage_account.name
    FOUNDRY_PROJECT_ENDPOINT              = local.foundry_project_endpoint
    FOUNDRY_AGENT_NAME                    = local.foundry_agent_name
  }
}

resource "terraform_data" "function_app_storage_cleanup" {
  triggers_replace = [azapi_resource.function_app.id]

  provisioner "local-exec" {
    command = "bash \"${path.module}/scripts/remove-legacy-function-storage-setting.sh\""
    environment = {
      FUNCTION_APP_NAME = azapi_resource.function_app.name
      RESOURCE_GROUP    = azurerm_resource_group.root.name
      SUBSCRIPTION_ID   = local.arm_subscription_id
      STORAGE_ACCOUNT   = azurerm_storage_account.storage_account.name
    }
  }

  depends_on = [azurerm_role_assignment.function_app_storage]
}

output "function_app_name" {
  description = "Name of the Function App to which application code is deployed."
  value       = azapi_resource.function_app.name
}

# Private endpoint for inbound connections to the Function App
resource "azurerm_private_endpoint" "function_app" {
  name                = "pep-${local.root_resource_group_name}-function-app"
  resource_group_name = azurerm_resource_group.root.name
  location            = azurerm_resource_group.root.location
  subnet_id           = azurerm_subnet.inbound_subnet.id

  private_service_connection {
    name                           = "psc-${local.root_resource_group_name}-function-app"
    private_connection_resource_id = azapi_resource.function_app.id
    is_manual_connection           = false
    subresource_names              = ["sites"]
  }

  private_dns_zone_group {
    name                 = "function-app"
    private_dns_zone_ids = [azurerm_private_dns_zone.function_app.id]
  }
}

resource "azurerm_private_dns_zone" "function_app" {
  name                = "privatelink.azurewebsites.net"
  resource_group_name = azurerm_resource_group.root.name
}

resource "azurerm_private_dns_zone_virtual_network_link" "function_app" {
  name                = "function-app"
  private_dns_zone_id = azurerm_private_dns_zone.function_app.id
  virtual_network_id  = azurerm_virtual_network.vnet.id
}

# Configuration of the logging to the workspaces that are defined for Azure Log Analytics
resource "azurerm_monitor_diagnostic_setting" "function_app" {
  name                       = "diag-${local.root_resource_group_name}-function-app"
  target_resource_id         = azapi_resource.function_app.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.log_analytics.id

  enabled_log {
    category = "FunctionAppLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}

# Connection settings to connect the Azure Function to the storage account in this lab build out
resource "azurerm_role_assignment" "function_app_storage" {
  for_each = toset([
    "Storage Blob Data Owner",
    "Storage Queue Data Contributor",
    "Storage Table Data Contributor",
  ])

  scope                            = azurerm_storage_account.storage_account.id
  role_definition_name             = each.value
  principal_id                     = azapi_resource.function_app.identity[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}