# 2 — Terraform: registry, network, database and app

> Azure version: [02-terraform.md](../rebuild-from-scratch/02-terraform.md).
> Phase 2. Prerequisite: phase 1 done.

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
    └── eks-learning/       like environments/aks-learning (phase 4)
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

## 2.2 `shared` stack: the image registry

**Azure:** `shared` made one ACR that held both images, plus Azure OpenAI and the pgvector allow-list.
**AWS:** `shared` makes one ECR repository for each image. RDS needs no pgvector allow-list, and Bedrock comes
later, in the extra phase.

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

**Push your first images** with Podman (`podman machine start` first, if it is not running):

| Azure | AWS |
|---|---|
| `az acr login --name ecommerceacrrabiuru` | `aws ecr get-login-password`, then `podman login` |
| `docker build`, `docker push` | `podman build`, `podman push` |
| `ecommerceacrrabiuru.azurecr.io/...` | `<account>.dkr.ecr.ap-south-1.amazonaws.com/...` |

```powershell
$acct = aws sts get-caller-identity --query Account --output text
$reg  = "$acct.dkr.ecr.ap-south-1.amazonaws.com"

$pw = aws ecr get-login-password
podman login --username AWS --password $pw $reg      # Login Succeeded
Remove-Variable pw

cd ..\..\..\src\ProjectMainApp
podman build --format docker -f Project.Endpoint/Dockerfile -t "$reg/ecommerceapp-api:1" .
podman build --format docker -f Project.Web/Dockerfile      -t "$reg/ecommerceapp-web:1" .
podman push "$reg/ecommerceapp-api:1"
podman push "$reg/ecommerceapp-web:1"
aws ecr list-images --repository-name ecommerceapp-api
aws ecr list-images --repository-name ecommerceapp-web
```

*Why a variable and not a `|` pipe:* piping the password from `aws` into `podman login` failed in PowerShell with
`Your Authorization Token is invalid`. With the variable it worked. The password lasts 12 hours.
*Why `--format docker`:* it keeps the health check that is written in the Dockerfiles.

## 2.3 `network` module: what Container Apps hid from you

**You never built a network yourself on Azure.** You used one, but Azure made it for you. So this is the first
really new topic:

| What you needed | On Azure | On AWS |
|---|---|---|
| A private network for the apps | Came with `az containerapp env create` | You create a VPC and subnets |
| Internet access and an app address | Built into Container Apps | Internet gateway and route table now, load balancer in 2.5 |
| Protection for the database | Postgres firewall rules, by IP address | A security group: only your app can reach it |
| A network for Kubernetes | AKS made it | You use this same module again in phase 4 |

*Why is AWS different?* Container Apps is a fully managed service that hides the network. ECS gives you more
control, so you must bring the network yourself. Azure has the same parts, and many companies build them by hand
there too:

| Part | Simple meaning | Same thing on Azure |
|---|---|---|
| **VPC** | Your private network, with addresses `10.0.x.x` | Virtual Network (VNet) |
| **Subnet** | A smaller part of that network, in one zone (data centre area) | Subnet |
| **Internet gateway** | The door between the VPC and the internet | Built in, so you never see it |
| **Route table** | The signpost that says where traffic goes. A subnet is "public" because its route table points to the internet gateway | Route table |
| **Security group** | A firewall around each resource. It blocks all incoming traffic until a rule allows it | Network Security Group (NSG) |

*Why two subnets:* a load balancer and a database subnet group both need two zones.

The one thing to remember is the direction of the traffic. Each part accepts traffic only from the one before it:

```text
internet ──80──> load balancer ──8080──> app ──5432──> database
```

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

A **module** only describes the network. Nothing exists until an environment uses it, so start the `dev` stack with
only its network. `terraform-aws/environments/dev/providers.tf` is the same as in `shared`, with two changes:
`key = "dev/terraform.tfstate"` and `stack = "dev"`.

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

*How to read a rule:* `security_group_id` is the group that **receives** the traffic. `referenced_security_group_id`
is who may **send** it. So `db_from_app` means "the database accepts port 5432 from the app". It names a group, not
an IP address, so it still works when the app gets a new address.

```powershell
cd E:\Doom\ECommerceProject\terraform-aws\environments\dev
$env:AWS_PROFILE = 'learn'
terraform fmt          # tidies the spacing. The pipeline in phase 3 checks it
terraform init
terraform plan         # expect: 15 to add
terraform apply        # network and security groups cost nothing
```

Where the 15 come from:

| Count | What |
|---|---|
| 1 | VPC |
| 2 | Subnets |
| 1 | Internet gateway |
| 1 + 2 | Route table, and its link to each subnet |
| 3 | Security groups: load balancer, app, database |
| 3 | Rules for incoming traffic, one for each group |
| 2 | Rules for outgoing traffic, for the load balancer and the app |

Look at what you made: in the console, open **VPC → Your VPCs**, choose the VPC, then the **Resource map** tab. It draws
the subnets, the route table and the internet gateway.

*Simplified on purpose:* real projects put the app and database in **private** subnets and add a NAT gateway,
which is billed every hour. Here the tasks have public IP addresses, but their security group accepts traffic
only from the load balancer.

**2.3 is done when** a second `terraform plan` says "No changes", both images are in ECR, and you can explain
what stops a stranger from reaching the database.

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
  instance_class         = "db.t3.micro"
  allocated_storage      = 20
  storage_type           = "gp3"
  storage_encrypted      = true
  db_name                = "ecommercedb_dev"
  username               = "postgres"
  password               = var.postgres_admin_password
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false

  # Learning settings: they make destroy quick and complete. Never use them in production.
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
  recovery_window_in_days = 0 # delete at once, so the next apply can use the same name
}

resource "aws_secretsmanager_secret_version" "app" {
  for_each      = aws_secretsmanager_secret.app
  secret_id     = each.value.id
  secret_string = local.secrets[each.key]
}
```

*Why `recovery_window_in_days = 0`:* a deleted secret normally keeps its name reserved, like Key Vault
soft-delete. That would break the next `apply`.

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
# the Bedrock phase adds them here.
resource "aws_iam_role" "api_task" {
  name               = "ecommerce-dev-api-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}
```

**Apply this part first**, so that the database is ready before the apps need it. **From here you use credits:** the
database costs about $0.03 an hour.

You choose two secret values yourself. They are environment variables for this window only, as on Azure:

```powershell
cd E:\Doom\ECommerceProject\terraform-aws\environments\dev
$env:AWS_PROFILE = 'learn'
$env:TF_VAR_postgres_admin_password = '<16 or more letters and digits>'
$env:TF_VAR_jwt_key                 = '<any random string, 32 or more characters>'
terraform fmt
terraform plan         # expect: 10 to add, if the network is already there
terraform apply        # the database takes several minutes
```

Use only letters and digits in the password. RDS refuses some symbols, and `;` would break the connection string.
Save both values in your own password manager, because you need the same ones in every new window and on your other
PC. Never put them in a file in the repo. Terraform also stores them in the state file, which is why the state bucket
must stay private.

**Verify:**

| Azure | AWS |
|---|---|
| `az postgres flexible-server show ...` | `aws rds describe-db-instances` |
| `az keyvault secret list ...` | `aws secretsmanager list-secrets` |

```powershell
aws rds describe-db-instances --query "DBInstances[].[DBInstanceIdentifier,DBInstanceStatus,PubliclyAccessible]" --output table
aws secretsmanager list-secrets --query "SecretList[].Name"
```

The database should be `available`, with public access `False`. You cannot connect to it from your PC, and that is
correct: only the app may reach it.

**When it fails** (both of these really happened, on 2026-12-30):

| Symptom | Cause | Fix |
|---|---|---|
| RDS refuses the password | It has a symbol that RDS does not allow: `/`, `@`, `"` or a space | Set `$env:TF_VAR_postgres_admin_password` again with only letters and digits, then `terraform apply` |
| `apply` waits a long time (about 23 minutes for us), then fails. The database status is `insufficient-capacity` | AWS had no free `db.t4g.micro` machine in Mumbai at that time. Your code is correct | Use another size. We changed `instance_class` to `db.t3.micro`, which is in the code above |

If the database is slow, do not wait without looking. Ask RDS what is happening, in a second PowerShell window:

```powershell
$env:AWS_PROFILE = 'learn'
aws rds describe-db-instances --db-instance-identifier ecommerce-dev --query "DBInstances[0].DBInstanceStatus"
aws rds describe-events --source-type db-instance --source-identifier ecommerce-dev --duration 120 --query "Events[].[Date,Message]" --output table
```

After you change the size, run `terraform plan`. It should say that `aws_db_instance.postgres` **must be replaced**,
because the failed database cannot be used. If it says "updated in-place", use
`terraform apply "-replace=aws_db_instance.postgres"`. This deletes the failed database, which has no data in it.

*Compare with Azure:* it is the same kind of problem as with AKS, where your subscription did not allow the B-series
sizes and you moved to `Standard_D2as_v4`. A size in the price list is not always a size you can get.

**Stopping here?** Run `terraform destroy` in this folder. It also removes the free network, and `terraform apply` brings
both back (25 to add).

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

variable "run_migrations" {
  type        = bool
  default     = false
  description = "Run the migration bundle from the same image before the app starts"
}

variable "create_database" {
  type        = bool
  default     = false
  description = "Create the app's database and user on a shared server first. Use it together with run_migrations"
}

variable "admin_connection_secret_arn" {
  type        = string
  default     = null
  description = "Secret with the admin connection string of the shared server. Needed when create_database is true"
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

locals {
  environment = [for k, v in var.env_vars : { name = k, value = v }]
  secrets     = [for k, arn in var.secrets : { name = k, valueFrom = arn }]

  log_options = {
    "awslogs-group"         = aws_cloudwatch_log_group.this.name
    "awslogs-region"        = var.region
    "awslogs-stream-prefix" = "app"
  }

  # Only for an app that shares a database server: creates the app's own database and user on it, and stops.
  # It is the only container that gets the admin connection.
  create_db_container = {
    name             = "create-db"
    image            = "public.ecr.aws/docker/library/postgres:16-alpine" # has psql, the PostgreSQL command line
    essential        = false
    entryPoint       = ["/bin/sh", "-c"]
    command          = [replace(file("${path.module}/create-db.sh"), "\r", "")]
    secrets          = concat(local.secrets, [{ name = "ADMIN_CONNECTION", valueFrom = coalesce(var.admin_connection_secret_arn, "unused") }])
    logConfiguration = { logDriver = "awslogs", options = local.log_options }
  }

  wait_for_create_db = { dependsOn = [{ containerName = "create-db", condition = "SUCCESS" }] }

  # Runs before the app, updates the database, and stops. If it fails, the app does not start and the old version stays.
  migrate_container = {
    name             = "migrate"
    image            = var.image
    essential        = false
    entryPoint       = ["/app/efbundle"]
    environment      = local.environment
    secrets          = local.secrets
    logConfiguration = { logDriver = "awslogs", options = local.log_options }
  }

  wait_for_migrate = { dependsOn = [{ containerName = "migrate", condition = "SUCCESS" }] }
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

  container_definitions = jsonencode(concat(
    [for c in [local.create_db_container] : c if var.create_database],
    [for c in [local.migrate_container] : merge(c, { for k, v in local.wait_for_create_db : k => v if var.create_database }) if var.run_migrations],
    [merge(
      {
        name             = var.name
        image            = var.image
        essential        = true
        portMappings     = [{ containerPort = 8080 }]
        environment      = local.environment
        secrets          = local.secrets
        logConfiguration = { logDriver = "awslogs", options = local.log_options }
      },
      { for k, v in local.wait_for_migrate : k => v if var.run_migrations },
    )],
  ))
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

`terraform-aws/modules/ecs-service/create-db.sh`. Only staging uses it (section 2.6), but the file must exist for every
environment, because `main.tf` reads it:

```bash
# Creates one database, with its own user, on a server that already exists. Safe to run again and again.
set -eu

# Reads one value from a connection string, for example Host from "Host=a;Database=b;..."
get() { printf '%s' "$1" | tr ';' '\n' | sed -n "s/^$2=//p"; }

# Sign in as the server admin...
export PGHOST="$(get "$ADMIN_CONNECTION" Host)"
export PGUSER="$(get "$ADMIN_CONNECTION" Username)"
export PGPASSWORD="$(get "$ADMIN_CONNECTION" Password)"
export PGSSLMODE=require

# ...and create what the app's own connection string asks for.
export NEW_DB="$(get "$ConnectionStrings__DefaultConnection" Database)"
export NEW_USER="$(get "$ConnectionStrings__DefaultConnection" Username)"
export NEW_PASSWORD="$(get "$ConnectionStrings__DefaultConnection" Password)"

psql -v ON_ERROR_STOP=1 -d postgres <<'SQL'
\getenv db NEW_DB
\getenv usr NEW_USER
\getenv pw NEW_PASSWORD
SELECT format('CREATE ROLE %I LOGIN', :'usr') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'usr') \gexec
ALTER ROLE :"usr" PASSWORD :'pw';
GRANT :"usr" TO CURRENT_USER;
SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'usr') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'db') \gexec
\connect :db
CREATE EXTENSION IF NOT EXISTS vector;
SQL
echo "Database $NEW_DB is ready"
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

  secrets = { for name, version in aws_secretsmanager_secret_version.app : name => version.secret_arn }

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

**Deploy.** In a new window, set the profile and the two `TF_VAR_...` values from 2.4 again, with the same values.

```powershell
cd E:\Doom\ECommerceProject\terraform-aws\environments\dev
terraform fmt -recursive ..\..
terraform init         # again, because there is a new module
terraform plan         # expect: 13 to add after 2.4 (38 from zero)
terraform apply
terraform output       # web_url
```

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

### Make an admin user with SQL

A new database has no admin. The app stores a password as a BCrypt hash, so do not insert a user with a plain
password. **Register normally on the website, then change the role with SQL.**

| | Azure | AWS |
|---|---|---|
| Can your PC reach the database? | Yes, if a firewall rule allowed your IP address | No, it is private |
| A terminal in the browser | Azure Cloud Shell | AWS CloudShell, opened **inside your VPC** |

1. **Register** on your website with the email address you want for the admin.
2. **Copy the database address.** In the console: **RDS → Databases → `ecommerce-dev` → Connectivity & security →
   Endpoint**.
3. **Open a terminal inside your network.** Search **CloudShell**, then **+ → Create VPC environment**:
   - Name: `db-admin`
   - VPC: `ecommerce-dev`
   - Subnet: `ecommerce-dev-public-1`
   - Security group: `ecommerce-dev-app`, because the database accepts only that group
4. **Connect.** It asks for your database password, and nothing appears while you type it:

```bash
psql "host=<endpoint> port=5432 dbname=ecommercedb_dev user=postgres sslmode=require"
```

5. **Change the role.** Keep the double quotes, and write the email in small letters:

```sql
UPDATE "Users" SET "Role" = 'Admin' WHERE "Email" = 'you@example.com';
SELECT "Id", "Email", "Role" FROM "Users";
```

   It should print `UPDATE 1`. Type `\q` to leave.
6. **Log out of the website and log in again.** The role is stored in the login token, so the old login still says
   Customer.
7. **Delete the environment:** in CloudShell, choose `db-admin`, then **Actions → Delete**. It uses your network, so it
   can block `terraform destroy`.

`terraform destroy` also deletes this database, so you repeat these steps after the next `apply`.

**When it fails:**

| Symptom | Likely cause | Look at |
|---|---|---|
| `apply` waits a long time on `aws_ecs_service` | The task starts and dies, or never becomes healthy | `aws logs tail ...`, then the service's **Events** tab in the ECS console |
| `CannotPullContainerError` | The image tag is not in ECR | `aws ecr list-images` |
| `ResourceInitializationError` about secrets | The execution role cannot read the secret | `iam.tf` |
| `Unable to assume the service linked role` | The first use of ECS in a new account | Run `terraform apply` again |
| Browser shows 503 | No healthy task behind the load balancer yet | Wait a minute, then the logs |

## 2.6 `staging` and `prod`

**Azure:** two more folders, almost the same as `dev`. They shared one Postgres server and one Container Apps environment.
**AWS:** the same two folders, `environments/staging` and `environments/prod`. The Free plan refused a third database
server, so we have two:

```text
dev's network                                              prod's network
  dev apps      ──> database ecommercedb_dev      ┐          prod apps ──> server ecommerce-prod
  staging apps  ──> database ecommercedb_staging  ┘                          database ecommercedb_prod
                    both on the server ecommerce-dev
```

*Why prod is alone:* a mistake in dev or staging cannot touch prod's data. Many companies save money the same way: they
share small servers for testing, and keep prod separate.
*The price of sharing:* if dev's server is down, staging is down too. And **dev must be destroyed last** (phase 5).

The pipeline creates staging and prod in phase 3, so do not apply them from your PC. Start with copies of `dev`, and make
these changes:

| In | `dev` | `staging` | `prod` |
|---|---|---|---|
| State `key` in `providers.tf` | `dev/...` | `staging/...` | `prod/...` |
| All names | `ecommerce-dev` | `ecommerce-staging` | `ecommerce-prod` |
| Network and database server | its own | **dev's** | its own |
| Database name | `ecommercedb_dev` | `ecommercedb_staging` | `ecommercedb_prod` |
| Database user of the app | `postgres` | `ecommerce_staging` | `postgres` |
| `ASPNETCORE_ENVIRONMENT` | `Development` | `Staging` | `Production` |
| `run_migrations` for the API | not set | `true` | `true` |
| `create_database` for the API | not set | `true` | not set |

### How staging uses dev's server

**1. The network.** The server is private, so staging's apps must be inside dev's network. `data` blocks find that network.
They only read, like the `data` block for the shared ACR on Azure. `environments/staging/network.tf`:

```hcl
# Staging lives in dev's network, because the shared database is private and only reachable from there.
# "data" only reads: this stack can never change or delete dev's network.
data "aws_vpc" "dev" {
  tags = { Name = "ecommerce-dev" }
}

data "aws_subnets" "dev" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.dev.id]
  }
}

# Security groups: a chain where each link accepts traffic only from the one before it.
resource "aws_security_group" "alb" {
  name   = "ecommerce-staging-alb"
  vpc_id = data.aws_vpc.dev.id
}

resource "aws_security_group" "app" {
  name   = "ecommerce-staging-app"
  vpc_id = data.aws_vpc.dev.id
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

# One extra rule on dev's database firewall: staging's app may connect too. Destroying staging removes it again.
resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = data.aws_security_group.dev_db.id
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

**2. The server.** `environments/staging/database.tf` creates nothing. It only finds dev's server:

```hcl
# Staging has no database server of its own. It uses dev's server, with its own database and its own user.
# The Free plan refused a third server, so dev and staging share one, and prod has a separate one.
data "aws_db_instance" "dev" {
  db_instance_identifier = "ecommerce-dev"
}

data "aws_security_group" "dev_db" {
  name   = "ecommerce-dev-db"
  vpc_id = data.aws_vpc.dev.id
}

# The admin connection of dev's server. Only the create-db container uses it, to create ecommercedb_staging.
data "aws_secretsmanager_secret" "dev_admin_connection" {
  name = "ecommerce-dev/ConnectionStrings__DefaultConnection"
}
```

**3. The database and its user.** On Azure, Terraform made each database on the shared server, because your PC and the agent
could reach it. Here only containers inside the network can reach it. So before the API starts, two small containers run
one after the other:

| Container | What it does | Signs in as |
|---|---|---|
| `create-db` | Creates `ecommercedb_staging` and the user `ecommerce_staging`, if they do not exist | dev's `postgres` admin |
| `migrate` | Creates or updates the tables | `ecommerce_staging` |
| the API | Runs the app | `ecommerce_staging` |

`ecommerce_staging` cannot read dev's tables. The API container never gets the admin password. In a company, you would
use a separate admin secret for this, and not dev's.

**4. The other files.** `environments/staging/secrets.tf`:

```hcl
locals {
  secrets = {
    "ConnectionStrings__DefaultConnection" = "Host=${data.aws_db_instance.dev.address};Database=ecommercedb_staging;Username=ecommerce_staging;Password=${var.postgres_admin_password};SSL Mode=Require;"
    "Jwt__Key"                             = var.jwt_key
  }
}

resource "aws_secretsmanager_secret" "app" {
  for_each                = toset(["ConnectionStrings__DefaultConnection", "Jwt__Key"])
  name                    = "ecommerce-staging/${each.key}"
  recovery_window_in_days = 0 # delete at once, so the next apply can use the same name
}

resource "aws_secretsmanager_secret_version" "app" {
  for_each      = aws_secretsmanager_secret.app
  secret_id     = each.value.id
  secret_string = local.secrets[each.key]
}
```

In `app.tf`, use `data.aws_vpc.dev.id` and `data.aws_subnets.dev.ids` instead of `module.network...`, and give the API
module these lines:

```hcl
  create_database             = true
  admin_connection_secret_arn = data.aws_secretsmanager_secret.dev_admin_connection.arn
  run_migrations              = true
```

In `iam.tf`, the execution role must also be allowed to read dev's connection:

```hcl
    resources = concat([for s in aws_secretsmanager_secret.app : s.arn], [data.aws_secretsmanager_secret.dev_admin_connection.arn])
```

*Same network range in dev and prod (`10.0.0.0/16`):* that is fine, because the two networks are not connected. Companies
that connect their networks give each one a different range.
*Smaller than Azure on purpose:* prod had 2 copies with 1 CPU on Azure. Here it has 1 copy with 0.5 vCPU, to save credits
and stay under the account limit (normally 6 Fargate vCPUs, and a new account can have less).

## 2.7 Everyday commands

`terraform fmt`, `validate`, `plan`, `apply`, `output`, `state list` and `destroy` are the same as on Azure.

Changing only a **secret value** does not restart the app, as on Azure. Force it:

```powershell
aws ecs update-service --cluster ecommerce-dev --service ecommerce-api-dev --force-new-deployment
```

## 2.8 Before you stop, and done when

**First delete the CloudShell environment** `db-admin`, if you made one (CloudShell → **Actions → Delete**). It holds a
network connection in your VPC, so `destroy` can get stuck on the subnet or the security group.

```powershell
terraform destroy      # in environments\dev. Keep shared: it costs almost nothing
```

Then run the check in [05-teardown.md](05-teardown.md).

- The products page loaded through the load balancer.
- A second `terraform plan` said "No changes".
- You made an admin user, and it can log in.
- `destroy` finished without errors, and you can `apply` again next time.
- You committed the phase:

```powershell
cd E:\Doom\ECommerceProject
git add docs terraform-aws
git status             # no tfstate, tfplan or .terraform files in the list
git commit -m "Phase 2: Terraform for AWS"
git push github aws-applied
```

Next: [03-github-actions-pipeline.md](03-github-actions-pipeline.md).

## My notes

<!-- Errors and fixes, in your own words. -->
