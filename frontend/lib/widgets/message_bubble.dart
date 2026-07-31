import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlight/highlight.dart' show highlight;
import 'package:markdown/markdown.dart' as md;

import '../models/chat_message.dart';
import '../theme/app_theme.dart';

/// Renders one turn as a command-line-styled block rather than a chat
/// bubble: a user message gets a `henri@nemo ~ $` prompt line and a plain
/// left-border indent (no boxed background — a real shell prompt doesn't
/// box its own input); an assistant reply gets a `nemo >` prompt line, its
/// model + generation duration, and a bordered square block one shade
/// lighter than the page behind it. Both are full-width/left-aligned (no
/// left/right bubble alternation) — this is meant to read as a linear
/// session log, the "distinct blocks" compromise chosen to keep the
/// existing Markdown/code rendering fully intact rather than a true
/// character-by-character terminal stream.
class MessageBubble extends StatefulWidget {
  const MessageBubble({super.key, required this.message});

  final ChatMessage message;

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  bool _hovering = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.message.content));
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final isUser = message.role == ChatRole.user;

    if (message.role == ChatRole.system) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            border: Border.all(color: AppTheme.alert, width: 1.2),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('⚠',
                  style: AppTheme.textTheme.bodyMedium
                      ?.copyWith(color: AppTheme.alert)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message.content,
                  style: AppTheme.textTheme.bodyMedium
                      ?.copyWith(color: AppTheme.alert),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (isUser) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'henri@nemo ~ \$',
              style: AppTheme.textTheme.labelSmall?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.only(left: 12),
              decoration: const BoxDecoration(
                border:
                    Border(left: BorderSide(color: AppTheme.border, width: 2)),
              ),
              child: Text(
                _normalizeLineBreaks(message.content),
                style: AppTheme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      );
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  'nemo >',
                  style: AppTheme.textTheme.labelSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (message.model != null) ...[
                  const SizedBox(width: 8),
                  Text(message.model!.modelLabel,
                      style: AppTheme.textTheme.labelSmall),
                ],
                if (message.generationDuration != null) ...[
                  const SizedBox(width: 8),
                  Text('· ${_formatDuration(message.generationDuration!)}',
                      style: AppTheme.textTheme.labelSmall),
                ],
                const Spacer(),
                Opacity(
                  opacity: _hovering ? 1 : 0,
                  child: _CopyLabel(onTap: _copy),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: AppTheme.surface,
                  border: Border.all(color: AppTheme.border)),
              child: MarkdownBody(
                data: message.content,
                selectable: true,
                styleSheet: _markdownStyleSheet(),
                builders: {'pre': _CodeBlockBuilder()},
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _normalizeLineBreaks(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

String _formatDuration(Duration d) {
  final seconds = d.inMilliseconds / 1000;
  return '${seconds.toStringAsFixed(1)}s';
}

/// Small text-style "[copier]"/"[copié]" affordance — matches the ASCII/
/// text-forward terminal language (see the design brief) rather than a
/// Material icon button.
class _CopyLabel extends StatefulWidget {
  const _CopyLabel({required this.onTap});

  final Future<void> Function() onTap;

  @override
  State<_CopyLabel> createState() => _CopyLabelState();
}

class _CopyLabelState extends State<_CopyLabel> {
  bool _copied = false;

  Future<void> _handleTap() async {
    await widget.onTap();
    if (!mounted) return;
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: _handleTap,
      child: Text(
        _copied ? '[copié]' : '[copier]',
        style: AppTheme.textTheme.labelSmall?.copyWith(
          color: _copied ? AppTheme.statusOk : AppTheme.textMuted,
        ),
      ),
    );
  }
}

// Hierarchy comes from weight/size, not color — the accent is reserved for
// the send button and the active-model indicator (see AppTheme's doc), not
// spread across every heading/blockquote a reply happens to contain.
MarkdownStyleSheet _markdownStyleSheet() {
  const textTheme = AppTheme.textTheme;
  return MarkdownStyleSheet(
    p: textTheme.bodyMedium,
    h1: textTheme.titleLarge,
    h2: textTheme.titleMedium,
    h3: textTheme.titleSmall,
    strong: const TextStyle(
      fontWeight: FontWeight.bold,
      color: AppTheme.textPrimary,
      fontFamily: AppTheme.monoFontFamily,
    ),
    em: const TextStyle(
      fontStyle: FontStyle.italic,
      color: AppTheme.textPrimary,
      fontFamily: AppTheme.monoFontFamily,
    ),
    listBullet: textTheme.bodyMedium,
    a: const TextStyle(
      color: AppTheme.textPrimary,
      decoration: TextDecoration.underline,
      fontFamily: AppTheme.monoFontFamily,
    ),
    code: const TextStyle(
      fontFamily: AppTheme.monoFontFamily,
      fontSize: 13,
      backgroundColor: AppTheme.surfaceRaised,
      color: AppTheme.textPrimary,
    ),
    blockquoteDecoration: const BoxDecoration(
      color: AppTheme.surfaceRaised,
      border: Border(left: BorderSide(color: AppTheme.borderStrong, width: 3)),
    ),
    blockquotePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    horizontalRuleDecoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppTheme.border)),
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
/// a hover-visible copy button — instead of flutter_markdown_plus's default
/// plain-text box.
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

class _CodeBlock extends StatefulWidget {
  const _CodeBlock({required this.code, required this.language});

  final String code;
  final String? language;

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  bool _hovering = false;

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
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1D23),
          border: Border.all(color: AppTheme.borderStrong),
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
                    widget.language ?? 'text',
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      fontFamily: AppTheme.monoFontFamily,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 2),
                  child: Opacity(
                    opacity: _hovering ? 1 : 0,
                    child: _CopyButton(code: widget.code),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: HighlightView(
                  widget.code,
                  language: _safeLanguage(widget.code, widget.language),
                  theme: atomOneDarkTheme,
                  padding: EdgeInsets.zero,
                  textStyle: const TextStyle(
                    fontFamily: AppTheme.monoFontFamily,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ],
        ),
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
    return InkWell(
      onTap: _copy,
      child: Text(
        _copied ? '[copié]' : '[copier]',
        style: TextStyle(
          fontSize: 11,
          fontFamily: AppTheme.monoFontFamily,
          color: _copied ? AppTheme.statusOk : Colors.white54,
        ),
      ),
    );
  }
}
