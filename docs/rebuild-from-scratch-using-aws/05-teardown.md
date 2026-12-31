# 5 — Teardown (leave $0 running)

> Azure version: [05-teardown.md](../rebuild-from-scratch/05-teardown.md)

**Azure:** `az group delete` was a safety net that removed anything you had forgotten.
**AWS:** there is no such net. Destroy each stack, then **check**.

## 5.1 Every time you stop working

**First:** if you opened CloudShell inside your VPC (`db-admin`, phase 2 section 2.5), delete that environment in
CloudShell with **Actions → Delete**. Terraform did not make it, so it cannot delete it, and it can block the network
from being deleted.

```powershell
$env:AWS_PROFILE = 'learn'
$env:TF_VAR_postgres_admin_password = 'x'   # destroy still needs values, as on Azure. Any value works
$env:TF_VAR_jwt_key                 = 'x'
cd E:\Doom\ECommerceProject\terraform-aws\environments

terraform "-chdir=prod" init
terraform "-chdir=prod" destroy             # check the plan, then type yes
terraform "-chdir=staging" init
terraform "-chdir=staging" destroy
terraform "-chdir=dev" destroy              # always last
```

On a PC where you have not used dev yet, run `terraform "-chdir=dev" init` first.

**The order matters: dev is last.** Staging uses dev's network and database server. If you destroy dev first, staging's
database is deleted with it, and then the destroy gets stuck, because staging's apps are still inside dev's network.
Staging also cannot be destroyed normally afterwards, because its Terraform looks for dev's server.


Skip an environment that you did not create or already destroyed. First check on GitHub that no pipeline run is still
working or waiting for approval. Reject a waiting run, or it can create prod again. Do not cancel a run while a `deploy_...` job
is working (section 5.6).

*If you destroy only staging,* the database `ecommercedb_staging` stays on dev's server, with its data. The next deployment
uses it again.

Close this PowerShell window afterwards, so that the fake values are not used by the next `apply`.

## 5.2 EKS

Follow [phase 4, section B.6](04-kubernetes-local-and-eks.md) in that exact order: Ingress, Postgres, PVC, then
`terraform destroy`.

## 5.3 Check that nothing is left

**Azure:** `az resource list -o table`. **AWS:** ask each service that costs money:

```powershell
aws eks list-clusters                 --query "clusters"
aws ecs list-clusters                 --query "clusterArns"
aws rds describe-db-instances         --query "DBInstances[].DBInstanceIdentifier"
aws elbv2 describe-load-balancers     --query "LoadBalancers[].LoadBalancerName"
aws ec2 describe-instances --filters "Name=instance-state-name,Values=running" --query "Reservations[].Instances[].InstanceId"
aws ec2 describe-volumes              --query "Volumes[].VolumeId"
aws ec2 describe-nat-gateways --filter "Name=state,Values=available" --query "NatGateways[].NatGatewayId"
aws ec2 describe-addresses            --query "Addresses[].PublicIp"
aws secretsmanager list-secrets       --query "SecretList[].Name"
```

Every answer should be `[]`. If one is not, find out which stack made it and destroy it there. For something that
Kubernetes left behind, delete it in the console. If Terraform says there is nothing to destroy, but a list is not empty, go to
section 5.6.

## 5.4 The end: remove everything

Only when you are finished with AWS:

1. `terraform destroy` in every environment that still exists: `prod`, `staging`, `dev` (last) and `eks-learning`. Then the
   check in 5.3.
2. `terraform destroy` in `shared`. This deletes the images and the GitHub role.
3. The state bucket, **last**, as on Azure. It keeps old versions, so use the console: **S3 → the bucket →
   Empty**, then **Delete**.
4. In the console, open **CloudWatch → Log groups** and delete any that are left.
5. The next day, check that your credits have stopped going down.
6. If you do not want to continue with AWS, close the account in AWS Settings.

## 5.5 Local cleanup

```powershell
kubectl config get-contexts           # delete old EKS contexts
aws logout --profile learn
aws configure list-profiles           # `learn-app` from the Bedrock extra holds no key. You can delete it in ~\.aws\config
podman rm -f bedrock-db               # the local database from the Bedrock extra, if it is still there
podman system prune                   # optional. It removes unused images and containers
```

Also delete the GitHub repository secrets, the `production` environment and the `aws-deploy` branch.

## 5.6 If Terraform lost track of its resources

**When:** a run was cancelled, or a window was closed, while `terraform apply` was working. The resources exist, but the state
file does not know them. `destroy` says there is nothing to do, and the next `apply` says `... already exists`.

**Azure:** you deleted the resource group, and everything in it was gone. **AWS:** you delete each part yourself.

**1. Check that nothing is working any more.** On GitHub, the run must have ended. If Terraform then reports a state lock from
that run, remove it with `terraform "-chdir=dev" force-unlock <id>`.

**2. Let Terraform delete what it still knows:**

```powershell
terraform "-chdir=dev" state list     # empty = Terraform knows nothing
terraform "-chdir=dev" destroy        # skip this if the list is empty
```

**3. See what is left.** This only reads. The example is for dev:

```powershell
aws ecs list-clusters --query "clusterArns"
aws elbv2 describe-load-balancers --query "LoadBalancers[].LoadBalancerName"
aws elbv2 describe-target-groups --query "TargetGroups[].TargetGroupName"
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"
aws rds describe-db-subnet-groups --query "DBSubnetGroups[].DBSubnetGroupName"
aws secretsmanager list-secrets --query "SecretList[].Name"
aws logs describe-log-groups --log-group-name-prefix /ecs/ecommerce --query "logGroups[].logGroupName"
aws iam list-roles --query "Roles[?starts_with(RoleName,'ecommerce-dev')].RoleName"
aws ec2 describe-vpcs --filters "Name=tag:Name,Values=ecommerce-dev" --query "Vpcs[].VpcId"
```

**4. Delete it in the console, in this order.** Later parts are blocked until the earlier ones are gone:

| Order | Part | Name for dev |
|---|---|---|
| 1 | ECS services, then the cluster | `ecommerce-api-dev`, `ecommerce-web-dev`, cluster `ecommerce-dev` |
| 2 | Load balancer (it costs money), then its target groups | `ecommerce-dev`, `ecommerce-api-dev`, `ecommerce-web-dev` |
| 3 | RDS database (it costs money), without a final snapshot. Then its subnet group | `ecommerce-dev` |
| 4 | VPC. This also deletes its subnets, security groups, route table and internet gateway | `ecommerce-dev` |
| 5 | Secrets, IAM roles, log groups | `ecommerce-dev/...`, `ecommerce-dev-...`, `/ecs/ecommerce-...-dev` |

The console keeps a deleted secret for at least 7 days, and its name stays reserved. To free the name at once:
`aws secretsmanager delete-secret --secret-id <name> --force-delete-without-recovery`.

Do not delete anything from `shared`: the ECR repositories, the role `github-deploy` and the state bucket.

**5. Run step 3 again.** Nothing with `dev` in its name should be left. Then the next `apply` starts clean.

*At work,* where you cannot simply delete things, people use `terraform import` instead. It tells Terraform about a resource
that already exists.

## My notes

| Date | What I destroyed | Check in 5.3 all empty? | Credits left |
|---|---|---|---|
| | | | |
