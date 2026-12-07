# 🔮 fundamentum-Fabricae-Aetheris

*Lay the first stone of the Aether Forge.*

This CybercloudMage invocation uses Terraform to provision a Microsoft Foundry account and its first project on Azure. It raises the network, monitoring, and supporting services in the same deployment. GitHub Actions runs the deployment using OpenID Connect (OIDC).

## ⚒️ What the forge provisions

| Area | Resources |
| --- | --- |
| Foundry | A publicly reachable `AIServices` account and project, a GPT-5-mini deployment, and a prompt agent for trading analysis. The account and project use system-assigned managed identities. |
| Networking | An Azure virtual network with inbound and outbound subnets. Both subnets enable the `Microsoft.CognitiveServices` service endpoint. Foundry accepts public network traffic; access still requires authorization. |
| Function App | A Python 3.14 Flex Consumption app integrated with the outbound subnet, with public access enabled and a private endpoint on the inbound subnet with private DNS for `azurewebsites.net`. |
| Supporting services | An Azure AI Search service intended for Foundry IQ, with the supplied IPv4 address configured as an allowed IP, plus an Azure Cosmos DB account and an Azure Storage account. |
| Key management | An RBAC-enabled Azure Key Vault and an RSA key provisioned alongside Foundry. |
| Monitoring | A Log Analytics workspace, workspace-based Application Insights, and Key Vault audit logs routed to Log Analytics. |

Terraform also configures the Function App's system-assigned identity to invoke the agent. Foundry project connections are outside its current scope.

## 📜 Invoke the dev deployment

The [dev workflow](.github/workflows/deploy-dev.yml) runs on demand from the GitHub **Actions** tab. It calls the [reusable deployment workflow](.github/workflows/workflow-deploy.yml), which signs in to Azure, initializes the remote backend, validates the configuration, saves and applies a Terraform plan, then publishes the Function App code. The repository currently provides a manual entry point for `dev`.

### Configure GitHub and Azure

1. Configure an Azure app registration with a federated credential for this repository’s `dev` GitHub environment. Grant its service principal the deployment permissions below.
2. Make these secrets available to the deployment job.

   | Purpose | GitHub secrets |
   | --- | --- |
   | Deployment subscription and identity | `ARM_SUBSCRIPTION_ID`, `ARM_TENANT_ID`, `ARM_CLIENT_ID` |
   | Existing Azure Storage backend | `TF_BACKEND_SUBSCRIPTION_ID`, `TF_BACKEND_RESOURCE_GROUP_NAME`, `TF_BACKEND_STORAGE_ACCOUNT_NAME` |

3. Prepare the backend storage account and blob container before running the workflow. The workflow uses the same federated identity for deployment and backend access, and the backend subscription is configured independently. The container name is the lowercase GitHub repository owner (`cybercloudmage` for this repository). State is stored at `<repository>/<root_resource_group_name>-<environment>.tfstate`. Reuse the same root name when updating a stack so Terraform opens the same state.

### Run the workflow

In **Actions → Deploy Infrastructure to Dev Environment → Run workflow**, provide these inputs.

| Input | Value |
| --- | --- |
| `root_resource_group_name` | Base name used across the stack. Terraform adds `rg-` to the resource group name. Use a base name that gives the Foundry subdomain, Cosmos DB account, and Search service globally unique names. |
| `arm_location` | Azure region code from the allowlist in [`variables.tf`](variables.tf). |
| `foundry_public_ip` | Public IPv4 address to allow in the Azure AI Search network rules. Foundry is publicly reachable. |

### Deployment permissions and Key Vault readiness

The deployment service principal needs permission to create the configured Azure resources, read and write Terraform state in the backend container, assign **Key Vault Crypto Officer** and **Foundry User** to itself, assign storage roles and **Foundry Agent Consumer** to the Function App's managed identities, and deploy Function App code (for example, **Website Contributor** on the app). The permission to create role assignments must be inherited by newly created resources, for example from the deployment subscription. Any conditions on that grant must allow the required roles and principals. See [Microsoft’s Key Vault RBAC guide](https://learn.microsoft.com/en-us/azure/key-vault/general/rbac-guide).

Terraform uses the authenticated principal’s object ID from `azurerm_client_config.current` for the vault-scoped assignment. The vault uses Azure RBAC and explicitly clears legacy access policies. Before creating the RSA key, Terraform runs the [readiness script](scripts/wait-for-key-vault-rbac.sh), which polls Key Vault key metadata for up to 10 minutes while the assignment propagates. The script requires Bash and Azure CLI authenticated as the same service principal used by Terraform. The deployment workflow provides that login. Other errors fail immediately. If readiness times out, the next apply retries the check.

Before creating the agent, Terraform also uses [a readiness script](scripts/wait-for-foundry-rbac.sh) to wait up to 10 minutes for the deployment principal's Foundry role to propagate. It requires the same Azure CLI login and a network path to the project's public endpoint. GPT-5-mini uses the `GlobalStandard` SKU, the AzureRM provider's default capacity of 1, and Azure's default model version; availability and quota depend on the subscription and region, and model usage incurs charges.

Flex Consumption requires the `Microsoft.App` resource provider to be registered for subnet delegation. The Function App is publicly reachable so the GitHub-hosted runner can deploy; its HTTP endpoints are also publicly reachable and require appropriate authentication. The private endpoint remains available to networks with virtual network connectivity and working private DNS. The Foundry account and storage account are publicly reachable; network access to Foundry does not grant authorization. Verify Flex Consumption availability in the chosen region and allow time for the deployment identity's storage role assignment to propagate.

### Function App state migration and host storage

The Function App is managed by AzAPI to avoid the AzureRM Flex resource's [legacy storage setting issue](https://github.com/hashicorp/terraform-provider-azurerm/issues/29149). A Terraform `moved` block transfers existing state to the AzAPI resource; it does not intentionally recreate the app. Before the first apply, use the existing backend and inputs to generate and review a plan. Confirm the app is moved rather than created or destroyed, and that its identities, private endpoint, and role assignments are preserved. The workflow rejects plans containing deletions during this migration; local applies do not run that workflow check. The app also has `prevent_destroy`, so intentional deletion or replacement requires explicitly removing that protection first.

On the first apply, after the host storage roles are assigned, Terraform runs a cleanup script using the authenticated Azure CLI. It verifies `AzureWebJobsStorage__accountName` and removes the conflicting exact-name `AzureWebJobsStorage` setting if present. Updating app settings can restart the app. The deployment principal needs permission to read and update Function App settings, and local Terraform applies require Azure CLI authenticated to the same subscription. Add any custom app settings to the Terraform configuration; an app configuration update can overwrite settings managed outside it.

After deployment, confirm that function key retrieval succeeds, that the system-assigned identity has storage access, and that the `POST /api/agent` call reaches Foundry. A second plan should not replace the app or reintroduce the legacy setting. Avoid printing keys or Terraform state, which may contain secrets.

## ⚡ Run and publish the Function App

The [`function_app`](function_app/) directory is a Python 3.14 Azure Functions v2 project. Its `POST /api/agent` function requires a function key when hosted in Azure. Terraform provisions the app and sets the project endpoint and agent name; the deployment workflow publishes the code after a successful apply.

For local development, install Python 3.14, Azure Functions Core Tools v4, and Azurite, then run:

```sh
cd function_app
python3.14 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp local.settings.example.json local.settings.json
```

Start Azurite separately, then run `func start` in `function_app`. Core Tools does not enforce function keys locally by default. Local settings are ignored by Git and are not published.

For local agent calls, fill `FOUNDRY_PROJECT_ENDPOINT` and `FOUNDRY_AGENT_NAME` in `local.settings.json` and sign in with `az login`. The local identity needs Foundry Agent Consumer access to the project. In Azure the function uses its system-assigned identity instead. Send a message with:

```sh
curl -X POST http://localhost:7071/api/agent \
  -H 'Content-Type: application/json' \
  -d '{"message":"Analyze the following market information: ..."}'
```

The response contains a `response` string. The agent has no market-data feed or trading integration: supply current data yourself and review its analysis before acting.

With the virtual environment active, run `python -m unittest discover -s tests -v` from `function_app` to check the starter function.

The workflow uses a Flex Consumption remote build to install Python dependencies. For manual publishing, authenticate with Azure CLI and, from `function_app`, run `func azure functionapp publish <function-app-name>`. Retrieve a function key securely and pass it in the `x-functions-key` header when calling the deployed endpoint.

## 🧪 Validate the configuration

Use Terraform `>= 1.17.0, < 1.18.0` and Python 3. Run these commands from the repository root without Azure credentials.

```sh
terraform fmt -check -diff -recursive
terraform init -backend=false -input=false
terraform validate -no-color
terraform test -no-color
python3 -m unittest discover -s tests -p 'test_*.py' -v
```

The [validation workflow](.github/workflows/validate-terraform.yml) runs these checks on relevant pull requests and pushes to `main`. The [Terraform tests](tests/deployment.tftest.hcl) create only local random IDs and use mocked providers to check generated names, role assignments, and networking. The Python tests exercise RBAC polling, including retries, timeout, and immediate failure for other errors. Verifying the service principal’s inherited Azure grant and any conditions on it requires a live deployment.

## 📄 License

[Apache License 2.0](LICENSE).
