using System.Runtime.CompilerServices;
using System.Text;
using Microsoft.Extensions.AI;

namespace Project.Application.Ai;

/// <summary>
/// Amazon Nova writes its reasoning as <c>&lt;thinking&gt;...&lt;/thinking&gt;</c> in the normal text when it
/// uses a tool. AWS recommends dropping that part, so shoppers never see it.
/// </summary>
public sealed class ThinkingFilterChatClient(IChatClient inner) : DelegatingChatClient(inner)
{
    public override async Task<ChatResponse> GetResponseAsync(
        IEnumerable<ChatMessage> messages,
        ChatOptions? options = null,
        CancellationToken cancellationToken = default)
    {
        var response = await base.GetResponseAsync(messages, options, cancellationToken);
        foreach (var message in response.Messages)
        {
            var filter = new ThinkingFilter();
            var texts = message.Contents.OfType<TextContent>().ToList();
            foreach (var text in texts)
                text.Text = filter.Push(text.Text);
            if (texts.Count > 0)
                texts[^1].Text += filter.Flush();
        }
        return response;
    }

    public override async IAsyncEnumerable<ChatResponseUpdate> GetStreamingResponseAsync(
        IEnumerable<ChatMessage> messages,
        ChatOptions? options = null,
        [EnumeratorCancellation] CancellationToken cancellationToken = default)
    {
        var filter = new ThinkingFilter();
        await foreach (var update in base.GetStreamingResponseAsync(messages, options, cancellationToken))
        {
            foreach (var text in update.Contents.OfType<TextContent>())
                text.Text = filter.Push(text.Text);
            yield return update;
        }

        var rest = filter.Flush();
        if (rest.Length > 0)
            yield return new ChatResponseUpdate(ChatRole.Assistant, rest);
    }
}

/// <summary>Removes the thinking part from text that arrives in pieces. A tag can be split over two pieces.</summary>
public sealed class ThinkingFilter
{
    private const string Open = "<thinking>";
    private const string Close = "</thinking>";

    private string _held = "";
    private bool _thinking;
    private bool _trimNext;

    public string Push(string? piece)
    {
        _held += piece;
        var output = new StringBuilder();

        while (true)
        {
            var tag = _thinking ? Close : Open;
            var at = _held.IndexOf(tag, StringComparison.Ordinal);
            if (at >= 0)
            {
                if (!_thinking) Write(output, _held[..at]);
                _held = _held[(at + tag.Length)..];
                _trimNext = _thinking; // no empty line where the thinking part was
                _thinking = !_thinking;
                continue;
            }

            // Keep back only what could be the start of a tag.
            var keep = LengthOfPossibleTag(_held, tag);
            if (!_thinking) Write(output, _held[..^keep]);
            _held = _held[^keep..];
            return output.ToString();
        }
    }

    public string Flush()
    {
        var rest = _thinking ? "" : _held;
        _held = "";
        return rest;
    }

    private void Write(StringBuilder output, string text)
    {
        if (_trimNext) text = text.TrimStart();
        if (text.Length == 0) return;
        _trimNext = false;
        output.Append(text);
    }

    private static int LengthOfPossibleTag(string text, string tag)
    {
        for (var length = Math.Min(text.Length, tag.Length - 1); length > 0; length--)
            if (text.EndsWith(tag[..length], StringComparison.Ordinal))
                return length;
        return 0;
    }
}
