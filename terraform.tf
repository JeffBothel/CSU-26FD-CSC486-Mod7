terraform {
  required_version = ">= 1.17.0, < 1.18.0"
  backend "azurerm" {
    use_azuread_auth = true
    use_oidc         = true
  }
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.15.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = ">= 2.9.0, < 3.0.0"
    }
  }
}

provider "azapi" {}

provider "azurerm" {
  subscription_id = local.arm_subscription_id
  tenant_id       = local.arm_tenant_id
  client_id       = local.arm_client_id
  features {}
}