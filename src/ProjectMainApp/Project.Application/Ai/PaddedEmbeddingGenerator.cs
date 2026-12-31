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
