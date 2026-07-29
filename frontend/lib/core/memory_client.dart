import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/memory_models.dart';

/// REST client for JARVIS's Phase 3 memory endpoints. Deliberately separate
/// from [WebSocketClient]: the memory panel's actions (trigger an
/// extraction, list entities, reset) are one-shot request/response calls,
/// not a streaming conversation, so plain HTTP fits better than reusing —
/// or worse, blocking on — the chat socket for something unrelated to it.
///
/// Takes an injectable [http.Client] (defaulting to a real one) so tests
/// can supply a `MockClient` from `package:http/testing.dart` instead of
/// hitting a real backend.
class MemoryClient {
  MemoryClient({this.baseUrl = 'http://127.0.0.1:8000', http.Client? httpClient})
    : _httpClient = httpClient ?? http.Client();

  final String baseUrl;
  final http.Client _httpClient;

  /// `POST /memory/extract` — starts a run, returns its id immediately;
  /// the backend keeps working on it as a background task.
  Future<int> startExtraction() async {
    final response = await _httpClient.post(Uri.parse('$baseUrl/memory/extract'));
    _checkOk(response);
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return body['run_id'] as int;
  }

  /// `GET /memory/extract/{runId}` — current status of a run started by
  /// [startExtraction]. Callers poll this until [ExtractionRun.isFinished].
  Future<ExtractionRun> getExtractionStatus(int runId) async {
    final response = await _httpClient.get(Uri.parse('$baseUrl/memory/extract/$runId'));
    _checkOk(response);
    return ExtractionRun.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  /// `GET /memory/entities` — every entity currently in the graph.
  Future<List<MemoryEntity>> getEntities() async {
    final response = await _httpClient.get(Uri.parse('$baseUrl/memory/entities'));
    _checkOk(response);
    final body = jsonDecode(response.body) as List<dynamic>;
    return body.map((e) => MemoryEntity.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// `GET /memory/relations` — every relation currently in the graph.
  Future<List<MemoryRelation>> getRelations() async {
    final response = await _httpClient.get(Uri.parse('$baseUrl/memory/relations'));
    _checkOk(response);
    final body = jsonDecode(response.body) as List<dynamic>;
    return body.map((r) => MemoryRelation.fromJson(r as Map<String, dynamic>)).toList();
  }

  /// `GET /memory/conversations` — every recorded conversation turn, oldest
  /// first. The frontend groups these by `session_id` itself (see
  /// `core/conversation_sessions.dart`) rather than the backend
  /// pre-grouping them, consistent with how entities/relations hand back
  /// raw rows.
  Future<List<ConversationTurn>> getConversations() async {
    final response = await _httpClient.get(Uri.parse('$baseUrl/memory/conversations'));
    _checkOk(response);
    final body = jsonDecode(response.body) as List<dynamic>;
    return body.map((c) => ConversationTurn.fromJson(c as Map<String, dynamic>)).toList();
  }

  /// `POST /memory/reset` — wipes the whole knowledge graph. `confirm` is
  /// required and always sent explicitly (mirroring the backend's own
  /// confirmation gate, which 400s without `{"confirm": true}`) so this
  /// method can never be called into silently doing something destructive.
  Future<void> resetMemory({required bool confirm}) async {
    final response = await _httpClient.post(
      Uri.parse('$baseUrl/memory/reset'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'confirm': confirm}),
    );
    _checkOk(response);
  }

  void _checkOk(http.Response response) {
    if (response.statusCode >= 400) {
      throw MemoryClientException(response.statusCode, response.body);
    }
  }
}

class MemoryClientException implements Exception {
  MemoryClientException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  @override
  String toString() => 'MemoryClientException($statusCode): $body';
}
