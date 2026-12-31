# 6 — Self-test (answer WITHOUT looking; then check)

> Azure version: [06-self-test.md](../rebuild-from-scratch/06-self-test.md)

Do a section some time after you study it, not at once. Say the **Azure** answer first, then the **AWS** one.

## A. Concepts

1. Why is the state bucket created outside Terraform? Was the reason the same on Azure?
2. On Azure you had four state storage accounts. How does one bucket keep the environments apart?
3. What did a resource group give you that AWS does not? What do you do instead?
4. What is the difference between a trust policy and a permission policy?
5. Execution role or task role: which one pulls the image? Which one calls Bedrock?
6. Which AWS role is most like the managed identity of your Container App?
7. What makes a subnet "public"?
8. The API task has a public IP address. Why can a stranger still not reach it on port 8080?
9. Which parts of a Container App became the task definition, the service, the target group and the listener rule?
10. Where do secrets live (a) on your PC, (b) in GitHub, (c) while the container runs?
11. Why does changing only a secret value not restart the app? How do you force it?
12. How can GitHub Actions deploy to AWS with no stored key? What was the Azure version?
13. Why does the pipeline deploy only from the `aws-deploy` branch?
14. Name three things AKS gave you that you had to install on EKS.
15. A PVC stays `Pending` on EKS. Name two likely causes.
16. Why must the Ingress and the PVC be deleted before `terraform destroy`?
17. Which costs more while idle: EKS with no pods, or AKS with no pods? Why?
18. Name four things in this project that cost money while idle.
19. What replaced the Azure OpenAI account, the two deployments and the role assignment?
20. Why must you not cancel a pipeline run while it deploys? What do you do instead?

## B. "Type it blind" drills

1. Sign in, choose the profile, and prove which account you are using.
2. Create a versioned state bucket.
3. Write a `backend "s3"` block with locking.
4. Sign Podman in to ECR, then build, tag and push the API image.
5. Write a security group rule that lets only the load balancer reach the app.
6. Set the two secrets, run init, plan and apply in `dev`, and open the site.
7. Show the last 10 minutes of API logs.
8. Connect `kubectl` to EKS and prove that you are on the right cluster.
9. Destroy `dev` and prove that nothing is left.

## C. Break-it exercises

Predict what will happen, do it, then fix it:

- Set `image_tag` to a tag that does not exist and apply. Where do you see the error?
- Remove the `db_from_app` rule and apply. What does `/health` do, and what does the load balancer do then?
- Remove `read_secrets` and force a new deployment. Which role is failing?
- Change a tag on the load balancer in the console, then run `terraform plan`. What is this called?
- On EKS, delete the default StorageClass annotation and create a new PVC.

## D. Score yourself

| Section | Azure, from memory | AWS, first try | AWS, after a week | Weak spots |
|---|---|---|---|---|
| A concepts | | | | |
| B drills | | | | |
| C break-it | | | | |

If you can do section B without the docs, and give both answers in section A, you know the project on two clouds.
