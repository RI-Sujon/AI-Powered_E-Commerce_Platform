# 0 — Cost and account rules (read first)

> Azure version: [00-cost-and-account-rules.md](../rebuild-from-scratch/00-cost-and-account-rules.md)

## What is the same, and what is different

| | Azure free trial | AWS Free plan |
|---|---|---|
| Credit | Usually $200 | $100, and up to $100 more for starter activities |
| Time | 30 days | 6 months, or until the credits are used |
| When it ends | The subscription becomes read-only | The account closes by itself. You have 90 days to get it back by upgrading, then AWS deletes everything |
| Can it charge you? | Not until you upgrade | Not until you upgrade |
| Free managed Kubernetes control plane? | Yes (AKS Free tier) | **No. EKS costs $0.10 an hour, even with no nodes** |

Source for the AWS column: [AWS Free Tier plans](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.md)
and [EKS pricing](https://aws.amazon.com/eks/pricing/).

## Account rules

1. **Never click "Upgrade" or "Activate advanced features".** Activating
   [cannot be undone](https://docs.aws.amazon.com/accounts/latest/reference/activate-advanced-features.html).
   It needs the paid plan and makes you responsible for all costs.
2. Do not open a second account for more credits. The [terms](https://aws.amazon.com/free/terms) give credits
   for one account only, as on Azure.
3. Your project has one region, **Mumbai (`ap-south-1`)**. AWS chose it from your country. Use it everywhere.

## Cost per thing

On-demand prices for `ap-south-1`, from the AWS price list files on 2026-12-30:

| Thing | Per hour | 4 hours | Forgotten for one night (12 h) |
|---|---|---|---|
| Load balancer, with its 2 public IP addresses | $0.034 | $0.14 | $0.41 |
| 2 Fargate tasks (0.5 vCPU, 1 GB each), with public IPs | $0.062 | $0.25 | $0.74 |
| RDS `db.t3.micro` with 20 GB | $0.030 | $0.12 | $0.36 |
| **Whole app stack (phases 2 and 3)** | **about $0.13** | **$0.50** | **$1.51** |
| **dev, staging and prod together (phase 3), with 2 database servers** | **about $0.35** | **$1.39** | **$4.18** |
| **EKS: control plane, 1 node, 1 load balancer (phase 4)** | **$0.24** | **$0.97** | **$2.91** |

These cost nothing, or less than a cent a day: the state bucket, ECR images, IAM roles, the VPC, subnets and
security groups. Traffic, logs, secrets and any tax are extra but small at this size.

## The phases, and what may stay running

| Phase | Do | Keep running when you stop working? |
|---|---|---|
| 0, 1 | Account, sign-in and state bucket | Yes, it is free |
| 2, sections 2.1 to 2.3 | Registry and network | Yes, it is almost free |
| 2, sections 2.4 and 2.5 | Database and app | **No. Destroy before you stop** |
| 3 | Pipeline | **No** |
| 4 | Kubernetes on EKS | **Never** |
| Extra | AI on Bedrock, and a full test | **No** |
| 5 | Teardown | Everything gone |
| 6 | Self-test: rebuild without notes | **No** |

## Rules

1. Destroy `dev`, `staging`, `prod` and `eks-learning` every time you stop working, even if you continue tomorrow.
2. The Free plan refused a third database server. So dev and staging share one, and prod has its own (phase 2, section 2.6).
3. Never run `eks-learning` at the same time as the other environments.
4. Look at your credits each time you start working: the account menu at the top right of the console.
5. Run the check in [05-teardown.md](05-teardown.md) before you close the laptop. On Azure this was
   `az resource list -o table`.

## My notes

- 2026-12-30: Free plan, $100 in credits, 183 days remaining.
