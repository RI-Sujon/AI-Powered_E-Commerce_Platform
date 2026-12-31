# 4 — Kubernetes: local (K1–K6), then EKS

> Azure version: [04-kubernetes-local-and-aks.md](../rebuild-from-scratch/04-kubernetes-local-and-aks.md). Phase 4.

## Part A — Local cluster ($0, optional)

**Your old local cluster ran inside Docker Desktop, so it is gone now that you use Podman.** You already finished K1 to
K6, so you can go straight to Part B. If you want local practice again, we first need a new local cluster that works
with Podman (for example with `kind`). That setup is not written or tested yet.

**This part is the same as before.** Kubernetes does not change between clouds. Follow
[Part A of the Azure doc](../rebuild-from-scratch/04-kubernetes-local-and-aks.md) and bring the stack up from
memory with `kubectl apply -k k8s/overlays/dev`. It is a good test of what you still know.

One thing is new since then: `ingress-nginx` from K4
[no longer gets security fixes](https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/index.html). It is
fine on your own PC. Do not use it on EKS.

## Part B — EKS: about 4 hours and $1, then destroy

### B.0 AKS and EKS side by side

| | AKS | EKS |
|---|---|---|
| Control plane | Free | $0.10 an hour |
| Network | Made for you | You give it a VPC. We reuse `modules/network` |
| Node | `Standard_D2as_v4` | `m7i-flex.large` (2 vCPU, 8 GB) |
| Image pull | `AcrPull` role assignment | `AmazonEC2ContainerRegistryPullOnly` on the node role |
| Disks for a PVC | Built in | Install the EBS CSI add-on and create a StorageClass |
| metrics-server | Built in | Install the add-on |
| Pod signs in to the cloud | Workload Identity | Pod Identity |
| `az aks get-credentials` | | `aws eks update-kubeconfig` |

Before you start:

1. `prod`, `staging` and `dev` are destroyed. Run the check in [05-teardown.md](05-teardown.md).
2. `shared` still exists, and both images with tag `1` are in ECR.
3. `kubectl version --client` and `helm version` work. If not: `winget install Kubernetes.kubectl` and
   `winget install Helm.Helm`, then open a new PowerShell window. Helm is only for B.5.
4. These free checks are good. They create nothing:

```powershell
$env:AWS_PROFILE = 'learn'      # in every new PowerShell window
aws ecr describe-images --repository-name ecommerceapp-api --image-ids imageTag=1 --query "imageDetails[].imageTags"
aws ecr describe-images --repository-name ecommerceapp-web --image-ids imageTag=1 --query "imageDetails[].imageTags"
aws ec2 describe-instance-types --filters Name=free-tier-eligible,Values=true --query "InstanceTypes[].InstanceType"
aws service-quotas get-service-quota --service-code ec2 --quota-code L-1216C47A --query "Quota.Value"
aws eks describe-addon-versions --kubernetes-version 1.36 --query "addons[?addonName=='metrics-server' || addonName=='aws-ebs-csi-driver' || addonName=='eks-pod-identity-agent'].addonName"
```

| Check | Good answer | If not |
|---|---|---|
| The two image checks | A list with `1` in it | `ImageNotFoundException`: write another tag from `aws ecr list-images` as `newTag` in B.3 |
| Instance types | The list has `m7i-flex.large` | Stop. The Free plan refuses other types |
| Quota | `2.0` or more. It counts vCPUs, and our node has 2 | Ask for an increase in the console, under **Service Quotas** |
| Add-ons | All three names | Stop, and check the Kubernetes version |

5. Set a stopwatch. Destroy is always the last step.

*Kubernetes version:* we use 1.36. EKS also has 1.37 now, but 1.36 has
[standard support until August 2027](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html), so it costs
the normal price.

**Git:** commit phase 4 on `aws-applied`, and do **not** push it to `aws-deploy`. That push would create dev and staging
again and cost money. The pipeline does not deploy EKS. You do that from your PC.

### B.1 Provision

```powershell
cd E:\Doom\ECommerceProject
mkdir terraform-aws\environments\eks-learning
```

`providers.tf` is the same as in `shared`, with `key = "eks-learning/terraform.tfstate"` and
`stack = "eks-learning"`. The state is in S3 from the start, so either PC can destroy the cluster.

`terraform-aws/environments/eks-learning/main.tf`:

```hcl
module "network" {
  source = "../../modules/network"
  name   = "eks-ecommerce-learning"
}

# --- Role for the control plane ---
data "aws_iam_policy_document" "trust" {
  for_each = {
    cluster = "eks.amazonaws.com"
    node    = "ec2.amazonaws.com"
  }

  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = [each.value]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name               = "eks-learning-cluster"
  assume_role_policy = data.aws_iam_policy_document.trust["cluster"].json
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

# --- Role for the node. The third policy is the AWS version of AcrPull. ---
resource "aws_iam_role" "node" {
  name               = "eks-learning-node"
  assume_role_policy = data.aws_iam_policy_document.trust["node"].json
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",
    "AmazonEKS_CNI_Policy",
    "AmazonEC2ContainerRegistryPullOnly",
  ])
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}

resource "aws_eks_cluster" "this" {
  name     = "eks-ecommerce-learning"
  version  = "1.36"
  role_arn = aws_iam_role.cluster.arn

  vpc_config {
    subnet_ids = module.network.subnet_ids
  }

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true # you may use kubectl right away
  }

  upgrade_policy {
    support_type = "STANDARD" # never move to the expensive extended support
  }

  depends_on = [aws_iam_role_policy_attachment.cluster]
}

resource "aws_eks_node_group" "this" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "one-node"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = module.network.subnet_ids
  instance_types  = ["m7i-flex.large"]
  disk_size       = 20

  scaling_config {
    min_size     = 1
    desired_size = 1
    max_size     = 1
  }

  depends_on = [aws_iam_role_policy_attachment.node]
}

output "vpc_id" { value = module.network.vpc_id }
```

`terraform-aws/environments/eks-learning/addons.tf`, the parts that AKS gave you ready-made:

```hcl
# Lets a pod use an IAM role. This is AWS's version of Workload Identity.
resource "aws_eks_addon" "pod_identity" {
  cluster_name = aws_eks_cluster.this.name
  addon_name   = "eks-pod-identity-agent"
  depends_on   = [aws_eks_node_group.this]
}

data "aws_iam_policy_document" "pod_trust" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

# Disks for PersistentVolumeClaims. AKS had this built in.
resource "aws_iam_role" "ebs_csi" {
  name               = "eks-learning-ebs-csi"
  assume_role_policy = data.aws_iam_policy_document.pod_trust.json
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.ebs_csi.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEBSCSIDriverPolicyV2"
}

resource "aws_eks_addon" "ebs_csi" {
  cluster_name = aws_eks_cluster.this.name
  addon_name   = "aws-ebs-csi-driver"

  pod_identity_association {
    role_arn        = aws_iam_role.ebs_csi.arn
    service_account = "ebs-csi-controller-sa"
  }

  depends_on = [aws_eks_addon.pod_identity, aws_iam_role_policy_attachment.ebs_csi]
}

# Needed by kubectl top and by the HPA. AKS had this built in too.
resource "aws_eks_addon" "metrics_server" {
  cluster_name = aws_eks_cluster.this.name
  addon_name   = "metrics-server"
  depends_on   = [aws_eks_node_group.this]
}
```

`terraform-aws/environments/eks-learning/alb-controller.tf`, the role for the load balancer controller in B.5:

```hcl
resource "aws_iam_policy" "alb_controller" {
  name   = "eks-learning-alb-controller"
  policy = file("${path.module}/alb-controller-policy.json")
}

resource "aws_iam_role" "alb_controller" {
  name               = "eks-learning-alb-controller"
  assume_role_policy = data.aws_iam_policy_document.pod_trust.json
}

resource "aws_iam_role_policy_attachment" "alb_controller" {
  role       = aws_iam_role.alb_controller.name
  policy_arn = aws_iam_policy.alb_controller.arn
}

resource "aws_eks_pod_identity_association" "alb_controller" {
  cluster_name    = aws_eks_cluster.this.name
  namespace       = "kube-system"
  service_account = "aws-load-balancer-controller"
  role_arn        = aws_iam_role.alb_controller.arn
}
```

```powershell
cd terraform-aws\environments\eks-learning
curl.exe -o alb-controller-policy.json https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v3.6.3/docs/install/iam_policy.json
$env:AWS_PROFILE = 'learn'
terraform init
terraform plan         # expect: 24 to add
terraform apply        # slow, like AKS. The clock is running from here
```

### B.2 Connect

```powershell
aws eks update-kubeconfig --name eks-ecommerce-learning --alias eks-learning --profile learn
kubectl config current-context        # must be eks-learning, not another cluster
kubectl get nodes                     # 1 node, Ready
kubectl top nodes                     # works because of the metrics-server add-on
```

### B.3 Deploy the stack

`k8s/overlays/eks/storageclass.yaml`:

```yaml
# AKS had a default StorageClass. EKS needs you to create one.
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: gp3
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: ebs.csi.aws.com
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Delete
parameters:
  type: gp3
```

`k8s/overlays/eks/kustomization.yaml`:

```yaml
# Same idea as overlays/aks: reuse base, change only what this cluster needs.
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - ../../base
  - storageclass.yaml

namespace: ecommerce-eks

# ACCOUNT_ID is replaced by the apply command, so your account number stays out of git.
images:
  - name: ecommerce-api
    newName: ACCOUNT_ID.dkr.ecr.ap-south-1.amazonaws.com/ecommerceapp-api
    newTag: "1"
  - name: ecommerce-web
    newName: ACCOUNT_ID.dkr.ecr.ap-south-1.amazonaws.com/ecommerceapp-web
    newTag: "1"

# base says "nginx". On EKS the AWS Load Balancer Controller turns the Ingress into a real ALB.
patches:
  - target:
      kind: Ingress
      name: ecommerce-ingress
    patch: |-
      - op: replace
        path: /spec/ingressClassName
        value: alb
      - op: add
        path: /metadata/annotations
        value:
          alb.ingress.kubernetes.io/scheme: internet-facing
          alb.ingress.kubernetes.io/target-type: ip
          alb.ingress.kubernetes.io/healthcheck-path: /health
```

```powershell
cd ..\..\..                                    # repo root
$acct = aws sts get-caller-identity --query Account --output text
(kubectl kustomize k8s/overlays/eks | Out-String) -replace 'ACCOUNT_ID', $acct | kubectl apply -f -
kubectl get pods -n ecommerce-eks -w           # postgres, redis, api, web become Running
```

If the API started before Postgres was ready, its migration failed and it does not try again. Restart it once:

```powershell
kubectl rollout restart deploy/ecommerce-api -n ecommerce-eks
```

`Pending` on Postgres means that the disk was not created. Check `kubectl describe pvc postgres-data -n ecommerce-eks`,
then the StorageClass and the EBS CSI add-on.

### B.4 Prove the same things you proved on AKS

- **Reachability without a load balancer:** `kubectl port-forward -n ecommerce-eks svc/ecommerce-api 8081:8080`,
  then `curl.exe http://localhost:8081/api/product/get-product-list` in a second window.
- **Persistence (K2):** `kubectl delete pod -l app=postgres -n ecommerce-eks`. A new pod starts and the data is
  still there. The disk is a real EBS volume: `kubectl get pv`.
- **Probes (K3):** `kubectl describe pod -l app=ecommerce-api -n ecommerce-eks`.
- **HPA (K6):** in a second window run
  `kubectl exec -it -n ecommerce-eks deploy/ecommerce-api -- sh -c "while :; do :; done"`, and watch
  `kubectl get hpa -n ecommerce-eks -w`. Press `Ctrl+C` in the second window to stop the load. Without `-it`, the load
  keeps running after `Ctrl+C`. If that happens: `kubectl rollout restart deploy/ecommerce-api -n ecommerce-eks`.

### B.5 Optional: a real public address

**AKS:** you skipped this to save money. **EKS:** the controller reads your K4 Ingress and creates a real AWS load
balancer. This is the best part of the phase if you have time.

```powershell
$vpc = terraform "-chdir=terraform-aws/environments/eks-learning" output -raw vpc_id
helm repo add eks https://aws.github.io/eks-charts
helm repo update eks
helm install aws-load-balancer-controller eks/aws-load-balancer-controller -n kube-system --version 3.6.3 `
  --set clusterName=eks-ecommerce-learning --set region=ap-south-1 --set vpcId=$vpc `
  --set serviceAccount.name=aws-load-balancer-controller --set replicaCount=1
kubectl rollout status deploy/aws-load-balancer-controller -n kube-system
kubectl get ingress -n ecommerce-eks -w        # an address appears. Open it with http://
```

### B.6 Write down what happened, then destroy

**The order matters.** Kubernetes created the load balancer and the disk, so Terraform does not know about them.
If you skip the first three lines, both stay behind and keep using your credits.

```powershell
kubectl delete ingress --all -n ecommerce-eks       # removes the load balancer
kubectl delete deploy postgres -n ecommerce-eks
kubectl delete pvc --all -n ecommerce-eks           # removes the disk
kubectl get pv                                      # wait until this is empty

cd terraform-aws\environments\eks-learning
terraform destroy
aws eks list-clusters                               # must be empty
kubectl config delete-context eks-learning
```

Then run the full check in [05-teardown.md](05-teardown.md).

## Done when

Part A (optional): you brought the stack up locally without the doc.
Part B: the persistence and HPA checks passed, and `aws eks list-clusters` is empty.

Next: [05-teardown.md](05-teardown.md).

## My notes

- 2026-12-31: **phase 4 done.** The cluster, the app and the tests in B.4 worked, so EKS runs on the Free plan. The cluster was
  destroyed the same day.
- 2026-12-31: the phase 4 commit was also pushed to `aws-deploy`, so the pipeline started to create dev. Push to `aws-deploy`
  only when you want to deploy.

<!-- Errors and fixes, in your own words. -->
