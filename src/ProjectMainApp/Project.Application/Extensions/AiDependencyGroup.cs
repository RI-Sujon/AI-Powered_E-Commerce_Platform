using Amazon;
using Amazon.BedrockRuntime;
using Azure.AI.OpenAI;
using Azure.Identity;
using Microsoft.Extensions.AI;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Project.Application.Ai;

namespace Project.Application.Extensions;

/// <summary>
/// Registers the <see cref="IChatClient"/> and
/// <see cref="IEmbeddingGenerator{TInput,TEmbedding}"/> that the AI features build on
/// (Phase 4 product copy, Phase 5 semantic search, Phase 6 shopping assistant).
///
/// <para>
/// Auth is keyless. <see cref="DefaultAzureCredential"/> uses the API container app's
/// user-assigned managed identity in Azure (selected via the <c>AZURE_CLIENT_ID</c> env var that
/// Terraform sets) and transparently falls back to <c>az login</c> when running locally.
/// </para>
///
/// <para>Configuration (Terraform injects these as <c>AzureOpenAI__*</c> env vars - see
/// <c>terraform/environments/*/main.tf</c>):</para>
/// <list type="bullet">
///   <item><c>AzureOpenAI:Endpoint</c> - https://&lt;name&gt;.openai.azure.com/ (required to enable AI)</item>
///   <item><c>AzureOpenAI:ChatDeployment</c> - deployment name, default <c>chat</c></item>
///   <item><c>AzureOpenAI:EmbeddingDeployment</c> - deployment name, default <c>embeddings</c></item>
/// </list>
///
/// <para>
/// On AWS, <c>Ai:Provider</c> = <c>Bedrock</c> uses Amazon Bedrock instead (Terraform sets it as
/// <c>Ai__Provider</c>). It is keyless too: the ECS task role in AWS, <c>aws login</c> on a PC.
/// The features themselves don't know which provider answers.
/// </para>
/// </summary>
public static class AiDependencyGroup
{
    public static IServiceCollection AddAiDependencyGroup(this IServiceCollection services, IConfiguration config)
    {
        if (AiSettings.UseBedrock(config))
            return services.AddBedrock(config);

        var endpoint = config["AzureOpenAI:Endpoint"];

        if (string.IsNullOrWhiteSpace(endpoint))
        {
            // AI is optional: if the endpoint isn't configured (e.g. a bare local run) the app
            // still boots. Features that need AI report it - see GET /ai/selftest.
            Console.WriteLine("i  AzureOpenAI:Endpoint not configured - AI features disabled.");
            return services;
        }

        var chatDeployment = config["AzureOpenAI:ChatDeployment"] ?? "chat";
        var embeddingDeployment = config["AzureOpenAI:EmbeddingDeployment"] ?? "embeddings";

        // AzureOpenAIClient is thread-safe; register the derived clients as singletons.
        var azureOpenAi = new AzureOpenAIClient(new Uri(endpoint), new DefaultAzureCredential());

        // UseFunctionInvocation() lets the pipeline auto-run any tools passed in ChatOptions.Tools
        // (Phase 6 shopping assistant). It's a no-op for callers that pass no tools (Phase 4).
        services.AddChatClient(azureOpenAi.GetChatClient(chatDeployment).AsIChatClient())
                .UseFunctionInvocation()
                .UseLogging();

        services.AddEmbeddingGenerator(
            azureOpenAi.GetEmbeddingClient(embeddingDeployment).AsIEmbeddingGenerator());

        Console.WriteLine($"AI: Azure OpenAI wired - {endpoint} (chat={chatDeployment}, embeddings={embeddingDeployment})");
        return services;
    }

    private static IServiceCollection AddBedrock(this IServiceCollection services, IConfiguration config)
    {
        var region = config["Bedrock:Region"] is { Length: > 0 } value ? value : "ap-south-1";
        var chatModel = AiSettings.ChatModel(config);
        var embeddingModel = AiSettings.EmbeddingModel(config);

        // No key here. The SDK finds credentials by itself, like DefaultAzureCredential does.
        var bedrock = new AmazonBedrockRuntimeClient(RegionEndpoint.GetBySystemName(region));

        services.AddChatClient(new ThinkingFilterChatClient(bedrock.AsIChatClient(chatModel)))
                .UseFunctionInvocation()
                .UseLogging();

        services.AddEmbeddingGenerator(
            new PaddedEmbeddingGenerator(bedrock.AsIEmbeddingGenerator(embeddingModel)));

        Console.WriteLine($"AI: Amazon Bedrock wired - {region} (chat={chatModel}, embeddings={embeddingModel})");
        return services;
    }
}
