# 1 — AWS foundation (the part Terraform does NOT create)

> Azure version: [01-azure-foundation.md](../rebuild-from-scratch/01-azure-foundation.md). The section
> numbers are the same in both docs.

On Azure this layer was large: resource groups, storage accounts, the Container Apps environment, Postgres and
Key Vault, all made by hand. **On AWS only one thing is made by hand: the state bucket.** Terraform makes the
rest, so that you can delete it and create it again at any time.

## 1.0 Tools you need installed

**Azure:** `az`, `terraform`, `docker`, `kubectl`, `helm`, `git`.
**AWS:** the same list, with `aws` in place of `az`, and `podman` in place of `docker`.

*Why Podman:* it builds and pushes the same images with the same commands, and it is free for company use. Docker
Desktop needs a paid licence in larger companies.

```powershell
winget install Amazon.AWSCLI
# close PowerShell, open it again, then check each tool
aws --version          # 2.32.0 or higher, because `aws login` needs it
terraform version      # 1.11 or higher, because S3 state locking needs it
podman --version
kubectl version --client   # Docker Desktop used to bring it. If missing: winget install Kubernetes.kubectl
helm version               # if missing: winget install Helm.Helm
```

Podman runs containers inside a small Linux machine. Start it once after each restart of the PC:

```powershell
podman machine init        # only the first time
podman machine start
podman info                # no error means it is ready
```

## 1.1 Log in and check the account

| Azure | AWS |
|---|---|
| `az login` | `aws login --profile learn` |
| `az account set -s ...` | `$env:AWS_PROFILE = 'learn'` |
| `az account show` | `aws sts get-caller-identity` |

```powershell
aws configure set region ap-south-1 --profile learn
aws login --profile learn            # the browser opens: click the project name
$env:AWS_PROFILE = 'learn'           # lasts until this PowerShell window closes
aws sts get-caller-identity
aws configure list                   # region must be ap-south-1
```

*Why a profile:* it is a named set of sign-in settings, so every command uses the right account.
*Why `aws login`:* no permanent key is saved on the PC. A session lasts 12 hours at most, so expect to sign in again each day you work.

**Start of every new PowerShell window:** set `$env:AWS_PROFILE = 'learn'` again.

## 1.2 Register resource providers

**Azure:** `az provider register` for each service.
**AWS:** nothing to do. Services are ready to use.

## 1.3 Pick your unique names

**Azure:** six kinds of name had to be unique across all of Azure.
**AWS:** only the S3 bucket name must be unique across all of AWS.

| Thing | Azure value | AWS value |
|---|---|---|
| State storage | `ecommercetfstate{dev,stg,prod,shared}` | `ecommerce-tfstate-rabiul01` |
| Registry | `ecommerceacrrabiuru` | `ecommerceapp-api`, `ecommerceapp-web` (unique only in your account) |
| Database server | `ecommerce-postgres-sujon` | `ecommerce-dev` (unique only in your account) |

## 1.4 Resource groups

**Azure:** `ecommerce-rg` for the app and `ecommerce-tfstate-rg` for state.
**AWS:** there are no resource groups like that. Each Terraform folder has its own state, and that state is the
group. The `default_tags` in each `providers.tf` mark which stack a resource belongs to.

## 1.5 Terraform state storage

**Azure:** 4 storage accounts, each with a `tfstate` container.
**AWS:** 1 bucket, with a different path (`key`) for each environment.

```powershell
$bucket = 'ecommerce-tfstate-rabiul01'
aws s3api create-bucket --bucket $bucket --create-bucket-configuration LocationConstraint=ap-south-1
aws s3api put-bucket-versioning --bucket $bucket --versioning-configuration Status=Enabled
```

*Why by hand:* Terraform reads its state from the first command, so it cannot create its own storage. It is the
same chicken-and-egg problem as on Azure.
*Why versioning:* it keeps old copies of the state file, so a mistake can be recovered.

## 1.6 to 1.8 The shared platform

| Section | Azure, by hand | AWS |
|---|---|---|
| 1.6 | Container Apps environment | VPC, load balancer and ECS cluster, made by Terraform in phase 2 |
| 1.7 | PostgreSQL Flexible Server and databases | RDS, made by Terraform in phase 2 |
| 1.8 | Key Vault | Secrets Manager, made by Terraform in phase 2 |

*Why the difference:* on Azure these stayed up for weeks. On AWS you delete them when you stop working, and only
Terraform makes that quick and safe.

## 1.9 Container images

**Azure and AWS:** nothing yet. The registry comes from the `shared` stack in phase 2, section 2.2.

## 1.10 Done when

```powershell
aws sts get-caller-identity                              # like az account show
aws s3 ls                                                # shows ecommerce-tfstate-rabiul01
aws s3api get-bucket-versioning --bucket $bucket         # "Status": "Enabled"
aws s3api get-public-access-block --bucket $bucket       # four values, all true
```

Then continue to [02-terraform.md](02-terraform.md).

## My notes

- 2026-12-30: bucket `ecommerce-tfstate-rabiul01` created. Terraform is v1.15.8.
- There was no region menu in the console. My account has one fixed region, `ap-south-1`.
