locals {
  foundry_project_endpoint = "https://${azurerm_cognitive_account.foundry_service.custom_subdomain_name}.services.ai.azure.com/api/projects/${azurerm_cognitive_account_project.foundry_project.name}"
  foundry_agent_name       = "agent-${local.root_resource_group_name}"
}

resource "azurerm_cognitive_deployment" "trading_model" {
  name                 = "model-${local.root_resource_group_name}"
  cognitive_account_id = azurerm_cognitive_account.foundry_service.id

  model {
    format = "OpenAI"
    name   = "gpt-5-mini"
  }

  sku {
    name = "GlobalStandard"
  }
}

resource "azurerm_role_assignment" "deployment_foundry_user" {
  scope                            = azurerm_cognitive_account_project.foundry_project.id
  role_definition_id               = "/subscriptions/${local.arm_subscription_id}/providers/Microsoft.Authorization/roleDefinitions/53ca6127-db72-4b80-b1b0-d745d6d5456d"
  principal_id                     = data.azurerm_client_config.current.object_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

resource "azurerm_role_assignment" "function_app_foundry_agent_consumer" {
  scope                            = azurerm_cognitive_account_project.foundry_project.id
  role_definition_id               = "/subscriptions/${local.arm_subscription_id}/providers/Microsoft.Authorization/roleDefinitions/eed3b665-ab3a-47b6-8f48-c9382fb1dad6"
  principal_id                     = azapi_resource.function_app.identity[0].principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

resource "terraform_data" "foundry_rbac_ready" {
  triggers_replace = [azurerm_role_assignment.deployment_foundry_user.id]

  provisioner "local-exec" {
    command     = "bash \"${path.module}/scripts/wait-for-foundry-rbac.sh\""
    interpreter = ["/bin/bash", "-c"]
    environment = {
      FOUNDRY_PROJECT_ENDPOINT = local.foundry_project_endpoint
    }
  }
}

resource "azapi_data_plane_resource" "trading_agent" {
  type      = "Microsoft.Foundry/agents@v1"
  name      = local.foundry_agent_name
  parent_id = trimprefix(local.foundry_project_endpoint, "https://")

  body = {
    name = local.foundry_agent_name
    definition = {
      kind  = "prompt"
      model = azurerm_cognitive_deployment.trading_model.name
      instructions = join(" ", [
        "Analyze user-provided market information and explain potential trading decisions,",
        "their assumptions, uncertainties, and risks.",
        "Do not claim access to live market data or invent prices or sources.",
        "Ask for missing information, and make clear that a human must review any decision.",
        "Provide clear reasoning and context for any trading suggestions.",
        "Ensure all recommendations are based on the provided information and clearly indicate any assumptions made.",
        "Avoid making definitive predictions about market movements."
      ])
    }
  }

  depends_on = [terraform_data.foundry_rbac_ready]
}
