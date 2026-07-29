import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:jarvis_frontend/core/memory_client.dart';
import 'package:jarvis_frontend/screens/memory_panel.dart';

MemoryClient _mockedClient({
  List<Map<String, dynamic>> entities = const [],
  List<Map<String, dynamic>> relations = const [],
}) {
  final mockHttpClient = MockClient((request) async {
    if (request.method == 'GET' && request.url.path == '/memory/entities') {
      return http.Response(jsonEncode(entities), 200);
    }
    if (request.method == 'GET' && request.url.path == '/memory/relations') {
      return http.Response(jsonEncode(relations), 200);
    }
    return http.Response('not found', 404);
  });

  return MemoryClient(httpClient: mockHttpClient);
}

Widget _wrapInScaffoldWithEndDrawer(Widget drawer) {
  return MaterialApp(
    home: Scaffold(appBar: AppBar(title: const Text('Test host')), endDrawer: drawer),
  );
}

void main() {
  testWidgets('MemoryPanel builds without error with mocked, empty data', (tester) async {
    final panel = MemoryPanel(client: _mockedClient());

    await tester.pumpWidget(_wrapInScaffoldWithEndDrawer(panel));
    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
    scaffoldState.openEndDrawer();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Mémoire'), findsOneWidget);
    expect(find.text('Lancer l\'extraction'), findsOneWidget);
    expect(find.text('Réinitialiser la mémoire'), findsOneWidget);
    expect(find.text('Aucune entité pour le moment.'), findsOneWidget);
  });

  testWidgets('MemoryPanel renders mocked entities in a compact list', (tester) async {
    final panel = MemoryPanel(
      client: _mockedClient(
        entities: [
          {
            'id': 1,
            'type': 'personne',
            'name': 'Henri',
            'description': 'Développe JARVIS.',
            'created_at': '2026-07-27T10:00:00+00:00',
            'last_updated_at': '2026-07-27T10:00:00+00:00',
            'last_reinforced_at': '2026-07-27T10:00:00+00:00',
          },
          {
            'id': 2,
            'type': 'projet',
            'name': 'JARVIS',
            'description': 'Assistant personnel local-first.',
            'created_at': '2026-07-27T10:00:00+00:00',
            'last_updated_at': '2026-07-27T10:00:00+00:00',
            'last_reinforced_at': '2026-07-27T10:00:00+00:00',
          },
        ],
        relations: [
          {
            'id': 1,
            'from_entity_id': 1,
            'to_entity_id': 2,
            'relation_type': 'travaille_sur',
            'description': null,
            'created_at': '2026-07-27T10:00:00+00:00',
            'last_reinforced_at': '2026-07-27T10:00:00+00:00',
          },
        ],
      ),
    );

    await tester.pumpWidget(_wrapInScaffoldWithEndDrawer(panel));
    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
    scaffoldState.openEndDrawer();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Henri'), findsOneWidget);
    expect(find.text('JARVIS'), findsOneWidget);
    expect(find.text('personne'), findsOneWidget);
    expect(find.text('projet'), findsOneWidget);
    expect(find.text('2 entité(s) · 1 relation(s)'), findsOneWidget);
  });

  testWidgets('MemoryPanel shows a load error without crashing', (tester) async {
    final mockHttpClient = MockClient((request) async => http.Response('boom', 500));
    final panel = MemoryPanel(client: MemoryClient(httpClient: mockHttpClient));

    await tester.pumpWidget(_wrapInScaffoldWithEndDrawer(panel));
    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
    scaffoldState.openEndDrawer();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Impossible de charger la mémoire'), findsOneWidget);
  });
}
