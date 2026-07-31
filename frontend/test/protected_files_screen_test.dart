import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:jarvis_frontend/core/protected_files_client.dart';
import 'package:jarvis_frontend/screens/protected_files_screen.dart';

/// `http.Response` picks its body encoding from the `Content-Type` header's
/// charset — UTF-8 only if that header says `application/json`, Latin-1
/// otherwise (see the package's own doc comment on `Response.body`), and
/// the raw constructor sends no headers at all by default. Without an
/// explicit content-type here, it throws ("Contains invalid characters")
/// the moment a mocked JSON payload contains something outside Latin-1,
/// e.g. the "→" used in journal summaries below. Every mocked JSON
/// response in this file goes through this instead of the raw constructor.
http.Response _jsonResponse(Object data, [int statusCode = 200]) {
  return http.Response(
    jsonEncode(data),
    statusCode,
    headers: {'content-type': 'application/json'},
  );
}

/// Every test's mock server must answer the two right-column polling
/// endpoints too (`GET /protected-files/` and `GET
/// /protected-files/recent-actions`, fired from `initState` and every
/// `_pollInterval` tick) — this wraps a directory-listing handler with
/// empty-but-successful responses for both, so tests that only care about
/// the left column don't need to repeat that boilerplate.
MockClient _serverWithRightColumnDefaults(
  Future<http.Response> Function(http.Request request) handleDirectoryOrToggle,
) {
  return MockClient((request) async {
    if (request.method == 'GET' && request.url.path == '/protected-files/') {
      return _jsonResponse([]);
    }
    if (request.method == 'GET' && request.url.path == '/protected-files/recent-actions') {
      return _jsonResponse([]);
    }
    return handleDirectoryOrToggle(request);
  });
}

void main() {
  testWidgets('ProtectedFilesScreen lists entries with terminal-style tags and toggles', (tester) async {
    final mockHttpClient = _serverWithRightColumnDefaults((request) async {
      if (request.method == 'GET' && request.url.path == '/protected-files/list') {
        return _jsonResponse({
          'path': '/home/user/Documents/Smith',
          'display_path': 'Smith',
          'entries': [
            {
              'path': '/home/user/Documents/Smith/important.txt',
              'display_path': 'important.txt',
              'name': 'important.txt',
              'is_dir': false,
              'protected': true,
            },
            {
              'path': '/home/user/Documents/Smith/notes.txt',
              'display_path': 'notes.txt',
              'name': 'notes.txt',
              'is_dir': false,
              'protected': false,
            },
          ],
        });
      }
      return http.Response('not found', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ProtectedFilesScreen(client: ProtectedFilesClient(httpClient: mockHttpClient)),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // Title follows the "nemo > ..." prompt convention instead of a plain
    // Material headline.
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.textContaining('fichiers_proteges')),
      findsOneWidget,
    );
    // Text tags instead of Material folder/file icons.
    expect(find.text('[FILE]'), findsNWidgets(2));
    expect(find.text('important.txt'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);
    // Bracketed text toggle instead of a Material Switch.
    expect(find.text('[ON]'), findsOneWidget);
    expect(find.text('[OFF]'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    // The two right-column panel headers are present.
    expect(find.text('# fichiers_proteges'), findsOneWidget);
    expect(find.text('# journal_recent'), findsOneWidget);
  });

  testWidgets('Tapping the toggle calls the backend and flips immediately', (tester) async {
    final toggleRequests = <Map<String, dynamic>>[];
    final mockHttpClient = _serverWithRightColumnDefaults((request) async {
      if (request.method == 'GET' && request.url.path == '/protected-files/list') {
        return _jsonResponse({
          'path': '/sandbox',
          'display_path': 'Smith',
          'entries': [
            {
              'path': '/sandbox/notes.txt',
              'display_path': 'notes.txt',
              'name': 'notes.txt',
              'is_dir': false,
              'protected': false,
            },
          ],
        });
      }
      if (request.method == 'POST' && request.url.path == '/protected-files/toggle') {
        toggleRequests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _jsonResponse({'path': '/sandbox/notes.txt', 'protected': true});
      }
      return http.Response('not found', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ProtectedFilesScreen(client: ProtectedFilesClient(httpClient: mockHttpClient)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('[OFF]'), findsOneWidget);
    await tester.tap(find.text('[OFF]'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(toggleRequests, [
      {'path': '/sandbox/notes.txt', 'protected': true},
    ]);
    expect(find.text('[ON]'), findsOneWidget);
    expect(find.text('[OFF]'), findsNothing);
  });

  testWidgets('Tapping a directory drills down and updates the breadcrumb', (tester) async {
    final requestedPaths = <String>[];
    final mockHttpClient = _serverWithRightColumnDefaults((request) async {
      if (request.method == 'GET' && request.url.path == '/protected-files/list') {
        final path = request.url.queryParameters['path'] ?? '.';
        requestedPaths.add(path);
        if (path == '.') {
          return _jsonResponse({
            'path': '/sandbox',
            'display_path': 'Smith',
            'entries': [
              {
                'path': '/sandbox/sub',
                'display_path': 'sub',
                'name': 'sub',
                'is_dir': true,
                'protected': false,
              },
            ],
          });
        }
        return _jsonResponse({'path': '/sandbox/sub', 'display_path': 'sub', 'entries': []});
      }
      return http.Response('not found', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ProtectedFilesScreen(client: ProtectedFilesClient(httpClient: mockHttpClient)),
      ),
    );
    await tester.pumpAndSettle();

    // Directory rows render with a trailing '/', ls -F style, and an
    // explicit "cd ->" drill-down marker instead of a bare chevron.
    expect(find.text('sub/'), findsOneWidget);
    expect(find.text('[DIR]'), findsOneWidget);
    expect(find.text('cd ->'), findsOneWidget);

    await tester.tap(find.text('sub/'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(requestedPaths, ['.', '/sandbox/sub']);
    expect(find.text('# dossier vide'), findsOneWidget);
    // Breadcrumb now shows both the root and the drilled-down segment.
    expect(find.text('Smith'), findsOneWidget);
    expect(find.text('sub'), findsOneWidget);
  });

  testWidgets('Tapping an ancestor breadcrumb segment jumps back up', (tester) async {
    final requestedPaths = <String>[];
    final mockHttpClient = _serverWithRightColumnDefaults((request) async {
      if (request.method != 'GET' || request.url.path != '/protected-files/list') {
        return http.Response('not found', 404);
      }
      final path = request.url.queryParameters['path'] ?? '.';
      requestedPaths.add(path);
      if (path == '.') {
        return _jsonResponse({
          'path': '/sandbox',
          'display_path': 'Smith',
          'entries': [
            {
              'path': '/sandbox/sub',
              'display_path': 'sub',
              'name': 'sub',
              'is_dir': true,
              'protected': false,
            },
          ],
        });
      }
      return _jsonResponse({'path': '/sandbox/sub', 'display_path': 'sub', 'entries': []});
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ProtectedFilesScreen(client: ProtectedFilesClient(httpClient: mockHttpClient)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('sub/'));
    await tester.pumpAndSettle();
    expect(requestedPaths, ['.', '/sandbox/sub']);

    // Jump back to the root via the non-current breadcrumb segment.
    await tester.tap(find.text('Smith'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(requestedPaths, ['.', '/sandbox/sub', '.']);
    expect(find.text('sub/'), findsOneWidget);
  });

  testWidgets('Right column lists sandbox-wide protected paths and the recent-actions journal', (
    tester,
  ) async {
    final mockHttpClient = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/protected-files/list') {
        return _jsonResponse({'path': '/sandbox', 'display_path': 'Smith', 'entries': []});
      }
      if (request.method == 'GET' && request.url.path == '/protected-files/') {
        return _jsonResponse([
          {
            'path': '/sandbox/sub/important.txt',
            'display_path': 'sub/important.txt',
            'parent_path': '/sandbox/sub',
            'marked_at': '2026-07-30T22:13:33.220973+00:00',
          },
        ]);
      }
      if (request.method == 'GET' && request.url.path == '/protected-files/recent-actions') {
        return _jsonResponse([
          {
            'timestamp': '2026-07-30T22:13:53.062622+00:00',
            'action_name': 'rename_file',
            'summary': 'notes.txt → renamed.txt',
            'result_status': 'blocked',
            'protected': true,
          },
        ]);
      }
      return http.Response('not found', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ProtectedFilesScreen(client: ProtectedFilesClient(httpClient: mockHttpClient)),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('sub/important.txt'), findsOneWidget);
    expect(find.text('rename_file'), findsOneWidget);
    expect(find.text('notes.txt → renamed.txt'), findsOneWidget);
    expect(find.text('[blocked]'), findsOneWidget);
    expect(find.text('[PROTEGE]'), findsOneWidget);
  });

  testWidgets('Tapping a protected-path entry jumps the browser to its parent folder', (tester) async {
    final requestedPaths = <String>[];
    final mockHttpClient = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/protected-files/') {
        return _jsonResponse([
          {
            'path': '/sandbox/sub/important.txt',
            'display_path': 'sub/important.txt',
            'parent_path': '/sandbox/sub',
            'marked_at': '2026-07-30T22:13:33.220973+00:00',
          },
        ]);
      }
      if (request.method == 'GET' && request.url.path == '/protected-files/recent-actions') {
        return _jsonResponse([]);
      }
      if (request.method == 'GET' && request.url.path == '/protected-files/list') {
        final path = request.url.queryParameters['path'] ?? '.';
        requestedPaths.add(path);
        return _jsonResponse({
          'path': path == '.' ? '/sandbox' : path,
          'display_path': path == '.' ? 'Smith' : 'sub',
          'entries': [],
        });
      }
      return http.Response('not found', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ProtectedFilesScreen(client: ProtectedFilesClient(httpClient: mockHttpClient)),
      ),
    );
    await tester.pumpAndSettle();
    expect(requestedPaths, ['.']);

    await tester.tap(find.text('sub/important.txt'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(requestedPaths, ['.', '/sandbox/sub']);
  });
}
