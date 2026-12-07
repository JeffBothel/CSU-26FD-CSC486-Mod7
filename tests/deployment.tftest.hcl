mock_provider "azurerm" {
  override_during = plan

  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "11111111-1111-1111-1111-111111111111"
      client_id       = "22222222-2222-2222-2222-222222222222"
      object_id       = "33333333-3333-3333-3333-333333333333"
      subscription_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  mock_resource "azurerm_key_vault" {
    defaults = {
      id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.KeyVault/vaults/kvtestdeploy0"
    }
  }

  mock_resource "azurerm_log_analytics_workspace" {
    defaults = {
      id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.OperationalInsights/workspaces/law-testdeploy0"
    }
  }

  mock_resource "azurerm_subnet" {
    defaults = {
      id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.Network/virtualNetworks/vnet-testdeploy0/subnets/inbound-testdeploy0"
    }
  }

  mock_resource "azurerm_cognitive_account" {
    defaults = {
      id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.CognitiveServices/accounts/fs-testdeploy0"
    }
  }

  mock_resource "azurerm_cognitive_account_project" {
    defaults = {
      id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.CognitiveServices/accounts/fs-testdeploy0/projects/fp-testdeploy0"
    }
  }

  mock_resource "azurerm_virtual_network" {
    defaults = {
      id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.Network/virtualNetworks/vnet-testdeploy0"
    }
  }

  mock_resource "azurerm_private_dns_zone" {
    defaults = {
      id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.Network/privateDnsZones/privatelink.azurewebsites.net"
    }
  }

  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-testdeploy0"
      principal_id = "55555555-5555-5555-5555-555555555555"
    }
  }
}

mock_provider "azapi" {}

variables {
  ARM_TENANT_ID            = "11111111-1111-1111-1111-111111111111"
  ARM_CLIENT_ID            = "22222222-2222-2222-2222-222222222222"
  ARM_SUBSCRIPTION_ID      = "44444444-4444-4444-4444-444444444444"
  ENVIRONMENT              = "dev"
  ROOT_RESOURCE_GROUP_NAME = "testdeploy0"
  ARM_LOCATION             = "westus3"
  FOUNDRY_PUBLIC_IP        = "203.0.113.10"
}

override_resource {
  target          = azurerm_subnet.outbound_subnet
  override_during = plan
  values = {
    id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.Network/virtualNetworks/vnet-testdeploy0/subnets/outbound-testdeploy0"
  }
}

override_resource {
  target          = azapi_resource.function_app
  override_during = plan
  values = {
    id = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/rg-testdeploy0/providers/Microsoft.Web/sites/fnc-testdeploy0"
    identity = {
      principal_id = "66666666-6666-6666-6666-666666666666"
      tenant_id    = "11111111-1111-1111-1111-111111111111"
    }
  }
}

# Use the real random provider so this catches invalid generated name lengths.
# Only local random IDs are applied; Azure resources and provisioners never run.
run "generated_names" {
  command = apply

  plan_options {
    target = [random_id.key_vault_name, random_id.storage_account_name]
  }
}

run "deployment_permissions_and_networking" {
  command = plan

  assert {
    condition     = can(regex("^[a-z0-9]{24}$", local.storage_account_name))
    error_message = "The generated storage account name must be 24 lowercase alphanumeric characters."
  }

  assert {
    condition     = azurerm_service_plan.function_app.sku_name == "FC1" && azapi_resource.function_app.body.properties.virtualNetworkSubnetId == azurerm_subnet.outbound_subnet.id
    error_message = "The Flex Consumption Function App must integrate with the outbound subnet."
  }

  assert {
    condition     = one(azurerm_subnet.outbound_subnet.delegation).service_delegation[0].name == "Microsoft.App/environments"
    error_message = "The outbound subnet must be delegated to Microsoft.App/environments."
  }

  assert {
    condition     = azapi_resource.function_app.body.properties.publicNetworkAccess == "Enabled" && azurerm_private_endpoint.function_app.subnet_id == azurerm_subnet.inbound_subnet.id && one(azurerm_private_endpoint.function_app.private_service_connection).private_connection_resource_id == azapi_resource.function_app.id
    error_message = "Public access must be enabled and the private endpoint must remain on the inbound subnet."
  }

  assert {
    condition     = azurerm_private_dns_zone.function_app.name == "privatelink.azurewebsites.net" && azurerm_private_dns_zone_virtual_network_link.function_app.virtual_network_id == azurerm_virtual_network.vnet.id && contains(one(azurerm_private_endpoint.function_app.private_dns_zone_group).private_dns_zone_ids, azurerm_private_dns_zone.function_app.id)
    error_message = "The private endpoint DNS zone must be linked to the virtual network."
  }

  assert {
    condition     = azurerm_cognitive_account.foundry_service.public_network_access_enabled && azurerm_cognitive_account.foundry_service.network_acls[0].default_action == "Allow"
    error_message = "Foundry must be reachable over the public internet."
  }

  assert {
    condition     = azurerm_role_assignment.function_app_foundry_agent_consumer.scope == azurerm_cognitive_account_project.foundry_project.id && azurerm_role_assignment.function_app_foundry_agent_consumer.principal_id == azapi_resource.function_app.identity[0].principal_id && endswith(azurerm_role_assignment.function_app_foundry_agent_consumer.role_definition_id, "/eed3b665-ab3a-47b6-8f48-c9382fb1dad6")
    error_message = "The Function App's system identity must have Foundry Agent Consumer access to the project."
  }

  assert {
    condition     = local.function_app_settings["FOUNDRY_PROJECT_ENDPOINT"] == local.foundry_project_endpoint && local.function_app_settings["FOUNDRY_AGENT_NAME"] == azapi_data_plane_resource.trading_agent.name
    error_message = "The Function App must target the configured Foundry project and agent."
  }

  assert {
    condition     = azapi_data_plane_resource.trading_agent.body.definition.model == azurerm_cognitive_deployment.trading_model.name && azurerm_cognitive_deployment.trading_model.model[0].name == "gpt-5-mini"
    error_message = "The prompt agent must use the provisioned GPT-5-mini deployment."
  }

  assert {
    condition     = azapi_resource.function_app.body.properties.functionAppConfig.deployment.storage.authentication.type == "UserAssignedIdentity" && azapi_resource.function_app.body.properties.functionAppConfig.deployment.storage.authentication.userAssignedIdentityResourceId == azurerm_user_assigned_identity.function_app_deployment.id && azurerm_role_assignment.function_app_deployment_storage.principal_id == azurerm_user_assigned_identity.function_app_deployment.principal_id && local.function_app_settings["AzureWebJobsStorage__accountName"] == azurerm_storage_account.storage_account.name && !contains(keys(local.function_app_settings), "AzureWebJobsStorage")
    error_message = "Deployment and host storage must use the configured managed identities."
  }

  assert {
    condition     = can(regex("^[a-z0-9]{24}$", local.key_vault_name))
    error_message = "The generated Key Vault name must be 24 lowercase alphanumeric characters."
  }

  assert {
    condition     = azurerm_key_vault.key_vault.rbac_authorization_enabled && length(azurerm_key_vault.key_vault.access_policy) == 0
    error_message = "The vault must use RBAC without legacy access policies."
  }

  assert {
    condition     = azurerm_role_assignment.deployment_key_vault_crypto_officer.principal_id == data.azurerm_client_config.current.object_id && azurerm_role_assignment.deployment_key_vault_crypto_officer.principal_id != var.ARM_CLIENT_ID
    error_message = "Key permissions must be granted to the authenticated principal's object ID, not its application ID."
  }

  assert {
    condition     = azurerm_role_assignment.deployment_key_vault_crypto_officer.scope == azurerm_key_vault.key_vault.id && azurerm_role_assignment.deployment_key_vault_crypto_officer.role_definition_name == "Key Vault Crypto Officer"
    error_message = "The deployment identity must have Key Vault Crypto Officer scoped to this vault."
  }

  assert {
    condition     = azurerm_role_assignment.deployment_key_vault_crypto_officer.principal_type == "ServicePrincipal" && azurerm_role_assignment.deployment_key_vault_crypto_officer.skip_service_principal_aad_check
    error_message = "The assignment must explicitly identify the service principal without requiring a directory lookup."
  }
}
