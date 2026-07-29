import 'dart:convert';

import 'package:http/http.dart' as http;

enum OllamaStatus { connected, disconnected }

/// Polls the backend's `/health` endpoint, which itself pings Ollama (see
/// `backend/.../api/routes.py`) — this client never talks to Ollama
/// directly, only asks the backend what it last observed.
class HealthClient {
  HealthClient(
      {this.baseUrl = 'http://127.0.0.1:8000', http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  final String baseUrl;
  final http.Client _httpClient;

  /// Never throws — any failure (timeout, connection refused, malformed
  /// body) reads as [OllamaStatus.disconnected], since from this widget's
  /// point of view "backend unreachable" and "Ollama unreachable" look the
  /// same: no usable model to talk to right now.
  Future<OllamaStatus> checkStatus() async {
    try {
      final response = await _httpClient
          .get(Uri.parse('$baseUrl/health'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) return OllamaStatus.disconnected;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['ollama'] == 'connected'
          ? OllamaStatus.connected
          : OllamaStatus.disconnected;
    } catch (_) {
      return OllamaStatus.disconnected;
    }
  }
}
