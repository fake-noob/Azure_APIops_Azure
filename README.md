# Azure APIOps & Bicep IaC — Task 19

Infrastructure-as-Code (Bicep) and GitHub Actions APIOps configuration for **Cloud Gateway Tasks API** on Azure API Management (`apim-task19-AZ`, Consumption tier) in resource group `IBA` (`eastasia`).

## Architecture Overview

- **APIM Gateway:** `apim-task19-AZ` (`https://apim-task19-az.azure-api.net`)
- **Backend Origin:** `https://apim-cloud-gateway-backend.onrender.com`
- **Secret Management:** Key Vault `kv-task19-az` secret `gateway-secret-header` (`https://kv-task19-az.vault.azure.net/secrets/gateway-secret-header`) surfaced as an APIM Key Vault-backed Named Value (`secret: true`)
- **API & Operations (`tasks-api` — *Cloud Gateway Tasks API*):**
  - `GET /tasks` (`get-tasks`)
  - `GET /admin/audit` (`get-admin-audit`) — protected by Entra ID JWT validation (`infra/policies/admin-audit-jwt.xml`), requiring a Bearer token with audience `api://2263a7ff-c5ef-4d4f-bf45-a6e7f6837a41` or `2263a7ff-c5ef-4d4f-bf45-a6e7f6837a41` and `roles` claim `Admin.Audit` (`401` on failure)
- **Products & Rate Limits:**
  - `starter-tier` (**Starter Tier**): `3` calls per `60` seconds
  - `pro-tier` (**Pro Tier**): `20` calls per `60` seconds
- **Optional Security & Resilience Policy (`infra/policies/gateway-security-and-resilience.xml`):** Injects `X-Gateway-Secret` from `{{gateway-secret-header}}`, strips backend fingerprint headers (`X-Powered-By`, `X-AspNet-Version`, `X-AspNetMvc-Version`, `Server`), and returns a scoped `503` JSON fallback for upstream/timeout errors without masking `401`/`403`/`429` responses. Enable via `applyApiGatewayPolicy=true`.

## Repository Structure

```text
.
├── .github/
│   └── workflows/
│       └── deploy-apim.yml                      # CI Bicep build + guarded what-if & deploy
├── infra/
│   ├── main.bicep                               # APIM Named Value, Products, Rate Limits, API, Operations & Policies
│   └── policies/
│       ├── admin-audit-jwt.xml                  # Entra ID JWT validation policy for GET /admin/audit
│       └── gateway-security-and-resilience.xml  # Optional zero-trust secret header, header stripping & 503 fallback
├── .gitignore
└── README.md
```

## Local Validation & Deployment (`az bicep build` / `what-if`)

```bash
# 1. Authenticate to Azure
az login

# 2. Validate Bicep compilation locally (remove generated infra/main.json afterward if needed)
az bicep build --file infra/main.bicep

# 3. Preview infrastructure changes against resource group IBA
az deployment group what-if \
  --resource-group IBA \
  --template-file infra/main.bicep

# 4. Deploy changes (optional)
az deployment group create \
  --resource-group IBA \
  --template-file infra/main.bicep
```

## How the GitHub Actions Workflow Operates

[`.github/workflows/deploy-apim.yml`](.github/workflows/deploy-apim.yml) runs on every `push` to `main` touching `infra/**` or `.github/workflows/deploy-apim.yml`, as well as on manual `workflow_dispatch`:

1. **Unconditional Bicep Build:** Runs `az bicep build --file infra/main.bicep` on every run so Bicep syntax and embedded `loadTextContent(...)` policy files are verified even before Azure credentials are configured.
2. **Guarded Live Sync (`env.HAS_AZURE_CREDENTIALS == 'true'`):** The job maps `secrets.AZURE_CREDENTIALS != ''` into `env.HAS_AZURE_CREDENTIALS`. When the `AZURE_CREDENTIALS` repository secret is configured, the workflow logs in with `azure/login@v2`, previews changes via `az deployment group what-if --resource-group IBA --template-file infra/main.bicep`, and applies them via `az deployment group create --resource-group IBA --template-file infra/main.bicep`.

### Configuring `AZURE_CREDENTIALS`

Create a Service Principal scoped to resource group `IBA` and store the JSON output in GitHub **Settings → Secrets and variables → Actions → `AZURE_CREDENTIALS`**:

```bash
az ad sp create-for-rbac \
  --name "sp-github-apim-task19" \
  --role "Contributor" \
  --scopes "/subscriptions/<SUBSCRIPTION_ID>/resourceGroups/IBA" \
  --json-auth
```

Ensure `apim-task19-AZ` also has its Managed Identity granted **Key Vault Secrets User** (or secret `Get` access) on `kv-task19-az`.
