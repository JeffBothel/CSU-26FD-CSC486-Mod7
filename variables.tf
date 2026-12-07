# Configuration for the Azure provider
variable "ARM_TENANT_ID" {
  description = "Targeting of the Azure tenant that resources will be applied to."
  type        = string

  validation {
    condition     = can(regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$", trimspace(var.ARM_TENANT_ID)))
    error_message = "The tenant value must be a valid Azure tenant ID in GUID format."
  }
}

variable "ARM_CLIENT_ID" {
  description = "Targeting of the Azure client that resources will be applied to."
  type        = string

  validation {
    condition     = can(regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$", trimspace(var.ARM_CLIENT_ID)))
    error_message = "The client value must be a valid Azure client ID in GUID format."
  }
}

variable "ARM_SUBSCRIPTION_ID" {
  description = "Targeting of the Azure subscription that resources will be applied to."
  type        = string

  validation {
    condition     = can(regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$", trimspace(var.ARM_SUBSCRIPTION_ID)))
    error_message = "The subscription value must be a valid Azure subscription ID in GUID format."
  }
}

# Environment that is being targeted for the deployment
variable "ENVIRONMENT" {
  description = "The environment that is being targeted for the deployment (e.g., dev, prod)."
  type        = string
  validation {
    condition     = contains(["dev", "test", "prod"], lower(trimspace(var.ENVIRONMENT)))
    error_message = "The environment must be either 'dev', 'test' or 'prod'."
  }
}

# Configuration for the root resource group of the Terraform deployment
variable "ROOT_RESOURCE_GROUP_NAME" {
  description = "The name of the root resource group where resources will be applied."
  type        = string
}

# Configuration for the Azure location where resources are going to be applied
variable "ARM_LOCATION" {
  description = "The Azure location where resources will be applied."
  type        = string

  # This is intentionally a conservative allowlist. Keep it synchronized with
  # Microsoft's current Microsoft Foundry regional feature-availability docs.
  validation {
    condition = contains([
      "australiaeast",
      "canadacentral",
      "eastus",
      "eastus2",
      "francecentral",
      "japaneast",
      "koreacentral",
      "northcentralus",
      "norwayeast",
      "southcentralus",
      "southeastasia",
      "swedencentral",
      "switzerlandnorth",
      "uksouth",
      "westeurope",
      "westus",
      "westus2",
      "westus3",
    ], lower(trimspace(var.ARM_LOCATION)))
    error_message = "ARM_LOCATION must be a region verified to provide the full Microsoft Foundry feature set. Check Microsoft's current regional availability before adding a region to this allowlist."
  }
}

# Configuration of the public IP address allowed to reach Azure AI Search
variable "FOUNDRY_PUBLIC_IP" {
  description = "The public IP address allowed to access Azure AI Search."
  type        = string

  validation {
    condition     = can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}$", trimspace(var.FOUNDRY_PUBLIC_IP)))
    error_message = "The public IP address must be a valid IPv4 address."
  }
}

# Generate separate 24-character names for Azure Key Vault and Storage Account.
resource "random_id" "key_vault_name" {
  byte_length = 11
}

resource "random_id" "storage_account_name" {
  byte_length = 11
}

# Locals created to address space trimming and other issues that might be problematic for the deployments.
locals {
  arm_tenant_id            = trimspace(var.ARM_TENANT_ID)
  arm_client_id            = trimspace(var.ARM_CLIENT_ID)
  arm_subscription_id      = trimspace(var.ARM_SUBSCRIPTION_ID)
  environment              = lower(trimspace(var.ENVIRONMENT))
  root_resource_group_name = trimspace(var.ROOT_RESOURCE_GROUP_NAME)
  arm_location             = lower(trimspace(var.ARM_LOCATION))
  foundry_public_ip        = trimspace(var.FOUNDRY_PUBLIC_IP)
  key_vault_name           = "kv${random_id.key_vault_name.hex}"
  storage_account_name     = "st${random_id.storage_account_name.hex}"
}
