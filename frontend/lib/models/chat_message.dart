import 'model_key.dart';

enum ChatRole { user, assistant }

class ChatMessage {
  ChatMessage({required this.role, required this.content, DateTime? timestamp, this.model})
    : timestamp = timestamp ?? DateTime.now();

  final ChatRole role;

  /// Mutable so the in-flight assistant bubble can grow as tokens stream in.
  String content;

  final DateTime timestamp;

  /// Which model generated this reply, for display. Null for user messages.
  final ModelKey? model;
}
