import 'package:web_socket_channel/web_socket_channel.dart';

/// Thin wrapper around the JARVIS backend's /ws/chat endpoint.
///
/// Phase 0: connection skeleton only, not wired into the UI yet.
class WebSocketClient {
  WebSocketClient({this.uri = 'ws://127.0.0.1:8000/ws/chat'});

  final String uri;
  WebSocketChannel? _channel;

  Stream<dynamic> connect() {
    final channel = WebSocketChannel.connect(Uri.parse(uri));
    _channel = channel;
    return channel.stream;
  }

  void send(String message) {
    _channel?.sink.add(message);
  }

  void close() {
    _channel?.sink.close();
    _channel = null;
  }
}
