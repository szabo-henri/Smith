import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/model_key.dart';

/// Events streamed back from the backend's /ws/chat WebSocket.
///
/// Sealed so callers can `switch` over it with exhaustiveness checking
/// instead of branching on a raw `type` string.
sealed class ChatEvent {
  const ChatEvent();
}

class TokenEvent extends ChatEvent {
  const TokenEvent(this.content);
  final String content;
}

class SuggestionEvent extends ChatEvent {
  const SuggestionEvent({required this.suggestedModel, required this.reason});
  final ModelKey suggestedModel;
  final String reason;
}

class DoneEvent extends ChatEvent {
  const DoneEvent();
}

/// Sent when the backend needs explicit per-project filesystem access
/// consent before it can run a pending tool call. The turn is paused
/// server-side until a matching [WebSocketClient.respondToConsent] call
/// arrives — the model never gets to touch the filesystem on its own say-so.
class ConsentRequestEvent extends ChatEvent {
  const ConsentRequestEvent({
    required this.projectPath,
    required this.actionName,
    required this.reason,
    this.protected = false,
  });

  final String projectPath;
  final String actionName;
  final String reason;

  /// True when the file actually being touched is marked "important" in
  /// the backend's protected-files table (Phase 5) — [ChatScreen] renders
  /// `StrictConsentCard` instead of the plain `ConsentCard` when this is
  /// set. Defaults to false so an older-shaped frame (or a plain read-access
  /// `consent_request`, which never carries this field at all) still parses
  /// as an ordinary request.
  final bool protected;
}

/// Sent once a tool call has actually been decided — run, refused by the
/// sandbox before any confirmation card was shown, or failed at execution
/// (`status`: "success" | "error" | "blocked"). Unlike every other event
/// here, this isn't needed to drive the turn forward (the server doesn't
/// wait on a reply to it) — it exists purely so the UI has a
/// direct, LLM-independent signal for a refused/failed action instead of
/// relying on the model's own streamed text to describe what happened.
/// qwen2.5-coder:14b has been observed narrating a blocked tool's JSON
/// error as if the action had succeeded, so that text can't be trusted
/// alone (see docs/CLAUDE.md's note on its degraded tool-calling behavior).
class ActionResultEvent extends ChatEvent {
  const ActionResultEvent({
    required this.actionName,
    required this.status,
    this.reason,
  });

  final String actionName;
  final String status;
  final String? reason;
}

/// Wraps the raw connection to JARVIS's /ws/chat endpoint: sends
/// `{"message", "model"}` (new turn), `{"type": "confirm", "model"}`
/// (answering a pending model suggestion), or `{"type": "consent_response",
/// "project_path", "granted"}` (answering a pending filesystem access
/// request) payloads, and republishes each server frame as a typed
/// [ChatEvent] on a broadcast stream that survives reconnects.
class WebSocketClient {
  WebSocketClient({this.uri = 'ws://127.0.0.1:8000/ws/chat'});

  final String uri;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  final _eventController = StreamController<ChatEvent>.broadcast();
  bool _disposed = false;

  Stream<ChatEvent> get events => _eventController.stream;

  void connect() {
    if (_disposed) return;
    final channel = WebSocketChannel.connect(Uri.parse(uri));
    _channel = channel;
    _subscription = channel.stream.listen(
      _handleRawMessage,
      // A dropped connection isn't fatal for this early phase — just retry.
      onError: (_) => _scheduleReconnect(),
      onDone: _scheduleReconnect,
      cancelOnError: true,
    );
  }

  void _handleRawMessage(dynamic raw) {
    // Each server frame is one JSON object: {"type": "token"|"suggestion"|"done", ...}.
    // Malformed or unrecognized frames are dropped rather than crashing the app.
    try {
      final decoded = jsonDecode(raw as String);
      if (decoded is! Map<String, dynamic>) return;

      switch (decoded['type']) {
        case 'token':
          _eventController.add(TokenEvent(decoded['content'] as String? ?? ''));
        case 'suggestion':
          final suggestedModel = ModelKey.fromWire(decoded['suggested_model'] as String?);
          if (suggestedModel != null) {
            _eventController.add(
              SuggestionEvent(
                suggestedModel: suggestedModel,
                reason: decoded['reason'] as String? ?? '',
              ),
            );
          }
        case 'done':
          _eventController.add(const DoneEvent());
        case 'consent_request':
          _eventController.add(
            ConsentRequestEvent(
              projectPath: decoded['project_path'] as String? ?? '',
              actionName: decoded['action_name'] as String? ?? '',
              reason: decoded['reason'] as String? ?? '',
              protected: decoded['protected'] as bool? ?? false,
            ),
          );
        case 'action':
          _eventController.add(
            ActionResultEvent(
              actionName: decoded['action_name'] as String? ?? '',
              status: decoded['status'] as String? ?? '',
              reason: decoded['reason'] as String?,
            ),
          );
      }
    } catch (_) {
      // Ignore unparseable frames.
    }
  }

  void _scheduleReconnect() {
    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    if (_disposed) return;
    Future.delayed(const Duration(seconds: 2), connect);
  }

  void sendMessage(String text, ModelKey model) {
    _channel?.sink.add(jsonEncode({'message': text, 'model': model.wireValue}));
  }

  /// Answers a pending {"type": "suggestion", ...} frame: tells the server
  /// which model to actually generate with, so it can resume the request
  /// that's been paused waiting for this decision.
  void confirmModel(ModelKey model) {
    _channel?.sink.add(jsonEncode({'type': 'confirm', 'model': model.wireValue}));
  }

  /// Answers a pending {"type": "consent_request", ...} frame, resuming the
  /// paused tool call (or telling the server to report it as denied).
  void respondToConsent({required String projectPath, required bool granted}) {
    _channel?.sink.add(
      jsonEncode({'type': 'consent_response', 'project_path': projectPath, 'granted': granted}),
    );
  }

  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _channel?.sink.close();
    _eventController.close();
  }
}
