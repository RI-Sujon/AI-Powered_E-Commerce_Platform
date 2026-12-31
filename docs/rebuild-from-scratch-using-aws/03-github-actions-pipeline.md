# 3 — GitHub Actions pipeline

> Azure version: [03-azure-devops-pipeline.md](../rebuild-from-scratch/03-azure-devops-pipeline.md). Phase 3.

## 3.0 The pipeline in one picture

```text
push to aws-applied ──> validate                              (never touches AWS, $0)
push to aws-deploy  ──> validate ──> build + push ──> dev ──> staging ──> YOU: test, approve ──> prod
```

| Azure DevOps | GitHub Actions |
|---|---|
| `azure-pipelines.yml` | `.github/workflows/aws-deploy.yml` |
| Stage | Job |
| `dependsOn` | `needs` |
| Self-hosted agent on your PC | A machine that GitHub gives you for each run (`ubuntu-latest`) |
| Service connection | IAM role, used through OIDC |
| Variable group `ecommerce-secrets` | Repository secrets |
| Environments `DeveRabiuru`, `StagingRabiuru`, `ProdRabiuru` | Jobs `deploy_dev`, `deploy_staging`, `deploy_prod` |
| Approval check on an environment | GitHub environment `production`, with a required reviewer |
| `$(Build.BuildId)` as the image tag | `$GITHUB_SHA`, the commit id |

*Why a separate `aws-deploy` branch:* a normal push must not start resources that cost money. It is the same
reason `azure-pipelines-aks.yml` had `trigger: none`. You deploy on purpose, by pushing to `aws-deploy`.

*Why build only once:* staging and prod get the **same image** that was tested in dev. If each environment built its own
image, prod could run something that nobody tested. Azure worked the same way.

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

# ...and each app stack also creates two IAM roles, so allow only roles with our prefixes.
data "aws_iam_policy_document" "manage_app_roles" {
  statement {
    actions   = ["iam:*"]
    resources = [for env in ["dev", "staging", "prod"] : "arn:aws:iam::*:role/ecommerce-${env}-*"]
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
`ecommerce-dev-*`, `ecommerce-staging-*` and `ecommerce-prod-*` roles. This is wide enough for learning only. A real project would allow much less.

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
terraform plan         # expect: 4 to add. If you had the role for dev only: 1 to change
terraform apply
terraform output -raw github_deploy_role_arn
```

## 3.4 Variable group → repository secrets

On GitHub: **Settings → Secrets and variables → Actions → New repository secret**. Type the values yourself.

| Secret | Value | Azure name |
|---|---|---|
| `AWS_DEPLOY_ROLE_ARN` | the output from 3.3 | (service connection) |
| `POSTGRES_ADMIN_PASSWORD` | dev: the same password you use on your PC | `postgresAdminPassword` |
| `JWT_KEY_DEV` | dev: the same key you use on your PC | `jwtKeyDev` |
| `POSTGRES_ADMIN_PASSWORD_STAGING` | a new password: 16 or more letters and digits. It is for staging's own user on dev's server | (Azure had one shared server) |
| `JWT_KEY_STAGING` | a new random text, 32 or more characters | `jwtKeyStaging` |
| `POSTGRES_ADMIN_PASSWORD_PROD` | another new password | (Azure had one shared server) |
| `JWT_KEY_PROD` | another new random text | `jwtKeyProd` |

Use different values for each environment, so that a leaked dev password does not open prod. Save them in your password
manager, because GitHub never shows a secret again.

You can copy a value without showing it. Run this in PowerShell, **then paste the result (`Ctrl+V`) into GitHub**:

```powershell
terraform output -raw github_deploy_role_arn | Set-Clipboard      # in environments\shared
$env:TF_VAR_postgres_admin_password | Set-Clipboard
$env:TF_VAR_jwt_key | Set-Clipboard
```

The secret is the **value**, not the text of the command. The role value starts with `arn:aws:iam::`.

If the Settings page says **404**, you are signed in to GitHub with an account that is not an admin of the repository.
Switch to the account that owns it.

## 3.5 The workflow

`.github/workflows/aws-deploy.yml`:

```yaml
name: AWS deploy

# Pushing to aws-applied only checks the code. It never touches AWS, so it can never cost money.
# Pushing to aws-deploy builds the images once, then deploys: dev, staging, your approval, prod.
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
          for env in shared dev staging prod; do
            terraform -chdir=terraform-aws/environments/$env init -backend=false -input=false
            terraform -chdir=terraform-aws/environments/$env validate
          done

      - name: Show the GitHub subject for the AWS trust policy
        run: |
          token=$(curl -sS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
            "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=sts.amazonaws.com" | jq -r .value)
          jq -rn --arg t "$token" '$t | split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson | .sub'

      - name: Check that all secrets are set
        if: github.ref == 'refs/heads/aws-deploy'
        env:
          POSTGRES_ADMIN_PASSWORD: ${{ secrets.POSTGRES_ADMIN_PASSWORD }}
          POSTGRES_ADMIN_PASSWORD_STAGING: ${{ secrets.POSTGRES_ADMIN_PASSWORD_STAGING }}
          POSTGRES_ADMIN_PASSWORD_PROD: ${{ secrets.POSTGRES_ADMIN_PASSWORD_PROD }}
          JWT_KEY_DEV: ${{ secrets.JWT_KEY_DEV }}
          JWT_KEY_STAGING: ${{ secrets.JWT_KEY_STAGING }}
          JWT_KEY_PROD: ${{ secrets.JWT_KEY_PROD }}
        run: |
          failed=0
          for name in POSTGRES_ADMIN_PASSWORD POSTGRES_ADMIN_PASSWORD_STAGING POSTGRES_ADMIN_PASSWORD_PROD; do
            value="${!name}"
            if [ "${#value}" -lt 8 ] || [[ "$value" == *[/@\"\;[:space:]]* ]]; then
              echo "::error::Secret $name is missing, too short, or has a symbol that RDS refuses"; failed=1
            fi
          done
          for name in JWT_KEY_DEV JWT_KEY_STAGING JWT_KEY_PROD; do
            value="${!name}"
            if [ "${#value}" -lt 32 ]; then
              echo "::error::Secret $name is missing or shorter than 32 characters"; failed=1
            fi
          done
          exit $failed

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

  deploy_staging:
    needs: deploy_dev
    if: github.ref == 'refs/heads/aws-deploy'
    runs-on: ubuntu-latest
    concurrency: aws-staging # never two applies at the same time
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
        working-directory: terraform-aws/environments/staging
        env:
          TF_VAR_postgres_admin_password: ${{ secrets.POSTGRES_ADMIN_PASSWORD_STAGING }}
          TF_VAR_jwt_key: ${{ secrets.JWT_KEY_STAGING }}
        run: |
          terraform init -input=false
          terraform apply -input=false -auto-approve -var "image_tag=$GITHUB_SHA"

      - name: Smoke test
        working-directory: terraform-aws/environments/staging
        run: |
          url=$(terraform output -raw web_url)
          curl --fail --retry 10 --retry-all-errors --retry-delay 5 -sS -o /dev/null "$url/api/product/get-product-list"
          echo "Deployed: $url"

  # The pipeline stops here until you click Approve. The rule itself is in GitHub: Settings, Environments, production.
  approve_prod:
    needs: deploy_staging
    if: github.ref == 'refs/heads/aws-deploy'
    runs-on: ubuntu-latest
    environment: production
    steps:
      - run: echo "Approved. Deploying to prod."

  deploy_prod:
    needs: approve_prod
    if: github.ref == 'refs/heads/aws-deploy'
    runs-on: ubuntu-latest
    concurrency: aws-prod # never two applies at the same time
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
        working-directory: terraform-aws/environments/prod
        env:
          TF_VAR_postgres_admin_password: ${{ secrets.POSTGRES_ADMIN_PASSWORD_PROD }}
          TF_VAR_jwt_key: ${{ secrets.JWT_KEY_PROD }}
        run: |
          terraform init -input=false
          terraform apply -input=false -auto-approve -var "image_tag=$GITHUB_SHA"

      - name: Smoke test
        working-directory: terraform-aws/environments/prod
        run: |
          url=$(terraform output -raw web_url)
          curl --fail --retry 10 --retry-all-errors --retry-delay 5 -sS -o /dev/null "$url/api/product/get-product-list"
          echo "Deployed: $url"
```

The build job uses the same commands you typed in phase 2, section 2.2. It says `docker` and not `podman`, because
GitHub's machine has Docker ready. The `|` pipe also works there, because it runs in Linux and not in PowerShell. A
pipeline is your own steps, run by another machine.

## 3.6 Approval before prod

**Azure:** an Approval check on the production environment. **AWS:** the same idea, in GitHub. **Do this before the first
push to `aws-deploy`:**

1. On GitHub: **Settings → Environments → New environment**. Name it exactly `production`.
2. Tick **Required reviewers**, and add your own GitHub account.
3. Leave **Prevent self-review** off, because you are the only reviewer.
4. Click **Save protection rules**.

If the environment does not exist, GitHub
[creates it without any protection](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments),
and the pipeline goes to prod **without asking you**. Required reviewers are free here because the repository is public.

*Why a separate `approve_prod` job:* a job with `environment:` sends a different subject to AWS, so the role would refuse
it. `approve_prod` only waits for you and never talks to AWS. `deploy_prod` runs after it, with the normal subject.

### The database in staging and prod

The API updates its own database only when `ASPNETCORE_ENVIRONMENT` is `Development`.

| | Azure | AWS |
|---|---|---|
| Who updates staging and prod | The pipeline, with `dotnet ef database update` from the agent | A small `migrate` container, inside the network |
| Why | The agent could reach the Postgres server | The database is private, so GitHub cannot reach it |

The API image now also holds a **migration bundle**, one file that brings a database up to date. This is in
`src/ProjectMainApp/Project.Endpoint/Dockerfile`, after `dotnet publish`:

```dockerfile
# Migration bundle: one file that brings a database up to date. Staging and prod run it before the API starts.
# The value below only lets the tool start the app while building. It is not real and stays in this stage.
RUN dotnet tool install dotnet-ef --version 9.0.5 --tool-path /tools
RUN ConnectionStrings__DefaultConnection="Host=build-only" \
    /tools/dotnet-ef migrations bundle \
    --project ../Project.Data \
    --configuration Release \
    --target-runtime linux-x64 \
    --output /app/publish/efbundle
```

In staging, one more container, `create-db`, runs before `migrate`. It creates the database on dev's server (phase 2,
section 2.6).

With `run_migrations = true`, the ECS task starts `migrate` first. The API starts only if `migrate` succeeds. If it fails,
the new version never starts, and an older version keeps running. Read its log in the same place as the API log.

## 3.7 Run it

```powershell
git push github aws-applied                 # validate only
git push github aws-applied:aws-deploy      # build, dev, staging, approval, prod. This starts paid resources
```

**What you will see:**

1. `deploy_dev` updates dev, or creates it (38 resources).
2. `deploy_staging` creates staging (28 resources). It is quicker than dev, because it uses dev's network and database server.
3. The run waits for you at `approve_prod`. Open the staging address from the **Smoke test** log and try the site. Staging
   has its own empty database, so there are no products until you add some.
4. If staging is good, click **Review deployments**, tick `production`, then **Approve and deploy**. Prod is created with
   its own network and database server (38 resources). If staging is not good, click **Reject**, and prod is not touched.

After the [Bedrock extra](extra-bedrock-ai.md), each environment has one more: 39, 29 and 39.

All three can run at the same time.

**Never cancel a run while a `deploy_...` job is working.** GitHub gives a cancelled job only a few seconds, so Terraform may
not finish or save its state. Then the resources exist and cost money, but Terraform does not know them. This happened to us
on 2026-12-31. If you pushed by mistake:

- Only `validate` or `build` is running: you can cancel safely.
- A `deploy_...` job is running: let the run continue to `approve_prod`, click **Reject**, then destroy staging and dev
  normally. An hour of dev and staging costs about $0.22, and that is easier than cleaning up by hand.
- You already cancelled: follow [05-teardown.md](05-teardown.md), section 5.6.

**The branch decides what happens.** A run on `aws-applied` always skips `build` and `deploy_dev`, and running it again
does not change that. Only a run on `aws-deploy` deploys.

**The push must contain a changed file outside `docs/`.** This surprised us the first time. We pushed `aws-deploy` as a
new branch with exactly the same commits as `aws-applied`, and nothing deployed. The workflow has `paths-ignore`, and
[GitHub does not run it when no files changed](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax).
After one new commit on `aws-deploy`, it deployed.

To deploy again **without** a change, for example after `terraform destroy`: open **Actions**, choose the last run on
`aws-deploy`, then **Re-run all jobs**.

**Keep the two branches together.** Work and commit on `aws-applied`, and use `aws-deploy` only to deploy. If you
committed directly on `aws-deploy`, bring that commit back, or the next push is rejected:

```powershell
git switch aws-applied
git merge aws-deploy
git push github aws-applied
```

**You do not have to push `aws-deploy` to keep it equal.** Every push to it with a change outside `docs/` starts paid
resources. The branch on GitHub may stay behind until you want to deploy.

On a PC where GitHub is named `origin`, write `origin` instead of `github`.

| Symptom | Cause |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The subject in the trust policy is not exactly what GitHub sends (3.3) |
| Nothing deploys after a push to `aws-deploy` | No changed files outside `docs/` in that push (see above) |
| `build` and `deploy_dev` are skipped | The run is on `aws-applied` |
| There is no **Run workflow** button | It needs `workflow_dispatch` in the file, and the file on the default branch (`main`). We do not use it |
| `AccessDenied` on `iam:...` | Run `terraform apply` in `shared`. The role must allow `ecommerce-dev-*`, `ecommerce-staging-*` and `ecommerce-prod-*` |
| `validate` says a secret is missing | Add it in 3.4 with exactly that name |
| Staging or prod waits a long time on `ecommerce-api-...` | Read the `create-db` and `migrate` logs: `aws logs tail /ecs/ecommerce-api-staging --since 20m` |
| `deploy_staging` says `no matching EC2 VPC found`, or cannot find the database `ecommerce-dev` | Dev does not exist. Staging needs dev's network and server, so deploy dev first |
| `InstanceQuotaExceeded: You reached the maximum number of instances available with free plan accounts` | Two database servers already exist, so AWS refuses a third. See below |
| Prod started without asking | The `production` environment had no required reviewer (3.6) |
| `Error acquiring the state lock` | Look at `Who`. `runner@...` is the pipeline: wait until its run has ended. If the run was cancelled, the lock stays behind. Only then: `terraform force-unlock <id>`, and read [05-teardown.md](05-teardown.md), section 5.6 |
| `... already exists`, for a role, load balancer, log group or secret | An earlier run was cancelled, and Terraform lost track of what it made. See [05-teardown.md](05-teardown.md), section 5.6 |
| Terraform wants to change the database password | The GitHub secret and the one on your PC are different |

**About `InstanceQuotaExceeded`:** this happened to us in `deploy_prod` on 2026-12-31. At that time dev, staging and prod
each had their own database server, and the Free plan allowed only two. That is why dev and staging now share one. If you
see it again:

1. Run `aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"`. Only `ecommerce-dev` and
   `ecommerce-prod` should be there. Remove any other one with the Terraform folder that created it.
2. In the same run on GitHub, click **Re-run jobs → Re-run failed jobs**. Terraform continues from what it already created.

Do not click "upgrade your account plan", which the message suggests. Upgrading ends the Free plan. Also do not leave a
failed run as it is: the load balancer and web app may already exist, and they cost money.

## 3.8 Before you stop, and done when

- A push to `aws-deploy` finished green in dev, staging and prod, and the pipeline waited for your approval.
- Prod ran the same image tag that you tested in staging.
- `aws ecr list-images --repository-name ecommerceapp-api` shows an image with the commit id.
- No AWS access key exists in GitHub.

**Destroy everything: prod, then staging, then dev.** Together they cost about $0.35 an hour. The commands are in
[05-teardown.md](05-teardown.md), section 5.1. They work from your PC, because the state is in S3.

After that, **every new push to `aws-deploy` creates dev and staging again** (and prod, if you approve), and they cost money until you destroy them.

A manual `terraform apply` uses `image_tag = "1"`, so it puts the first image back. To keep the pipeline's image,
add `-var image_tag=<commit id>`. Azure had the same trap.

Next: [04-kubernetes-local-and-eks.md](04-kubernetes-local-and-eks.md).

## My notes

- 2026-12-30: the first deployment from `aws-deploy` was successful.
- 2026-12-31: staging worked and the approval worked. Prod stopped at the Free plan database limit, so dev and staging
  now share one database server.
- 2026-12-31: **phase 3 done.** With the shared server, the pipeline was successful.
- 2026-12-31: a push by mistake started `deploy_dev`, and we cancelled it. The state of dev was empty afterwards, so
  `terraform destroy` found nothing, and the parts had to be deleted by hand.

<!-- Errors and fixes, in your own words. -->
