import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/protected_file_entry.dart';

/// REST client for JARVIS's Phase 5 protected-files endpoints. Same shape as
/// [MemoryClient] (see that class's doc): one-shot request/response calls,
/// nothing streamed, so plain HTTP rather than the chat WebSocket.
class ProtectedFilesClient {
  ProtectedFilesClient({this.baseUrl = 'http://127.0.0.1:8000', http.Client? httpClient})
    : _httpClient = httpClient ?? http.Client();

  final String baseUrl;
  final http.Client _httpClient;

  /// `GET /protected-files/list?path=...` — one directory level (not a
  /// recursive dump, see the backend endpoint's doc). `path` defaults to the
  /// sandbox root itself.
  Future<ProtectedFilesDirectory> listDirectory({String path = '.'}) async {
    final response = await _httpClient.get(
      Uri.parse('$baseUrl/protected-files/list').replace(queryParameters: {'path': path}),
    );
    _checkOk(response);
    return ProtectedFilesDirectory.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  /// `POST /protected-files/toggle` — marks or unmarks `path`.
  Future<void> setProtected({required String path, required bool protected}) async {
    final response = await _httpClient.post(
      Uri.parse('$baseUrl/protected-files/toggle'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'path': path, 'protected': protected}),
    );
    _checkOk(response);
  }

  /// `GET /protected-files/` — every currently-marked path sandbox-wide,
  /// for the "Fichiers protégés" side panel.
  Future<List<ProtectedPathEntry>> getProtectedPaths() async {
    final response = await _httpClient.get(Uri.parse('$baseUrl/protected-files/'));
    _checkOk(response);
    final body = jsonDecode(response.body) as List<dynamic>;
    return body.map((e) => ProtectedPathEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// `GET /protected-files/recent-actions` — most-recent-first
  /// move_file/rename_file attempts, for the "Journal récent" side panel.
  Future<List<AuditJournalEntry>> getRecentActions({int limit = 20}) async {
    final response = await _httpClient.get(
      Uri.parse(
        '$baseUrl/protected-files/recent-actions',
      ).replace(queryParameters: {'limit': '$limit'}),
    );
    _checkOk(response);
    final body = jsonDecode(response.body) as List<dynamic>;
    return body.map((e) => AuditJournalEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  void _checkOk(http.Response response) {
    if (response.statusCode >= 400) {
      throw ProtectedFilesClientException(response.statusCode, response.body);
    }
  }
}

class ProtectedFilesClientException implements Exception {
  ProtectedFilesClientException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  @override
  String toString() => 'ProtectedFilesClientException($statusCode): $body';
}
