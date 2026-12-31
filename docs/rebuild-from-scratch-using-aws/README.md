# Rebuild from scratch using AWS — hands-on runbook

Goal: rebuild this whole project on **AWS**, in the same order as the Azure runbook in
[../rebuild-from-scratch/](../rebuild-from-scratch/README.md): foundation → Terraform → pipeline →
Kubernetes (local) → managed Kubernetes → teardown → self-test.

Every step says what you did on **Azure** first, then the **AWS** version, so you learn only what is new.

| Phase | AWS doc | Azure doc it follows | You will have, when done |
|---|---|---|---|
| 0 | [00-cost-and-account-rules.md](00-cost-and-account-rules.md) | [00](../rebuild-from-scratch/00-cost-and-account-rules.md) | A plan that keeps the work free, or far under $10 |
| 1 | [01-aws-foundation.md](01-aws-foundation.md) | [01](../rebuild-from-scratch/01-azure-foundation.md) | CLI sign-in and the Terraform state bucket |
| 2 | [02-terraform.md](02-terraform.md) | [02](../rebuild-from-scratch/02-terraform.md) | Image registry, network, database and the app, all from Terraform |
| 3 | [03-github-actions-pipeline.md](03-github-actions-pipeline.md) | [03](../rebuild-from-scratch/03-azure-devops-pipeline.md) | A pipeline that signs in to AWS without a stored key |
| 4 | [04-kubernetes-local-and-eks.md](04-kubernetes-local-and-eks.md) | [04](../rebuild-from-scratch/04-kubernetes-local-and-aks.md) | The stack on a local cluster, then on EKS |
| Extra | AI on Amazon Bedrock, after phase 4. Not written yet | [ai-integration](../ai-integration/README.md) | The AI features on AWS |
| 5 | [05-teardown.md](05-teardown.md) | [05](../rebuild-from-scratch/05-teardown.md) | Everything deleted and checked, $0 running |
| 6 | [06-self-test.md](06-self-test.md) | [06](../rebuild-from-scratch/06-self-test.md) | Proof that you remember it |

Extra file, for any time: [azure-vs-aws-services.md](azure-vs-aws-services.md) lists everything we used on Azure and
Azure DevOps, and what replaces it on AWS.

The phase number is the same as the file number, and it matches the Azure runbook. Commit when a phase is done.
There are no fixed days, but one rule about time stays: destroy what costs money **before you stop working**.

## Azure to AWS dictionary

This is the short version. The full list is in [azure-vs-aws-services.md](azure-vs-aws-services.md).

| What you used on Azure | On AWS | What is different |
|---|---|---|
| Subscription | Project (one AWS account) | |
| Resource group | Tags and Terraform state | There is no group to delete. `terraform destroy` is the cleanup |
| `az login` | `aws login` | |
| Managed identity | IAM role | |
| Role assignment | IAM policy attached to the role | Who may use it and what it may do are two separate policies |
| Storage account for tfstate | S3 bucket | |
| Container Registry (ACR) | ECR | One repository per image |
| Container Apps environment | VPC + ECS cluster + load balancer | Azure hid the network. Here you build it |
| Container App | ECS task definition + ECS service, on Fargate | |
| PostgreSQL Flexible Server | RDS for PostgreSQL | |
| Key Vault | Secrets Manager | |
| Azure Cache for Redis | ElastiCache | Not used here: the API falls back to its in-memory cache |
| Azure DevOps | GitHub Actions | |
| AKS | EKS | |
| Azure OpenAI | Amazon Bedrock | |
| Docker Desktop on your PC | Podman | Same commands. Not an AWS change, only a new tool on your PC |

## How to use this so it sticks

Use the same loop as on Azure:

1. **Read the Azure line first** and remember what you did there.
2. **Guess the AWS version** before you read it. Wrong is fine.
3. **Type the code and commands.** Do not paste what you have not typed once.
4. **Run it.** When something fails, read the error before you look anything up. Write the error and the
   fix in the "My notes" part at the end of each doc.
5. **Before the next phase, redo one step without the doc** (see phase 6).

## The ideas that carry over, and the 3 that are new

These are the same as on Azure: Terraform compares files, state and the real cloud; state lives in cloud
storage that must exist first; modules are templates and environments are what you apply; the pipeline only
gives Terraform an image tag; no secrets in git; Kubernetes reconciles towards the state you declare.

These are new:

1. **You own the network.** Nothing can reach anything until a route and a security group allow it.
2. **A role has two sides.** The *trust policy* says who may use the role. The *permission policy* says what
   the role may do. Most `AccessDenied` errors are one of these two.
3. **Nothing groups your resources.** If Terraform did not create it, `terraform destroy` will not delete it.

## Working on two PCs

The state is in S3, so both PCs see the same infrastructure. On the second PC:

- Install the tools and sign in (phase 1, sections 1.0 and 1.1).
- Clone from GitHub: `git clone -b aws-applied https://github.com/RI-Sujon/AI-Powered_E-Commerce_Platform.git`
- Run `terraform init` once in each environment folder.
- Set the `TF_VAR_...` secrets again, with **the same values**. A different password changes the database.

Before you leave a PC: destroy what costs money, then commit and push. When you sit down at the other: pull.

## Honest warnings

- The Terraform here passed `terraform validate` and an offline plan with Terraform 1.15.8 and AWS provider
  6.75.0 on 2026-12-30. The Kubernetes overlay was rendered with `kubectl kustomize`. **Phases 1 and 2, and the
  dev and staging parts of phase 3, have also worked on real AWS.** Prod stopped at a Free plan limit, so dev and
  staging now share one database server. That new staging was tested offline only. Phase 4 has not run yet, so expect to fix something, and write down what you changed.
- Left running, these resources use up your credits. Read phase 0 first.
