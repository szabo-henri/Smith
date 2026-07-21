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

/// Wraps the raw connection to JARVIS's /ws/chat endpoint: sends
/// `{"message", "model"}` (new turn) or `{"type": "confirm", "model"}`
/// (answering a pending suggestion) payloads, and republishes each server
/// frame as a typed [ChatEvent] on a broadcast stream that survives reconnects.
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

  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _channel?.sink.close();
    _eventController.close();
  }
}
