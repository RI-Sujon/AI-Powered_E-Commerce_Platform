# 3 — GitHub Actions pipeline

> Azure version: [03-azure-devops-pipeline.md](../rebuild-from-scratch/03-azure-devops-pipeline.md). Phase 3.

## 3.0 The pipeline in one picture

```text
push to aws-applied ──> validate                              (never touches AWS, $0)
push to aws-deploy  ──> validate ──> build + push ──> terraform apply dev ──> smoke test
```

| Azure DevOps | GitHub Actions |
|---|---|
| `azure-pipelines.yml` | `.github/workflows/aws-deploy.yml` |
| Stage | Job |
| `dependsOn` | `needs` |
| Self-hosted agent on your PC | A machine that GitHub gives you for each run (`ubuntu-latest`) |
| Service connection | IAM role, used through OIDC |
| Variable group `ecommerce-secrets` | Repository secrets |
| Environments with approval | Environments with approval, or the separate branch used here |
| `$(Build.BuildId)` as the image tag | `$GITHUB_SHA`, the commit id |

*Why a separate `aws-deploy` branch:* a normal push must not start resources that cost money. It is the same
reason `azure-pipelines-aks.yml` had `trigger: none`. You deploy on purpose, by pushing to `aws-deploy`.

## 3.1 Organisation, project, repo

**Azure:** you created an organisation, a project and a repo. **AWS:** the code is already on GitHub.

## 3.2 Agent

**Azure:** you installed an agent on your PC, with Docker, `az` and Terraform.
**AWS:** nothing to install. That also means the pipeline works from either of your PCs.

## 3.3 Service connection → IAM role with OIDC

**Azure:** the service connection was a service principal with Contributor on your resource groups.
**AWS:** for each run, GitHub issues a short-lived token that says "this is branch X of repository Y". AWS checks
it against the role's trust policy, then gives temporary credentials. No AWS key is stored anywhere.

`terraform-aws/environments/shared/github.tf`:

```hcl
variable "github_subjects" {
  description = "Which GitHub workflow runs may use the deploy role"
  type        = list(string)
}

# Tells AWS to trust sign-in tokens issued by GitHub Actions.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# Trust policy: WHO may use the role.
data "aws_iam_policy_document" "github_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = var.github_subjects
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name               = "github-deploy"
  assume_role_policy = data.aws_iam_policy_document.github_trust.json
}

# Permission policies: WHAT the role may do. PowerUserAccess is everything except IAM...
resource "aws_iam_role_policy_attachment" "power_user" {
  role       = aws_iam_role.github_deploy.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# ...and the dev stack also creates two IAM roles, so allow only roles with our prefix.
data "aws_iam_policy_document" "manage_app_roles" {
  statement {
    actions   = ["iam:*"]
    resources = ["arn:aws:iam::*:role/ecommerce-dev-*"]
  }
}

resource "aws_iam_role_policy" "manage_app_roles" {
  name   = "manage-app-roles"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.manage_app_roles.json
}

output "github_deploy_role_arn" { value = aws_iam_role.github_deploy.arn }
```

*Compare the permissions:* on Azure the principal needed Contributor **and** User Access Administrator, because
Terraform created a role assignment. Here it needs `PowerUserAccess` **and** the right to manage the
`ecommerce-dev-*` roles. This is wide enough for learning only. A real project would allow much less.

**Find your subject.** Repositories created after July 15, 2026
[have numbers in the subject](https://docs.github.com/en/actions/reference/security/oidc), so do not guess it:

1. Create the workflow file from section 3.5. Run `terraform fmt -recursive terraform-aws` in the repo root,
   because the pipeline fails on untidy files. Then commit and push to `aws-applied`.
2. On GitHub, open **Actions**, then the run, then the step **Show the GitHub subject**. It prints something like
   `repo:OWNER@123/REPO@456:ref:refs/heads/aws-applied`, or the same without the numbers.
3. Copy it, and change only the end to `aws-deploy`. Put it in
   `terraform-aws/environments/shared/terraform.tfvars`:

```hcl
github_subjects = ["<what the step printed, but ending in :ref:refs/heads/aws-deploy>"]
```

4. Apply it:

```powershell
cd terraform-aws\environments\shared
terraform plan         # expect: 4 to add
terraform apply
terraform output -raw github_deploy_role_arn
```

## 3.4 Variable group → repository secrets

On GitHub: **Settings → Secrets and variables → Actions → New repository secret**. Type the values yourself.

| Secret | Value | Azure name |
|---|---|---|
| `AWS_DEPLOY_ROLE_ARN` | the output from 3.3 | (service connection) |
| `POSTGRES_ADMIN_PASSWORD` | the same password you use on your PC | `postgresAdminPassword` |
| `JWT_KEY_DEV` | the same key you use on your PC | `jwtKeyDev` |

## 3.5 The workflow

`.github/workflows/aws-deploy.yml`:

```yaml
name: AWS deploy

# Pushing to aws-applied only checks the code. It never touches AWS, so it can never cost money.
# Pushing to aws-deploy builds the images and deploys the dev stack.
on:
  push:
    branches: [aws-applied, aws-deploy]
    paths-ignore: ["docs/**"]

permissions:
  id-token: write # lets the job ask GitHub for a sign-in token for AWS
  contents: read

env:
  AWS_REGION: ap-south-1

jobs:
  validate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: hashicorp/setup-terraform@v4
        with:
          terraform_version: 1.15.8

      - name: terraform fmt and validate
        run: |
          terraform fmt -check -recursive terraform-aws
          for env in shared dev; do
            terraform -chdir=terraform-aws/environments/$env init -backend=false -input=false
            terraform -chdir=terraform-aws/environments/$env validate
          done

      - name: Show the GitHub subject for the AWS trust policy
        run: |
          token=$(curl -sS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
            "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" | jq -r .value)
          jq -rn --arg t "$token" '$t | split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson | .sub'

  build:
    needs: validate
    if: github.ref == 'refs/heads/aws-deploy'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: aws-actions/configure-aws-credentials@v6
        id: aws
        with:
          role-to-assume: ${{ secrets.AWS_DEPLOY_ROLE_ARN }}
          aws-region: ${{ env.AWS_REGION }}

      - name: Build and push both images
        env:
          REGISTRY: ${{ steps.aws.outputs.aws-account-id }}.dkr.ecr.ap-south-1.amazonaws.com
        run: |
          aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
          cd src/ProjectMainApp
          docker build -f Project.Endpoint/Dockerfile -t "$REGISTRY/ecommerceapp-api:$GITHUB_SHA" .
          docker build -f Project.Web/Dockerfile -t "$REGISTRY/ecommerceapp-web:$GITHUB_SHA" .
          docker push "$REGISTRY/ecommerceapp-api:$GITHUB_SHA"
          docker push "$REGISTRY/ecommerceapp-web:$GITHUB_SHA"

  deploy_dev:
    needs: build
    if: github.ref == 'refs/heads/aws-deploy'
    runs-on: ubuntu-latest
    concurrency: aws-dev # never two applies at the same time
    steps:
      - uses: actions/checkout@v6
      - uses: aws-actions/configure-aws-credentials@v6
        with:
          role-to-assume: ${{ secrets.AWS_DEPLOY_ROLE_ARN }}
          aws-region: ${{ env.AWS_REGION }}
      - uses: hashicorp/setup-terraform@v4
        with:
          terraform_version: 1.15.8
          terraform_wrapper: false

      - name: terraform apply
        working-directory: terraform-aws/environments/dev
        env:
          TF_VAR_postgres_admin_password: ${{ secrets.POSTGRES_ADMIN_PASSWORD }}
          TF_VAR_jwt_key: ${{ secrets.JWT_KEY_DEV }}
        run: |
          terraform init -input=false
          terraform apply -input=false -auto-approve -var "image_tag=$GITHUB_SHA"

      - name: Smoke test
        working-directory: terraform-aws/environments/dev
        run: |
          url=$(terraform output -raw web_url)
          curl --fail --retry 10 --retry-all-errors --retry-delay 5 -sS -o /dev/null "$url/api/product/get-product-list"
          echo "Deployed: $url"
```

The build job uses the same commands you typed in phase 2, section 2.2. It says `docker` and not `podman`, because
GitHub's machine has Docker ready. The `|` pipe also works there, because it runs in Linux and not in PowerShell. A pipeline is your own steps, run by another machine.

## 3.6 Approvals

**Azure:** you could add an Approval check on `ProductionSujon`.
**AWS:** in GitHub, **Settings → Environments** can require a reviewer, but some plans do not offer that for
private repositories. If you add `environment:` to a job that signs in to AWS, its subject changes, so update
`github_subjects` too.

## 3.7 Run it

```powershell
git push github aws-applied                 # validate only
git push github aws-applied:aws-deploy      # validate, build and deploy. This starts paid resources
```

On a PC where GitHub is named `origin`, write `origin` instead of `github`.

| Symptom | Cause |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The subject in the trust policy is not exactly what GitHub sends (3.3) |
| `AccessDenied` on `iam:...` | The role name does not start with `ecommerce-dev-` |
| `Error acquiring the state lock` | Another apply is running, or one died: `terraform force-unlock <id>` |
| Terraform wants to change the database password | The GitHub secret and the one on your PC are different |

## 3.8 Before you stop, and done when

- A push to `aws-deploy` finished green, and the smoke test passed.
- `aws ecr list-images --repository-name ecommerceapp-api` shows an image with the commit id.
- No AWS access key exists in GitHub.

```powershell
cd terraform-aws\environments\dev
terraform destroy      # works from your PC, because the state is shared
```

A manual `terraform apply` uses `image_tag = "1"`, so it puts the first image back. To keep the pipeline's image,
add `-var image_tag=<commit id>`. Azure had the same trap.

Next: [04-kubernetes-local-and-eks.md](04-kubernetes-local-and-eks.md).

## My notes

<!-- Errors and fixes, in your own words. -->
