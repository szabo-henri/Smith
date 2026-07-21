import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlight/highlight.dart' show highlight;
import 'package:markdown/markdown.dart' as md;

import '../models/chat_message.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({super.key, required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == ChatRole.user;
    final colorScheme = Theme.of(context).colorScheme;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isUser ? colorScheme.primaryContainer : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // User text is shown verbatim (no Markdown rendering) — just
            // normalize line endings, since pasted text (e.g. a script
            // copied on Linux) can carry \r\n or lone \r, which otherwise
            // renders visually compressed onto a single line.
            if (isUser)
              Text(_normalizeLineBreaks(message.content))
            else
              MarkdownBody(
                data: message.content,
                selectable: true,
                styleSheet: _markdownStyleSheet(context),
                builders: {'pre': _CodeBlockBuilder()},
              ),
            if (!isUser && message.model != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  message.model!.modelLabel,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _normalizeLineBreaks(String text) => text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

MarkdownStyleSheet _markdownStyleSheet(BuildContext context) {
  final theme = Theme.of(context);
  final colorScheme = theme.colorScheme;
  return MarkdownStyleSheet.fromTheme(theme).copyWith(
    p: theme.textTheme.bodyMedium,
    h1: theme.textTheme.titleLarge?.copyWith(color: colorScheme.primary, fontWeight: FontWeight.bold),
    h2: theme.textTheme.titleMedium?.copyWith(color: colorScheme.primary, fontWeight: FontWeight.bold),
    h3: theme.textTheme.titleSmall?.copyWith(color: colorScheme.primary, fontWeight: FontWeight.bold),
    strong: const TextStyle(fontWeight: FontWeight.bold),
    em: const TextStyle(fontStyle: FontStyle.italic),
    code: TextStyle(
      fontFamily: 'monospace',
      fontSize: 13,
      backgroundColor: colorScheme.surfaceContainerHighest,
      color: colorScheme.onSurfaceVariant,
    ),
    blockquoteDecoration: BoxDecoration(
      color: colorScheme.primaryContainer.withAlpha(70),
      border: Border(left: BorderSide(color: colorScheme.primary, width: 3)),
      borderRadius: BorderRadius.circular(4),
    ),
    // Fenced/indented code blocks are rendered entirely by _CodeBlockBuilder
    // below (syntax highlighting, scroll, copy button) — strip the default
    // box so it doesn't double up with ours.
    codeblockDecoration: const BoxDecoration(),
    codeblockPadding: EdgeInsets.zero,
  );
}

/// Renders fenced/indented code blocks (the markdown `<pre><code>` pair)
/// with syntax highlighting, horizontal scroll instead of line-wrapping, and
/// a copy button — instead of flutter_markdown_plus's default plain-text box.
class _CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final codeElement = _firstChildElement(element);
    final language = _languageFromClass(codeElement?.attributes['class']);
    // Fenced code blocks always end their captured content with a trailing
    // '\n' (see markdown's FencedCodeBlockSyntax) — drop it so the block
    // doesn't render a dangling empty last line.
    var code = element.textContent;
    if (code.endsWith('\n')) {
      code = code.substring(0, code.length - 1);
    }

    return _CodeBlock(code: code, language: language);
  }

  static md.Element? _firstChildElement(md.Element element) {
    final children = element.children;
    if (children == null) return null;
    for (final child in children) {
      if (child is md.Element) return child;
    }
    return null;
  }

  static String? _languageFromClass(String? className) {
    const prefix = 'language-';
    if (className == null || !className.startsWith(prefix)) return null;
    return className.substring(prefix.length);
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.code, required this.language});

  final String code;
  final String? language;

  // A language highlight.js doesn't recognize — or code that doesn't yet
  // parse cleanly under it (e.g. a fenced block that's still mid-stream and
  // syntactically incomplete) — must never crash the bubble; fall back to
  // unhighlighted plaintext instead.
  static String _safeLanguage(String code, String? requested) {
    final lang = requested ?? 'plaintext';
    try {
      highlight.parse(code, language: lang);
      return lang;
    } catch (_) {
      return 'plaintext';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF282C34),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.primary.withAlpha(90)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 4),
                child: Text(
                  language ?? 'text',
                  style: const TextStyle(color: Colors.white54, fontSize: 11, fontFamily: 'monospace'),
                ),
              ),
              _CopyButton(code: code),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: HighlightView(
                code,
                language: _safeLanguage(code, language),
                theme: atomOneDarkTheme,
                padding: EdgeInsets.zero,
                textStyle: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.4),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyButton extends StatefulWidget {
  const _CopyButton({required this.code});

  final String code;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      iconSize: 16,
      visualDensity: VisualDensity.compact,
      tooltip: _copied ? 'Copié !' : 'Copier',
      icon: Icon(_copied ? Icons.check : Icons.copy, color: Colors.white54),
      onPressed: _copy,
    );
  }
}
