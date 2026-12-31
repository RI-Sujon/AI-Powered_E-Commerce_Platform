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

**The order matters: dev is last.** Staging uses dev's network and database server. If you destroy dev first, staging's
database is deleted with it, and then the destroy gets stuck, because staging's apps are still inside dev's network.
Staging also cannot be destroyed normally afterwards, because its Terraform looks for dev's server.


Skip an environment that you did not create or already destroyed. First check on GitHub that no pipeline run is still
working or waiting for approval. Reject a waiting run, or it can create prod again.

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
Kubernetes left behind, delete it in the console.

## 5.4 The end: remove everything

Only when you are finished with AWS:

1. `terraform destroy` in `dev` and `eks-learning`, then the check in 5.3.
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
podman system prune                   # optional. It removes unused images and containers
```

Also delete the GitHub repository secrets, the `production` environment and the `aws-deploy` branch.

## My notes

| Date | What I destroyed | Check in 5.3 all empty? | Credits left |
|---|---|---|---|
| | | | |
