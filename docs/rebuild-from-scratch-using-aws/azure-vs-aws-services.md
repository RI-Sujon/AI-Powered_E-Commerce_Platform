# What we used on Azure, and what we use on AWS

A reference to keep open beside the other docs. The Azure side comes from this repo's `terraform/`,
`azure-pipelines.yml` and `azure-pipelines-aks.yml`. The last column is the phase that uses it.

## 1. Azure DevOps → GitHub Actions

| Job to do | Azure DevOps: what we used | AWS version: what we will use | Phase |
|---|---|---|---|
| Hold the code | Azure Repos (`origin`) and GitHub (`github`) | GitHub (`github`) | 3 |
| Describe the pipeline | `azure-pipelines.yml` | `.github/workflows/aws-deploy.yml` | 3 |
| Run the pipeline | Self-hosted agent on your PC, pool `GhorarDim` | GitHub's own machine, `ubuntu-latest` | 3 |
| Start the pipeline | Push to `recA1` | Push to `aws-applied` checks only. Push to `aws-deploy` deploys | 3 |
| Split the work | Stages, with `dependsOn` | Jobs, with `needs` | 3 |
| Sign in to the cloud | Service connection `Azure-AppServiceSujon-Connection` (a service principal) | IAM role `github-deploy`, with OIDC. No stored key | 3 |
| Run cloud commands | `AzureCLI@2` task | `aws-actions/configure-aws-credentials`, then normal `run:` steps | 3 |
| Keep pipeline secrets | Variable group `Ghora` | GitHub repository secrets | 3 |
| Choose the image tag | `$(Build.BuildId)` | `$GITHUB_SHA` (the commit id) | 3 |
| Track and approve deployments | Environments `DeveRabiuru`, `StagingRabiuru`, `ProdRabiuru` | Jobs for dev, staging and prod. Environment `production` asks for your approval | 3 |
| Deploy to Kubernetes | A second pipeline, `azure-pipelines-aks.yml` (`trigger: none`) | By hand from your PC, to learn each step | 4 |

## 2. Account and access

| Job to do | Azure | AWS | Phase |
|---|---|---|---|
| Account | Subscription, free trial | Project, Free plan | 0 |
| Region | `eastus` | `ap-south-1` (Mumbai) | 0 |
| Command line | `az` | `aws` | 1 |
| Sign in | `az login` | `aws login --profile learn` | 1 |
| Group resources | Resource groups `ecommerce-rg`, `ecommerce-tfstate-rg`, `rg-ecommerce-aks-learning` | No group. Terraform state and tags | 1 |
| Identity for the app | User-assigned managed identity | IAM role (ECS task role) | 2 |
| Give permission | Role assignment | IAM policy | 2 |

## 3. Terraform

| Job to do | Azure | AWS | Phase |
|---|---|---|---|
| Provider | `hashicorp/azurerm` | `hashicorp/aws` | 2 |
| Code folder | `terraform/` | `terraform-aws/` | 2 |
| State storage | Storage accounts, container `tfstate` | One S3 bucket, `ecommerce-tfstate-rabiul01` | 1 |
| Environments | `shared`, `dev`, `staging`, `prod`, `aks-learning` | `shared`, `dev`, `staging`, `prod`, `eks-learning` | 2, 3, 4 |

## 4. Running the app

| Job to do | Azure | AWS | Phase |
|---|---|---|---|
| Build images on your PC | Docker Desktop: `docker build`, `docker push` | Podman: `podman build`, `podman push` | 2 |
| Store images | Container Registry (ACR) `ecommerceacrrabiuru` | ECR: `ecommerceapp-api` and `ecommerceapp-web` | 2 |
| Network | Hidden inside the Container Apps environment | VPC, 2 subnets, internet gateway, route table | 2 |
| Firewall | Postgres firewall rules | Security groups | 2 |
| Place where apps run | Container Apps environment `ecommerce-env` | ECS cluster, on Fargate | 2 |
| One app | Container App | ECS task definition and ECS service | 2 |
| Size of one app | 0.5 CPU, 1 GB | 0.5 vCPU, 1 GB | 2 |
| Scaling | Automatic: API 1 to 3, Web 1 to 5 | Fixed at 1 each, to save credits | 2 |
| Public address | Container Apps ingress, with HTTPS | Application Load Balancer, HTTP only (HTTPS needs your own domain) | 2 |
| Health check | Container App probe on `/health` | Target group health check on `/health` | 2 |
| Logs | Log Analytics | CloudWatch Logs | 2 |

## 5. Data, secrets and AI

| Job to do | Azure | AWS | Phase |
|---|---|---|---|
| Database | PostgreSQL Flexible Server `ecommerce-postgres-rabiuru` | RDS for PostgreSQL 16, `db.t3.micro`. One server for dev and staging, one for prod | 2 |
| Vector search (pgvector) | Allow-list `VECTOR`, then `CREATE EXTENSION` | `CREATE EXTENSION` only | 2 |
| App secrets | Secrets inside the Container App. Key Vault `ecommerce-kv-rabiuru` was also there | Secrets Manager | 2 |
| Database updates in staging and prod | `dotnet ef database update` in the pipeline | A `migrate` container that runs before the API. In staging, `create-db` runs before it | 3 |
| Cache | Azure Cache for Redis, `ecommerce-redis-dev` | Not used. The API falls back to memory. The AWS service is ElastiCache | – |
| AI chat | Azure OpenAI, `gpt-4.1-mini` | Amazon Bedrock. Model not chosen yet | Extra |
| AI embeddings | Azure OpenAI, `text-embedding-3-small` | Amazon Bedrock. Planned: Titan Text Embeddings V2 | Extra |

## 6. Kubernetes

| Job to do | Azure (AKS) | AWS (EKS) | Phase |
|---|---|---|---|
| Local practice | Docker Desktop, `k8s/overlays/dev` | Optional. It needs a new local cluster, because we use Podman now | 4 |
| Cluster | `aks-ecommerce-learning`, free control plane | `eks-ecommerce-learning`, $0.10 an hour | 4 |
| Node | 1 × `Standard_D2as_v4` | 1 × `m7i-flex.large` | 4 |
| Connect | `az aks get-credentials` | `aws eks update-kubeconfig` | 4 |
| Our overlay | `k8s/overlays/aks` | `k8s/overlays/eks` | 4 |
| Permission to pull images | `AcrPull` role assignment | A policy on the node's IAM role | 4 |
| Disks | Built in | EBS CSI add-on and a `gp3` StorageClass | 4 |
| CPU numbers for the HPA | metrics-server, built in | metrics-server add-on | 4 |
| Public address | Not used, to save money | Optional: AWS Load Balancer Controller | 4 |

## 7. What does not change

.NET, both Dockerfiles, Terraform commands, `kubectl`, Kustomize, `k8s/base`, the EF Core migrations and
git. Most of what you learned on Azure is here, and you can use it again as it is.
