data "azurerm_client_config" "current" {}

# Root resource group for the Terraform deployment
resource "azurerm_resource_group" "root" {
  name     = "rg-${local.root_resource_group_name}"
  location = local.arm_location
  tags = {
    environment = local.environment
  }
}

# Azure Log Analytics workspace
resource "azurerm_log_analytics_workspace" "log_analytics" {
  name                = "law-${local.root_resource_group_name}"
  location            = azurerm_resource_group.root.location
  resource_group_name = azurerm_resource_group.root.name
  sku                 = "PerGB2018"
  tags = {
    environment = local.environment
  }
}

# Azure Application Insights on the Log Analytics workspace
resource "azurerm_application_insights" "app_insights" {
  name                = "ai-${local.root_resource_group_name}"
  location            = azurerm_resource_group.root.location
  resource_group_name = azurerm_resource_group.root.name
  depends_on          = [azurerm_log_analytics_workspace.log_analytics]
  application_type    = "web"
  tags = {
    environment = local.environment
  }
}

# Azure Key Vault for storing secrets and sensitive configuration
resource "azurerm_key_vault" "key_vault" {
  name                       = local.key_vault_name
  location                   = azurerm_resource_group.root.location
  resource_group_name        = azurerm_resource_group.root.name
  depends_on                 = [azurerm_log_analytics_workspace.log_analytics]
  sku_name                   = "standard"
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  rbac_authorization_enabled = true
  tags = {
    environment = local.environment
  }
  access_policy = []
}

# Grant the authenticated deployment service principal data-plane access to keys.
# Its existing role-assignment permissions must be inherited by this new vault.
resource "azurerm_role_assignment" "deployment_key_vault_crypto_officer" {
  scope                            = azurerm_key_vault.key_vault.id
  role_definition_name             = "Key Vault Crypto Officer"
  principal_id                     = data.azurerm_client_config.current.object_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

# A successful role-assignment write does not mean Key Vault has applied it yet.
resource "terraform_data" "key_vault_rbac_ready" {
  triggers_replace = [
    azurerm_role_assignment.deployment_key_vault_crypto_officer.id,
  ]

  provisioner "local-exec" {
    command     = "bash \"${path.module}/scripts/wait-for-key-vault-rbac.sh\""
    interpreter = ["/bin/bash", "-c"]
    environment = {
      KEY_VAULT_NAME = azurerm_key_vault.key_vault.name
    }
  }

  lifecycle {
    replace_triggered_by = [azurerm_role_assignment.deployment_key_vault_crypto_officer]
  }
}

resource "azurerm_monitor_diagnostic_setting" "key_vault" {
  name                       = "diag-${azurerm_key_vault.key_vault.name}"
  target_resource_id         = azurerm_key_vault.key_vault.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.log_analytics.id
  depends_on                 = [azurerm_key_vault.key_vault]

  enabled_log {
    category = "AuditEvent"
  }
}

# Azure Cosmos DB for globally distributed, multi-model database services
resource "azurerm_cosmosdb_account" "cosmos_db" {
  name                = "cosmos-${local.root_resource_group_name}"
  location            = azurerm_resource_group.root.location
  resource_group_name = azurerm_resource_group.root.name
  offer_type          = "Standard"
  kind                = "GlobalDocumentDB"

  consistency_policy {
    consistency_level = "Session"
  }

  geo_location {
    location          = azurerm_resource_group.root.location
    failover_priority = 0
  }
}

# Azure Foundry IQ resource
resource "azurerm_search_service" "foundry_iq" {
  name                = "fiq-${local.root_resource_group_name}"
  location            = azurerm_resource_group.root.location
  resource_group_name = azurerm_resource_group.root.name
  sku                 = "standard"
  allowed_ips         = [local.foundry_public_ip]
  depends_on          = [azurerm_log_analytics_workspace.log_analytics]
}

# Storage account for storing state and other data
resource "azurerm_storage_account" "storage_account" {
  name                     = local.storage_account_name
  resource_group_name      = azurerm_resource_group.root.name
  location                 = azurerm_resource_group.root.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  depends_on               = [azurerm_log_analytics_workspace.log_analytics]
  tags = {
    environment = local.environment
  }
}

# Azure Virtual Network for networking and connectivity between resources
resource "azurerm_virtual_network" "vnet" {
  name                = "vnet-${local.root_resource_group_name}"
  location            = azurerm_resource_group.root.location
  resource_group_name = azurerm_resource_group.root.name
  address_space       = ["10.0.0.0/16"]
  depends_on          = [azurerm_log_analytics_workspace.log_analytics]
  tags = {
    environment = local.environment
  }
}

# Azure Subnet for inbound access within the virtual network
resource "azurerm_subnet" "inbound_subnet" {
  name                 = "inbound-${local.root_resource_group_name}"
  resource_group_name  = azurerm_resource_group.root.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = ["10.0.1.0/24"]
  depends_on           = [azurerm_virtual_network.vnet]

  service_endpoint {
    service = "Microsoft.CognitiveServices"
  }
}

# Azure Subnet for outbound access within the virtual network
resource "azurerm_subnet" "outbound_subnet" {
  name                            = "outbound-${local.root_resource_group_name}"
  resource_group_name             = azurerm_resource_group.root.name
  virtual_network_name            = azurerm_virtual_network.vnet.name
  address_prefixes                = ["10.0.2.0/24"]
  depends_on                      = [azurerm_virtual_network.vnet]
  default_outbound_access_enabled = true

  service_endpoint {
    service = "Microsoft.CognitiveServices"
  }

  delegation {
    name = "function-app"

    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

# Foundry encryption key for securing sensitive data
resource "azurerm_key_vault_key" "foundry_encryption_key" {
  name         = "foundry-key-${local.root_resource_group_name}"
  key_vault_id = azurerm_key_vault.key_vault.id
  key_type     = "RSA"
  key_size     = 2048
  key_opts     = ["decrypt", "encrypt", "sign", "verify", "wrapKey", "unwrapKey"]
  depends_on   = [terraform_data.key_vault_rbac_ready]
  lifecycle {
    prevent_destroy = true
  }
  tags = {
    environment = local.environment
  }
}

# Microsoft Foundry service instance
resource "azurerm_cognitive_account" "foundry_service" {
  name                          = "fs-${local.root_resource_group_name}"
  location                      = azurerm_resource_group.root.location
  resource_group_name           = azurerm_resource_group.root.name
  kind                          = "AIServices"
  sku_name                      = "S0"
  custom_subdomain_name         = "fs-${local.root_resource_group_name}"
  project_management_enabled    = true
  public_network_access_enabled = true
  depends_on = [
    azurerm_log_analytics_workspace.log_analytics,
    azurerm_application_insights.app_insights,
    azurerm_cosmosdb_account.cosmos_db,
    azurerm_storage_account.storage_account,
    azurerm_virtual_network.vnet,
    azurerm_subnet.inbound_subnet,
    azurerm_subnet.outbound_subnet,
    azurerm_key_vault.key_vault,
    azurerm_key_vault_key.foundry_encryption_key
  ]

  identity {
    type = "SystemAssigned"
  }

  network_acls {
    default_action = "Allow"
  }
  tags = {
    environment = local.environment
  }
}

# First project in the Microsoft Foundry service
resource "azurerm_cognitive_account_project" "foundry_project" {
  name                 = "fp-${local.root_resource_group_name}"
  location             = azurerm_resource_group.root.location
  cognitive_account_id = azurerm_cognitive_account.foundry_service.id
  depends_on = [
    azurerm_cognitive_account.foundry_service
  ]
  identity {
    type = "SystemAssigned"
  }

  description = "First project in the Microsoft Foundry service"
  tags = {
    environment = local.environment
  }
}
