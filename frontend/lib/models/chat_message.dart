import 'model_key.dart';

/// `system` is a locally-synthesized notice (e.g. a refused action) — never
/// something the LLM said, and never sent to the backend as conversation
/// history.
enum ChatRole { user, assistant, system }

class ChatMessage {
  ChatMessage(
      {required this.role,
      required this.content,
      DateTime? timestamp,
      this.model})
      : timestamp = timestamp ?? DateTime.now();

  final ChatRole role;

  /// Mutable so the in-flight assistant bubble can grow as tokens stream in.
  String content;

  final DateTime timestamp;

  /// Which model generated this reply, for display. Null for user messages.
  final ModelKey? model;

  /// How long this reply took to generate — from the first streamed token
  /// to the server's "done" frame (so it reflects actual generation time,
  /// not any time spent waiting on a suggestion/consent decision). Set once
  /// generation finishes; null for user messages and for an assistant
  /// message still streaming in.
  Duration? generationDuration;
}
