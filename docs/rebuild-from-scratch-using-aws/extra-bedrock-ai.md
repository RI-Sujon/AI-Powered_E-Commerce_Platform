# Extra — AI on Amazon Bedrock

> Azure version: [ai-integration](../ai-integration/README.md). Do this after phase 4.

**Azure:** you made an Azure OpenAI account with two model deployments, and the app called them with a managed identity.
**AWS:** Bedrock is a ready service with many models. You create **no account and no deployment**. You only give the app's
IAM role permission to call two models.

## E.0 Azure OpenAI and Bedrock side by side

| | Azure OpenAI | Amazon Bedrock |
|---|---|---|
| Before the first call | Create an account and two deployments | Nothing |
| Chat model | `gpt-4.1-mini` | Amazon Nova Lite, `apac.amazon.nova-lite-v1:0` |
| Embedding model | `text-embedding-3-small`, 1536 numbers | Titan Text Embeddings V2, 1024 numbers |
| Name that the app uses | Your deployment name: `chat`, `embeddings` | The model ID |
| Permission | Role `Cognitive Services OpenAI User` | `bedrock:InvokeModel` in an IAM policy |
| Sign-in, in the cloud | Managed identity | ECS task role |
| Sign-in, on your PC | `az login` | `aws login` |
| API key | None | None |
| .NET code | `IChatClient`, `IEmbeddingGenerator` | The same two interfaces |

An **embedding** is a list of numbers that describes the meaning of a text. Similar texts get similar numbers. That is how
AI Search finds a "rain jacket" when you type "something for wet weather".

*Can the Free plan use it?* AWS lists Bedrock among the
[services for our kind of account](https://docs.aws.amazon.com/accounts/latest/reference/supported-services-sign-up-new.html),
and even [gives $20 in credits](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans-activities.html)
for trying it. But some new accounts report a limit of zero, so **E.1 comes first**.

*Why these two models:* our kind of account
[cannot use AWS Marketplace](https://docs.aws.amazon.com/accounts/latest/reference/sign-up-for-aws.html). Models from some
companies, for example Anthropic and Cohere, are sold through it. Amazon's own models are
[not](https://docs.aws.amazon.com/bedrock/latest/userguide/model-access.html), and they need no form.

*What `apac.` means:* Nova Lite is not hosted for direct use in Mumbai. With this prefix you call Mumbai, and AWS runs the
request in one of its Asia Pacific regions. Titan runs in Mumbai itself. This is like `GlobalStandard` and `Standard` on
Azure.

## E.1 First check: can you call the models? (less than one cent)

```powershell
$env:AWS_PROFILE = 'learn'          # if it says the session has expired: aws login --profile learn

# 1. Chat model
aws bedrock-runtime converse --region ap-south-1 --model-id apac.amazon.nova-lite-v1:0 `
  --messages "role=user,content=[{text=Say hello}]" --query "output.message.content[0].text"

# 2. Embedding model
cd $env:TEMP
'{"inputText":"rain jacket"}' | Set-Content -Encoding ascii bedrock-in.json
aws bedrock-runtime invoke-model --region ap-south-1 --model-id amazon.titan-embed-text-v2:0 `
  --cli-binary-format raw-in-base64-out --body file://bedrock-in.json bedrock-out.json
(Get-Content bedrock-out.json | ConvertFrom-Json).embedding.Count
```

**Good result:** the first prints a greeting, and the last line prints `1024`. Go to E.2.

| Error | Meaning | What to do |
|---|---|---|
| `ThrottlingException: Too many tokens per day` on the first call | Your limit may be zero | Look at the limits below. AWS Support can raise them |
| `AccessDeniedException` or `Operation not allowed` for Nova only | The `apac.` route may be closed for your account | Try a model that runs in Mumbai itself: `qwen.qwen3-next-80b-a3b`. If it works, use it as the chat model in E.3 and E.4 |
| The same error for both models | Bedrock is not open for your account yet | Stop here. Do not upgrade the plan |
| `ExpiredToken`, `Unable to locate credentials` | You are not signed in | `aws login --profile learn` |

```powershell
aws service-quotas list-service-quotas --region ap-south-1 --service-code bedrock --output table `
  --query "Quotas[?contains(QuotaName,'Nova Lite') || contains(QuotaName,'Titan Text Embeddings V2')].[QuotaName,Value]"
```

**Optional, for $20 in credits:** in the console open **Bedrock → Playground**, choose Nova Lite, and send one message. On
the console home page, the **Explore AWS** box shows which activities still give credits.

## E.2 The code

The features (product text, AI Search, assistant) do not change. They use `IChatClient` and `IEmbeddingGenerator`, and only
the place that creates these two is different. The setting `Ai:Provider` chooses: `Bedrock` means AWS, and empty means Azure,
as before.

Packages, in `Project.Application.csproj`:

```xml
    <PackageReference Include="AWSSDK.BedrockRuntime" Version="4.0.101.18" />
    <PackageReference Include="AWSSDK.Extensions.Bedrock.MEAI" Version="4.0.101.8" />
    <PackageReference Include="AWSSDK.Signin" Version="4.0.103.1" />
```

`Signin` lets the app use your `aws login` on your PC. If that fails, E.3 has a fix.

In `Extensions/AiDependencyGroup.cs`, `AddAiDependencyGroup` first asks `AiSettings.UseBedrock(config)`. If it is true, it
runs this instead of the Azure part:

```csharp
    // No key here. The SDK finds credentials by itself, like DefaultAzureCredential does.
    var bedrock = new AmazonBedrockRuntimeClient(RegionEndpoint.GetBySystemName(region));

    services.AddChatClient(new ThinkingFilterChatClient(bedrock.AsIChatClient(chatModel)))
            .UseFunctionInvocation()
            .UseLogging();

    services.AddEmbeddingGenerator(
        new PaddedEmbeddingGenerator(bedrock.AsIEmbeddingGenerator(embeddingModel)));
```

Three differences between the models needed new code, in `src/ProjectMainApp/Project.Application/Ai/`:

**1. The vector size.** The database column is `vector(1536)`, and Titan returns 1024 numbers. `PaddedEmbeddingGenerator` adds
zeros at the end. The search uses the cosine distance, and extra zeros do not change it. So the database needs no migration,
and Azure still works.

```csharp
using Microsoft.Extensions.AI;

namespace Project.Application.Ai;

/// <summary>
/// Makes every vector 1536 numbers long, because the database column is <c>vector(1536)</c>, the size
/// of the Azure model. Titan on Bedrock returns 1024 numbers, so zeros are added at the end.
/// Search uses the cosine distance, and extra zeros do not change it.
/// </summary>
public sealed class PaddedEmbeddingGenerator(IEmbeddingGenerator<string, Embedding<float>> inner)
    : DelegatingEmbeddingGenerator<string, Embedding<float>>(inner)
{
    public const int ColumnSize = 1536;

    public override async Task<GeneratedEmbeddings<Embedding<float>>> GenerateAsync(
        IEnumerable<string> values,
        EmbeddingGenerationOptions? options = null,
        CancellationToken cancellationToken = default)
    {
        var result = await base.GenerateAsync(values, options, cancellationToken);
        foreach (var embedding in result)
            embedding.Vector = Pad(embedding.Vector);
        return result;
    }

    public static ReadOnlyMemory<float> Pad(ReadOnlyMemory<float> vector)
    {
        if (vector.Length == ColumnSize) return vector;
        if (vector.Length > ColumnSize)
            throw new InvalidOperationException(
                $"The embedding model returned {vector.Length} numbers, but the database column holds {ColumnSize}.");

        var padded = new float[ColumnSize];
        vector.CopyTo(padded);
        return padded;
    }
}
```

**2. The model's thinking.** When Nova uses a tool, it writes its reasoning into the answer as `<thinking>...</thinking>`. AWS
[recommends dropping it](https://docs.aws.amazon.com/nova/latest/userguide/tools-troubleshooting.html).
`ThinkingFilterChatClient` does that, also when a tag arrives in two pieces.

**3. Old vectors.** Vectors from two different models cannot be compared. `ProductEmbeddingService` now also checks the model
name, so the backfill makes new vectors after you change the model.

`Project.Test/AiTests.cs` tests all three.

## E.3 Try the whole app on your PC (less than one cent)

Only the AI calls go to AWS. The database runs in Podman, so no paid server is needed.

**Window 1: database and API**

```powershell
podman machine start                 # if it is not running
podman run -d --name bedrock-db -p 5433:5432 -e POSTGRES_PASSWORD=local-only docker.io/pgvector/pgvector:pg16

$env:AWS_PROFILE = 'learn'
$env:Ai__Provider = 'Bedrock'
$env:ASPNETCORE_ENVIRONMENT = 'Development'
$env:Jwt__Key = 'only-for-my-pc-0123456789-0123456789'
$env:ConnectionStrings__DefaultConnection = 'Host=localhost;Port=5433;Database=shop;Username=postgres;Password=local-only'
cd E:\Doom\ECommerceProject\src\ProjectMainApp\Project.Endpoint
dotnet run --no-launch-profile
```

It should print `AI: Amazon Bedrock wired - ap-south-1`. For another chat model, first set
`$env:Bedrock__ChatModel = 'qwen.qwen3-next-80b-a3b'`.

**Window 2: check, then the website**

```powershell
curl.exe http://localhost:8080/ai/selftest       # "ok":true and "embeddingDimensions":1536

$env:ASPNETCORE_ENVIRONMENT = 'Development'
$env:WEB_PORT = '5000'
$env:ApiBaseUrl = 'http://localhost:8080'
cd E:\Doom\ECommerceProject\src\ProjectMainApp\Project.Web
dotnet run --no-launch-profile
```

**If the self-test fails and the error in window 1 shows `LoginTokenManager` or `CreateOAuth2Token`:** the app could not refresh
your `aws login`, so the question never reached Bedrock. This happened on the first try here. These steps solved it, but we did
not find the exact cause. They let the AWS command line do the refreshing for the app.

Press `Ctrl+C` in window 1. Then, in the same window:

```powershell
aws login --profile learn
aws configure set region ap-south-1 --profile learn-app
aws configure set credential_process "aws configure export-credentials --profile learn --format process" --profile learn-app
aws sts get-caller-identity --profile learn-app      # should show your account number

$env:AWS_PROFILE = 'learn-app'
dotnet run --no-launch-profile
```

The profile `learn-app` holds no password or key. It only asks the AWS command line for your current sign-in, like
`DefaultAzureCredential` asks `az` on Azure. You make it once on each PC. In a new window, set `AWS_PROFILE` to `learn-app` for the
app, and keep `learn` for Terraform and the other commands. Then run the self-test in window 2 again.

If it still fails, press `Ctrl+C` in window 1 and save the log. Run the self-test once more, press `Ctrl+C`, and show only the
error lines:

```powershell
dotnet run --no-launch-profile 2>&1 | Tee-Object $env:TEMP\api-log.txt
Select-String -Path $env:TEMP\api-log.txt -Pattern 'Exception' | Select-Object -First 8
```

**Window 3: make yourself admin.** Register at `http://localhost:5000` first, then:

```powershell
'UPDATE "Users" SET "Role" = ''Admin'';' | podman exec -i bedrock-db psql -U postgres -d shop     # this local database only
```

Log out and in again. Then test the same three features as on Azure:

1. **Product text:** add 4 or 5 different products. Edit one, and click the AI button next to the description.
2. **AI Search:** on the product page, switch on the magic wand, and search by meaning, for example `something for wet
   weather`.
3. **Assistant:** open the chat bubble and ask for a gift idea. It must only recommend products that exist in your shop.

When you are finished, press `Ctrl+C` in windows 1 and 2, then `podman rm -f bedrock-db`.

## E.4 Run it on AWS

**Azure:** the module `openai`, a role assignment, and the `AzureOpenAI__...` settings.
**AWS:** one small module with the permission and the settings. `terraform-aws/modules/bedrock/main.tf`:

```hcl
variable "region" { type = string }

variable "task_role_id" {
  type        = string
  description = "Role of the API container. It gets permission to call the two models, and nothing else"
}

# "apac." is an inference profile: you call it in Mumbai, and AWS runs it in one of its Asia Pacific regions.
variable "chat_model" {
  type    = string
  default = "apac.amazon.nova-lite-v1:0"
}

variable "embedding_model" {
  type    = string
  default = "amazon.titan-embed-text-v2:0"
}

data "aws_caller_identity" "current" {}

# On Azure this was the role "Cognitive Services OpenAI User" on the OpenAI account.
data "aws_iam_policy_document" "invoke" {
  statement {
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]

    resources = [
      "arn:aws:bedrock:${var.region}:${data.aws_caller_identity.current.account_id}:inference-profile/${var.chat_model}",
      "arn:aws:bedrock:*::foundation-model/${trimprefix(var.chat_model, "apac.")}", # * = the regions behind the profile
      "arn:aws:bedrock:${var.region}::foundation-model/${var.embedding_model}",
    ]
  }
}

resource "aws_iam_role_policy" "invoke" {
  name   = "invoke-bedrock"
  role   = var.task_role_id
  policy = data.aws_iam_policy_document.invoke.json
}

# Settings for the API container. There is no key, because the role is enough.
output "env_vars" {
  value = {
    Ai__Provider            = "Bedrock"
    Bedrock__Region         = var.region
    Bedrock__ChatModel      = var.chat_model
    Bedrock__EmbeddingModel = var.embedding_model
  }
}
```

In `app.tf` of `dev`, `staging` and `prod`, add this above `module "api"`:

```hcl
# AI: lets the API call Amazon Bedrock, and tells it which models to use.
module "bedrock" {
  source       = "../../modules/bedrock"
  region       = data.aws_region.current.region
  task_role_id = aws_iam_role.api_task.id
}
```

and give its settings to the API, by changing `env_vars = { ... }` in `module "api"` to:

```hcl
  env_vars = merge(module.bedrock.env_vars, {
    # ...the same lines as before...
  })
```

To use another chat model, add `chat_model = "..."` to `module "bedrock"`.

*Why the task role and not the execution role:* your code calls Bedrock while it runs. The execution role is only for ECS
itself, to pull the image and read the secrets.

**Commit first.** This is free, because `aws-applied` only validates:

```powershell
cd E:\Doom\ECommerceProject
git switch aws-applied
git add src docs terraform-aws
git status                                      # no tfstate or tfplan files
git commit -m "Extra: AI on Amazon Bedrock"
git push github aws-applied
```

Then choose one way to deploy:

| | Quick way | Full way |
|---|---|---|
| What runs | Only dev, by hand | The pipeline: dev and staging |
| It proves | The app's role can call Bedrock | The same, and that the pipeline works with it |
| Cost | About $0.13 an hour | About $0.22 an hour |

### Quick way: only dev, by hand

Use one new PowerShell window for everything, and keep it open until dev is destroyed.

**1. Build and push new images.** The images from before this phase do not have the Bedrock code:

```powershell
$env:AWS_PROFILE = 'learn'
podman machine start                 # if it is not running
cd E:\Doom\ECommerceProject\src\ProjectMainApp
$acct = aws sts get-caller-identity --query Account --output text
$reg = "$acct.dkr.ecr.ap-south-1.amazonaws.com"
$pw = aws ecr get-login-password
podman login --username AWS --password $pw $reg
Remove-Variable pw
podman build --format docker -f Project.Endpoint/Dockerfile -t "$reg/ecommerceapp-api:bedrock" .
podman build --format docker -f Project.Web/Dockerfile      -t "$reg/ecommerceapp-web:bedrock" .
podman push "$reg/ecommerceapp-api:bedrock"
podman push "$reg/ecommerceapp-web:bedrock"
```

Continue only if both pushes finished without an error.

**2. Create dev. Costs start here.** The two long lines make random passwords, for this test only:

```powershell
$env:TF_VAR_image_tag = 'bedrock'
$env:TF_VAR_postgres_admin_password = -join ((48..57)+(97..122) | Get-Random -Count 24 | ForEach-Object {[char]$_})
$env:TF_VAR_jwt_key = -join ((48..57)+(97..122) | Get-Random -Count 36 | ForEach-Object {[char]$_})
cd E:\Doom\ECommerceProject\terraform-aws\environments\dev
terraform init
terraform apply                      # type yes only if it says 39 to add
```

Do not press `Ctrl+C` or close the window while it works, or you can get the problem in
[05-teardown.md](05-teardown.md), section 5.6.

**3. Test:**

```powershell
$url = terraform output -raw web_url
curl.exe "$url/ai/selftest"          # "ok":true and "embeddingDimensions":1536
```

This one call uses both models. The app has no key and no sign-in on AWS, so a good answer means that its **task role** gives
it access. On Azure, that was the managed identity.

**4. Destroy dev in the same window:**

```powershell
terraform destroy
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"             # []
aws elbv2 describe-load-balancers --query "LoadBalancers[].LoadBalancerName"           # []
```

### Full way: the pipeline

```powershell
git push github aws-applied:aws-deploy          # PAID: builds the image, then creates dev and staging
```

Expect 39 resources for dev and 29 for staging, one more each than in phase 3. Then:

1. Open `<dev address>/ai/selftest`. `"ok":true` means that the task role works.
2. Register, make yourself admin ([phase 2, section 2.5](02-terraform.md)), and add some products.
3. Test the three features from E.3.
4. At `approve_prod`, click **Reject**. Prod would show nothing new. Do not cancel the run before that
   ([phase 3, section 3.7](03-github-actions-pipeline.md)).
5. **Destroy staging, then dev** ([05-teardown.md](05-teardown.md), section 5.1).

| Symptom | Cause |
|---|---|
| `/ai/selftest` says `No AI provider configured` | The setting `Ai__Provider` is missing, or the old image is still running |
| `/ai/selftest` says `An unexpected error occurred` | Read the API log: `aws logs tail /ecs/ecommerce-api-dev --since 10m` |
| `AccessDeniedException ... bedrock:InvokeModel` in the log | The task role does not allow this model. Check `chat_model` in `modules/bedrock` |
| AI Search finds nothing | The products have no vectors yet. Save a product again, or call the backfill endpoint as on Azure |

`/ai/selftest` is open to everyone, and each call costs a little. That is fine for a few hours of learning, but close it in
a real project. The Azure doc says the same.

## E.5 Cost

| What | Price |
|---|---|
| Nova Lite | About $0.06 for 1 million tokens in, and $0.24 for 1 million out |
| Titan Text Embeddings V2 | About $0.02 for 1 million tokens |
| One assistant answer | About $0.0002 |
| E.1 and E.3 together | Less than $0.01 |
| E.4 quick way, dev for 1 hour | About $0.13, almost all for the servers |
| E.4 full way, dev and staging for 2 hours | About $0.45, almost all for the servers |

A **token** is a piece of a word. The model prices are US prices from [this overview](https://cloudburn.io/blog/amazon-bedrock-pricing),
so Mumbai can be a little different. The official list is [Bedrock pricing](https://aws.amazon.com/bedrock/pricing/). There is
nothing to destroy in Bedrock itself: with no calls, it costs nothing.

## Done when

- The two calls in E.1 worked.
- All three AI features worked on your PC with Bedrock.
- `/ai/selftest` worked on AWS with the task role (quick or full way), and you destroyed everything you created.
- You can say what replaced the Azure OpenAI account, the deployments and the role assignment.

Next: [05-teardown.md](05-teardown.md), then [06-self-test.md](06-self-test.md).

## My notes

- 2026-12-31: E.1 worked, so Bedrock is open for our Free plan account, with both models.
- 2026-12-31: E.3 done, after the sign-in fix with the profile `learn-app`.
- 2026-12-31: E.4 tested the quick way, with only dev. Staging, prod and the pipeline have not run with Bedrock yet.
- Dev destroyed, and both lists in E.4 empty: <!-- write the date here when you have checked it -->

<!-- Errors and fixes, in your own words. -->
