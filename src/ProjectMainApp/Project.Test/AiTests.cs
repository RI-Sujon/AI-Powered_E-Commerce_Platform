using System.Runtime.CompilerServices;
using Microsoft.Extensions.AI;
using Microsoft.Extensions.Configuration;
using Project.Application.Ai;

namespace Project.Test
{
    public class AiTests
    {
        // ── Thinking filter (Amazon Nova) ────────────────────────────────────

        [Theory]
        [InlineData("Hello", "Hello")]
        [InlineData("<thinking>I need a tool</thinking>\n\nHere are 2 jackets", "Here are 2 jackets")]
        [InlineData("Hi <thinking>x</thinking>there", "Hi there")]
        [InlineData("a < b and <think", "a < b and <think")]
        [InlineData("Hi <thinking>never closed", "Hi ")]
        public void ThinkingFilter_HidesThinking_HoweverTheTextIsSplit(string text, string expected)
        {
            for (var size = 1; size <= text.Length; size++)
            {
                var filter = new ThinkingFilter();
                var result = string.Concat(text.Chunk(size).Select(c => filter.Push(new string(c)))) + filter.Flush();
                Assert.Equal(expected, result);
            }
        }

        [Fact]
        public async Task ThinkingFilterChatClient_KeepsTheEndOfTheText()
        {
            var client = new ThinkingFilterChatClient(new FakeChat("<thin", "king>x</thinking> A", " B", " <"));

            var streamed = "";
            await foreach (var update in client.GetStreamingResponseAsync("hi")) streamed += update.Text;

            Assert.Equal("A B <", streamed);
            Assert.Equal("A B <", (await client.GetResponseAsync("hi")).Text);
        }

        // ── Embedding size ───────────────────────────────────────────────────

        [Fact]
        public void Pad_FillsTheColumn_AndKeepsTheCosineDistance()
        {
            var random = new Random(1);
            float[] a = Enumerable.Range(0, 1024).Select(_ => random.NextSingle() - 0.5f).ToArray();
            float[] b = Enumerable.Range(0, 1024).Select(_ => random.NextSingle() - 0.5f).ToArray();

            var paddedA = PaddedEmbeddingGenerator.Pad(a).ToArray();
            var paddedB = PaddedEmbeddingGenerator.Pad(b).ToArray();

            Assert.Equal(1536, paddedA.Length);
            Assert.Equal(Cosine(a, b), Cosine(paddedA, paddedB), 6);
        }

        [Fact]
        public void Pad_RefusesAVectorThatDoesNotFit() =>
            Assert.Throws<InvalidOperationException>(() => PaddedEmbeddingGenerator.Pad(new float[3072]));

        // ── Provider choice ──────────────────────────────────────────────────

        [Fact]
        public void Settings_AzureIsStillTheDefault()
        {
            var config = Config(("AzureOpenAI:EmbeddingDeployment", "embeddings"));

            Assert.False(AiSettings.UseBedrock(config));
            Assert.Equal("embeddings", AiSettings.EmbeddingModel(config));
        }

        [Fact]
        public void Settings_BedrockUsesItsOwnModels()
        {
            var config = Config(("Ai:Provider", "Bedrock"), ("Bedrock:ChatModel", ""), ("Bedrock:EmbeddingModel", "other"));

            Assert.True(AiSettings.UseBedrock(config));
            Assert.Equal(AiSettings.DefaultChatModel, AiSettings.ChatModel(config));
            Assert.Equal("other", AiSettings.EmbeddingModel(config));
        }

        private static double Cosine(float[] a, float[] b)
        {
            double dot = 0, lengthA = 0, lengthB = 0;
            for (var i = 0; i < a.Length; i++)
            {
                dot += (double)a[i] * b[i];
                lengthA += (double)a[i] * a[i];
                lengthB += (double)b[i] * b[i];
            }
            return dot / Math.Sqrt(lengthA * lengthB);
        }

        private static IConfiguration Config(params (string Key, string Value)[] values) =>
            new ConfigurationBuilder()
                .AddInMemoryCollection(values.ToDictionary(v => v.Key, v => (string?)v.Value))
                .Build();

        private sealed class FakeChat(params string[] pieces) : IChatClient
        {
            public Task<ChatResponse> GetResponseAsync(IEnumerable<ChatMessage> messages, ChatOptions? options = null,
                CancellationToken cancellationToken = default) =>
                Task.FromResult(new ChatResponse(new ChatMessage(ChatRole.Assistant,
                    pieces.Select(p => (AIContent)new TextContent(p)).ToList())));

            public async IAsyncEnumerable<ChatResponseUpdate> GetStreamingResponseAsync(IEnumerable<ChatMessage> messages,
                ChatOptions? options = null, [EnumeratorCancellation] CancellationToken cancellationToken = default)
            {
                await Task.Yield();
                foreach (var piece in pieces) yield return new ChatResponseUpdate(ChatRole.Assistant, piece);
            }

            public object? GetService(Type serviceType, object? serviceKey = null) => null;
            public void Dispose() { }
        }
    }
}
