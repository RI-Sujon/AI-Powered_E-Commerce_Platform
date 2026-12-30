# 2 — Terraform: registry, network, database and app

> Azure version: [02-terraform.md](../rebuild-from-scratch/02-terraform.md).
> Days 2 and 3. Prerequisite: doc 1 done.

## 2.0 The mental model

`init`, `plan`, `apply` and `destroy` work exactly as on Azure. Only the provider changes.

| | Azure | AWS |
|---|---|---|
| Provider | `hashicorp/azurerm` | `hashicorp/aws` |
| Sign-in | your `az login` | your `aws login`, through `$env:AWS_PROFILE` |
| State | `backend "azurerm"` | `backend "s3"` |
| State locking | automatic | `use_lockfile = true` |
| Code folder | `terraform/` | `terraform-aws/` |

```text
terraform-aws/
├── modules/
│   ├── network/            NEW: Container Apps gave you this for free
│   └── ecs-service/        like modules/container-app
└── environments/
    ├── shared/             like environments/shared: the registry
    ├── dev/                like environments/dev: the database and the two apps
    └── eks-learning/       like environments/aks-learning (doc 4)
```

What a request passes through:

```text
browser ──80──> load balancer ──8080──> Web task   (every path, except:)
                              └─8080──> API task   (/api/* and /ai/*) ──5432──> RDS Postgres
```

## 2.1 Create the folders

```powershell
cd E:\Doom\ECommerceProject
mkdir terraform-aws\modules\network, terraform-aws\modules\ecs-service
mkdir terraform-aws\environments\shared, terraform-aws\environments\dev
```

Create `terraform-aws/.gitignore` first. State and plan files can contain passwords, so git must never see them:

```text
**/.terraform/*
*.tfstate
*.tfstate.*
*.tfplan
tfplan
*.auto.tfvars
```

Do commit the `.terraform.lock.hcl` files that `init` creates. They pin the provider version for both PCs.

---

# Day 2

## 2.2 `shared` stack: the image registry

**Azure:** `shared` made one ACR that held both images, plus Azure OpenAI and the pgvector allow-list.
**AWS:** `shared` makes one ECR repository for each image. RDS needs no pgvector allow-list, and Bedrock comes on
day 6.

`terraform-aws/environments/shared/providers.tf`:

```hcl
terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  backend "s3" {
    bucket       = "ecommerce-tfstate-rabiul01"
    key          = "shared/terraform.tfstate"
    region       = "ap-south-1"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = "ap-south-1"

  default_tags {
    tags = {
      project    = "ecommerce"
      stack      = "shared"
      managed_by = "terraform"
    }
  }
}
```

`terraform-aws/environments/shared/main.tf`:

```hcl
# One repository per image. On Azure, one ACR held both.
resource "aws_ecr_repository" "app" {
  for_each     = toset(["ecommerceapp-api", "ecommerceapp-web"])
  name         = each.key
  force_delete = true # lets destroy remove a repository that still holds images
}

output "repository_urls" {
  value = { for name, repo in aws_ecr_repository.app : name => repo.repository_url }
}
```

```powershell
$env:AWS_PROFILE = 'learn'
cd terraform-aws\environments\shared
terraform init
terraform plan        # expect: 2 to add
terraform apply
terraform output
```

If `init` or `plan` says it found no valid credentials, run `aws sts get-caller-identity`. If that works and
Terraform still fails, use the `credential_process` profile from
[this AWS page](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-sign-in.html).

**Push your first images** (Docker Desktop must be running):

| Azure | AWS |
|---|---|
| `az acr login --name ecommerceacrrabiuru` | `aws ecr get-login-password` piped into `docker login` |
| `ecommerceacrrabiuru.azurecr.io/...` | `<account>.dkr.ecr.ap-south-1.amazonaws.com/...` |

```powershell
$acct = aws sts get-caller-identity --query Account --output text
$reg  = "$acct.dkr.ecr.ap-south-1.amazonaws.com"
aws ecr get-login-password | docker login --username AWS --password-stdin $reg

cd ..\..\..\src\ProjectMainApp
docker build -f Project.Endpoint/Dockerfile -t "$reg/ecommerceapp-api:1" .
docker build -f Project.Web/Dockerfile      -t "$reg/ecommerceapp-web:1" .
docker push "$reg/ecommerceapp-api:1"
docker push "$reg/ecommerceapp-web:1"
aws ecr list-images --repository-name ecommerceapp-api
```

## 2.3 `network` module: what Container Apps hid from you

**Azure:** one command, `az containerapp env create`, gave you a private network, a public address and routing.
**AWS:** you build these parts:

| Part | What it does |
|---|---|
| VPC | Your private network, with addresses `10.0.x.x` |
| Subnet | A slice of the VPC inside one data centre zone |
| Internet gateway | The door between the VPC and the internet |
| Route table | The signpost. A subnet is "public" because its route table points to the internet gateway |
| Security group | A firewall around each resource. It blocks all incoming traffic until a rule allows it |

`terraform-aws/modules/network/main.tf`:

```hcl
variable "name" { type = string }

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "this" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = var.name }
}

# The door between this network and the internet.
resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = var.name }
}

# Two subnets in two zones, because the load balancer, RDS and EKS all ask for at least two.
resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.this.id
  cidr_block              = cidrsubnet(aws_vpc.this.cidr_block, 8, count.index)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name                     = "${var.name}-public-${count.index + 1}"
    "kubernetes.io/role/elb" = "1" # lets the EKS load balancer controller find it
  }
}

# This route is what makes the subnets "public".
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = { Name = "${var.name}-public" }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

output "vpc_id" { value = aws_vpc.this.id }
output "subnet_ids" { value = aws_subnet.public[*].id }
```

Now start the `dev` stack with only its network. `terraform-aws/environments/dev/providers.tf` is the same as in
`shared`, with two changes: `key = "dev/terraform.tfstate"` and `stack = "dev"`.

`terraform-aws/environments/dev/network.tf`:

```hcl
module "network" {
  source = "../../modules/network"
  name   = "ecommerce-dev"
}

# Security groups: a chain where each link accepts traffic only from the one before it.
resource "aws_security_group" "alb" {
  name   = "ecommerce-dev-alb"
  vpc_id = module.network.vpc_id
}

resource "aws_security_group" "app" {
  name   = "ecommerce-dev-app"
  vpc_id = module.network.vpc_id
}

resource "aws_security_group" "db" {
  name   = "ecommerce-dev-db"
  vpc_id = module.network.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_internet" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

# Outgoing traffic: the load balancer talks to the app; the app also needs ECR, logs and secrets.
resource "aws_vpc_security_group_egress_rule" "all_out" {
  for_each          = { alb = aws_security_group.alb.id, app = aws_security_group.app.id }
  security_group_id = each.value
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
```

```powershell
cd ..\..\terraform-aws\environments\dev
terraform fmt          # tidies the spacing. The pipeline in doc 3 checks it
terraform init
terraform plan        # expect: 15 to add
terraform apply       # network and security groups cost nothing
```

*Simplified on purpose:* real projects put the app and database in **private** subnets and add a NAT gateway,
which is billed every hour. Here the tasks have public IP addresses, but their security group accepts traffic
only from the load balancer.

**Day 2 is done when** a second `terraform plan` says "No changes", both images are in ECR, and you can explain
what stops a stranger from reaching the database.

---

# Day 3

## 2.4 `dev` stack: database, secrets and roles

`terraform-aws/environments/dev/variables.tf`:

```hcl
variable "image_tag" {
  type    = string
  default = "1"
}

# Secrets: never written in a file. Pass them as TF_VAR_postgres_admin_password and TF_VAR_jwt_key.
variable "postgres_admin_password" {
  type      = string
  sensitive = true
}

variable "jwt_key" {
  type      = string
  sensitive = true
}
```

**Database.** Azure: a Flexible Server made by hand, with `ecommercedb_dev` made by Terraform. AWS: Terraform
makes the server and the database together. `terraform-aws/environments/dev/database.tf`:

```hcl
resource "aws_db_subnet_group" "this" {
  name       = "ecommerce-dev"
  subnet_ids = module.network.subnet_ids
}

resource "aws_db_instance" "postgres" {
  identifier             = "ecommerce-dev"
  engine                 = "postgres"
  engine_version         = "16"
  instance_class         = "db.t4g.micro"
  allocated_storage      = 20
  storage_type           = "gp3"
  storage_encrypted      = true
  db_name                = "ecommercedb_dev"
  username               = "postgres"
  password               = var.postgres_admin_password
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false

  # Learning settings: they make daily destroy quick and complete. Never use them in production.
  backup_retention_period = 0
  skip_final_snapshot     = true
  apply_immediately       = true
}
```

**Secrets.** Azure: secrets inside the Container App. AWS: Secrets Manager.
`terraform-aws/environments/dev/secrets.tf`:

```hcl
locals {
  secrets = {
    "ConnectionStrings__DefaultConnection" = "Host=${aws_db_instance.postgres.address};Database=${aws_db_instance.postgres.db_name};Username=postgres;Password=${var.postgres_admin_password};SSL Mode=Require;"
    "Jwt__Key"                             = var.jwt_key
  }
}

resource "aws_secretsmanager_secret" "app" {
  for_each                = toset(["ConnectionStrings__DefaultConnection", "Jwt__Key"])
  name                    = "ecommerce-dev/${each.key}"
  recovery_window_in_days = 0 # delete at once, so tomorrow's apply can use the same name
}

resource "aws_secretsmanager_secret_version" "app" {
  for_each      = aws_secretsmanager_secret.app
  secret_id     = each.value.id
  secret_string = local.secrets[each.key]
}
```

*Why `recovery_window_in_days = 0`:* a deleted secret normally keeps its name reserved, like Key Vault
soft-delete. That would break tomorrow's `apply`.

**Roles.** Azure: a managed identity plus a role assignment. AWS: a role with a trust policy and a permission
policy. ECS needs two roles, and people often confuse them:

| Role | Who uses it | Azure version |
|---|---|---|
| Execution role | ECS, before your app starts: pull the image, read the secrets | The ACR credentials that Terraform passed in |
| Task role | Your code, while it runs | The managed identity of the Container App |

`terraform-aws/environments/dev/iam.tf`:

```hcl
# Trust policy: only ECS tasks may use these roles.
data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# Execution role: used by ECS itself to pull the image, write logs and read secrets.
resource "aws_iam_role" "execution" {
  name               = "ecommerce-dev-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "read_secrets" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [for s in aws_secretsmanager_secret.app : s.arn]
  }
}

resource "aws_iam_role_policy" "read_secrets" {
  name   = "read-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.read_secrets.json
}

# Task role: used by YOUR CODE. This is the managed identity of the app. It has no permissions yet;
# day 6 adds Bedrock here.
resource "aws_iam_role" "api_task" {
  name               = "ecommerce-dev-api-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}
```

## 2.5 `dev` stack: the two apps

**Azure:** `modules/container-app` made one Container App.
**AWS:** `modules/ecs-service` makes the parts of one Container App separately:

| Inside a Container App | On AWS |
|---|---|
| image, cpu, memory, env, secrets | Task definition |
| min replicas, revisions | Service |
| health probe | Target group health check |
| ingress | Listener rule on the shared load balancer |
| Log Analytics | CloudWatch log group |

`terraform-aws/modules/ecs-service/variables.tf`:

```hcl
variable "name" { type = string }
variable "region" { type = string }
variable "cluster_id" { type = string }
variable "image" { type = string }
variable "vpc_id" { type = string }
variable "subnet_ids" { type = list(string) }
variable "security_group_id" { type = string }
variable "listener_arn" { type = string }
variable "execution_role_arn" { type = string }
variable "task_role_arn" { type = string }

variable "path_patterns" { type = list(string) }
variable "rule_priority" { type = number }

variable "cpu" {
  type    = number
  default = 512 # 512 = 0.5 vCPU
}

variable "memory" {
  type    = number
  default = 1024 # MiB
}

variable "env_vars" {
  type    = map(string)
  default = {}
}

variable "secrets" {
  type    = map(string) # environment variable name => secret ARN
  default = {}
}
```

`terraform-aws/modules/ecs-service/main.tf`:

```hcl
resource "aws_cloudwatch_log_group" "this" {
  name              = "/ecs/${var.name}"
  retention_in_days = 3
}

# WHAT to run: image, size, settings, secrets, logs.
resource "aws_ecs_task_definition" "this" {
  family                   = var.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = var.execution_role_arn
  task_role_arn            = var.task_role_arn

  container_definitions = jsonencode([{
    name         = var.name
    image        = var.image
    essential    = true
    portMappings = [{ containerPort = 8080 }]
    environment  = [for k, v in var.env_vars : { name = k, value = v }]
    secrets      = [for k, arn in var.secrets : { name = k, valueFrom = arn }]

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.this.name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = "app"
      }
    }
  }])
}

# The list of healthy containers that the load balancer may send requests to.
resource "aws_lb_target_group" "this" {
  name                 = var.name
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = var.vpc_id
  deregistration_delay = 10

  health_check {
    path     = "/health"
    interval = 15
    timeout  = 10
  }
}

# Which URLs go to this app.
resource "aws_lb_listener_rule" "this" {
  listener_arn = var.listener_arn
  priority     = var.rule_priority

  condition {
    path_pattern { values = var.path_patterns }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

# HOW MANY to run, and where.
resource "aws_ecs_service" "this" {
  name                              = var.name
  cluster                           = var.cluster_id
  task_definition                   = aws_ecs_task_definition.this.arn
  desired_count                     = 1
  launch_type                       = "FARGATE"
  health_check_grace_period_seconds = 120
  wait_for_steady_state             = true # apply finishes only when the app is healthy

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [var.security_group_id]
    assign_public_ip = true # needed to pull images without a NAT gateway
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.this.arn
    container_name   = var.name
    container_port   = 8080
  }

  depends_on = [aws_lb_listener_rule.this]
}
```

`terraform-aws/environments/dev/app.tf`:

```hcl
data "aws_region" "current" {}

# Read-only, like the data blocks for the shared ACR on Azure.
data "aws_ecr_repository" "app" {
  for_each = toset(["ecommerceapp-api", "ecommerceapp-web"])
  name     = each.key
}

resource "aws_ecs_cluster" "this" {
  name = "ecommerce-dev"
}

resource "aws_lb" "this" {
  name               = "ecommerce-dev"
  load_balancer_type = "application"
  subnets            = module.network.subnet_ids
  security_groups    = [aws_security_group.alb.id]
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "No rule matched"
      status_code  = "404"
    }
  }
}

module "api" {
  source             = "../../modules/ecs-service"
  name               = "ecommerce-api-dev"
  region             = data.aws_region.current.region
  cluster_id         = aws_ecs_cluster.this.id
  image              = "${data.aws_ecr_repository.app["ecommerceapp-api"].repository_url}:${var.image_tag}"
  vpc_id             = module.network.vpc_id
  subnet_ids         = module.network.subnet_ids
  security_group_id  = aws_security_group.app.id
  listener_arn       = aws_lb_listener.http.arn
  path_patterns      = ["/api/*", "/ai/*"]
  rule_priority      = 10
  execution_role_arn = aws_iam_role.execution.arn
  task_role_arn      = aws_iam_role.api_task.arn

  env_vars = {
    ASPNETCORE_ENVIRONMENT = "Development"
    Jwt__Issuer            = "ECommerceProject"
    Jwt__Audience          = "ECommerceProjectUsers"
    Jwt__ExpiryMinutes     = "60"
  }

  secrets = { for name, version in aws_secretsmanager_secret_version.app : name => version.arn }

  depends_on = [aws_iam_role_policy.read_secrets, aws_iam_role_policy_attachment.execution]
}

module "web" {
  source             = "../../modules/ecs-service"
  name               = "ecommerce-web-dev"
  region             = data.aws_region.current.region
  cluster_id         = aws_ecs_cluster.this.id
  image              = "${data.aws_ecr_repository.app["ecommerceapp-web"].repository_url}:${var.image_tag}"
  vpc_id             = module.network.vpc_id
  subnet_ids         = module.network.subnet_ids
  security_group_id  = aws_security_group.app.id
  listener_arn       = aws_lb_listener.http.arn
  path_patterns      = ["/*"]
  rule_priority      = 100
  execution_role_arn = aws_iam_role.execution.arn
  task_role_arn      = null

  env_vars = {
    ASPNETCORE_ENVIRONMENT = "Development"
    ApiBaseUrl             = "http://${aws_lb.this.dns_name}"
  }

  depends_on = [aws_iam_role_policy_attachment.execution]
}

output "web_url" { value = "http://${aws_lb.this.dns_name}" }
```

**Deploy.** Secrets are environment variables for this window only, as on Azure:

```powershell
$env:AWS_PROFILE = 'learn'
$env:TF_VAR_postgres_admin_password = '<16 or more letters and digits>'
$env:TF_VAR_jwt_key                 = '<any random string, 32 or more characters>'
cd terraform-aws\environments\dev
terraform init         # again, because there is a new module
terraform plan         # expect: 23 to add, if the network is already there (38 from zero)
terraform apply
terraform output       # web_url
```

Use only letters and digits in the password. RDS refuses some symbols, and `;` would break the connection string.
Save both values in your own password manager, because you need the same ones on your other PC.

**Verify:**

| Azure | AWS |
|---|---|
| `curl https://<api-fqdn>/health` | Open `web_url` in the browser. The products page should load |
| `az containerapp logs show ...` | `aws logs tail /ecs/ecommerce-api-dev --since 10m` |

```powershell
$url = terraform output -raw web_url
curl.exe -i "$url/api/product/get-product-list"
aws ecs describe-services --cluster ecommerce-dev --services ecommerce-api-dev ecommerce-web-dev `
  --query "services[].[serviceName,runningCount,desiredCount]" --output table
```

Use `http://`, not `https://`. HTTPS needs a domain name that you own, so use only test data and throwaway
passwords on this site.

The API runs its migrations at startup because `ASPNETCORE_ENVIRONMENT` is `Development`, and the migrations
also create the `vector` extension. A new database has no products until you add some.

**When it fails:**

| Symptom | Likely cause | Look at |
|---|---|---|
| `apply` waits a long time on `aws_ecs_service` | The task starts and dies, or never becomes healthy | `aws logs tail ...`, then the service's **Events** tab in the ECS console |
| `CannotPullContainerError` | The image tag is not in ECR | `aws ecr list-images` |
| `ResourceInitializationError` about secrets | The execution role cannot read the secret | `iam.tf` |
| `Unable to assume the service linked role` | The first use of ECS in a new account | Run `terraform apply` again |
| Browser shows 503 | No healthy task behind the load balancer yet | Wait a minute, then the logs |

## 2.6 `staging` and `prod`

**Azure:** two more folders, almost the same as `dev`.
**AWS:** skip them this week. They repeat the same idea and double or triple the cost. To add one later, copy the
`dev` folder and change the names, the state `key` and the network range. As on Azure, the API does not run
migrations outside Development, so you would need to run them yourself.

## 2.7 Everyday commands

`terraform fmt`, `validate`, `plan`, `apply`, `output`, `state list` and `destroy` are the same as on Azure.

Changing only a **secret value** does not restart the app, as on Azure. Force it:

```powershell
aws ecs update-service --cluster ecommerce-dev --service ecommerce-api-dev --force-new-deployment
```

## 2.8 End of the day, and done when

```powershell
terraform destroy      # in environments\dev. Keep shared: it costs almost nothing
```

Then run the check in [05-teardown.md](05-teardown.md).

- The products page loaded through the load balancer.
- A second `terraform plan` said "No changes".
- `destroy` finished without errors, and you can `apply` again tomorrow.

Next: [03-github-actions-pipeline.md](03-github-actions-pipeline.md).

## My notes

<!-- Errors and fixes, in your own words. -->
