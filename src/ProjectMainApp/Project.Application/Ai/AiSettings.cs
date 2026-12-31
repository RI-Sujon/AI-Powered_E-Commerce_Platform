using Microsoft.Extensions.Configuration;

namespace Project.Application.Ai;

/// <summary>
/// Which cloud answers the AI calls. <c>Ai:Provider</c> is <c>Bedrock</c> on AWS. Anything else, or
/// nothing at all, means Azure OpenAI, so the Azure environments keep working without a change.
/// </summary>
public static class AiSettings
{
    public const string DefaultChatModel = "apac.amazon.nova-lite-v1:0";
    public const string DefaultEmbeddingModel = "amazon.titan-embed-text-v2:0";

    public static bool UseBedrock(IConfiguration config) =>
        string.Equals(config["Ai:Provider"], "Bedrock", StringComparison.OrdinalIgnoreCase);

    public static string ChatModel(IConfiguration config) => UseBedrock(config)
        ? ValueOr(config["Bedrock:ChatModel"], DefaultChatModel)
        : config["AzureOpenAI:ChatDeployment"] ?? "chat";

    public static string EmbeddingModel(IConfiguration config) => UseBedrock(config)
        ? ValueOr(config["Bedrock:EmbeddingModel"], DefaultEmbeddingModel)
        : config["AzureOpenAI:EmbeddingDeployment"] ?? "embeddings";

    private static string ValueOr(string? value, string fallback) =>
        string.IsNullOrWhiteSpace(value) ? fallback : value;
}
