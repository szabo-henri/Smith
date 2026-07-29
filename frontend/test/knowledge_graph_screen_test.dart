import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:jarvis_frontend/core/memory_client.dart';
import 'package:jarvis_frontend/screens/knowledge_graph_screen.dart';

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

const _entities = [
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
  {
    'id': 3,
    'type': 'outil',
    'name': 'Ollama',
    'description': 'Sert les modèles LLM en local.',
    'created_at': '2026-07-27T10:00:00+00:00',
    'last_updated_at': '2026-07-27T10:00:00+00:00',
    'last_reinforced_at': '2026-07-27T10:00:00+00:00',
  },
];

const _relations = [
  {
    'id': 1,
    'from_entity_id': 1,
    'to_entity_id': 2,
    'relation_type': 'travaille_sur',
    'description': 'Développement quotidien.',
    'created_at': '2026-07-27T10:00:00+00:00',
    'last_reinforced_at': '2026-07-27T10:00:00+00:00',
  },
  {
    'id': 2,
    'from_entity_id': 2,
    'to_entity_id': 3,
    'relation_type': 'utilise',
    'description': null,
    'created_at': '2026-07-27T10:00:00+00:00',
    'last_reinforced_at': '2026-07-27T10:00:00+00:00',
  },
];

void main() {
  testWidgets('KnowledgeGraphScreen builds without error with mocked entities/relations', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeGraphScreen(client: _mockedClient(entities: _entities, relations: _relations)),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Toile de connaissances'), findsOneWidget);
    // Most-connected node (JARVIS, degree 2) is prominent enough to always
    // show its label, unlike the two degree-1 nodes at overview zoom.
    expect(find.text('JARVIS'), findsOneWidget);
  });

  testWidgets('KnowledgeGraphScreen shows an empty state without crashing', (tester) async {
    await tester.pumpWidget(MaterialApp(home: KnowledgeGraphScreen(client: _mockedClient())));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Aucune entité pour le moment.'), findsOneWidget);
  });

  testWidgets('KnowledgeGraphScreen shows a load error without crashing', (tester) async {
    final mockHttpClient = MockClient((request) async => http.Response('boom', 500));
    await tester.pumpWidget(
      MaterialApp(home: KnowledgeGraphScreen(client: MemoryClient(httpClient: mockHttpClient))),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Impossible de charger la mémoire'), findsOneWidget);
  });

  testWidgets('Tapping a node opens its detail sheet with direct relations', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: KnowledgeGraphScreen(client: _mockedClient(entities: _entities, relations: _relations)),
      ),
    );
    await tester.pumpAndSettle();

    // graphview's custom multi-child layout (RenderCustomLayoutBox) never
    // overrides applyPaintTransform, so tester.tap(finder)'s localToGlobal
    // coordinate lookup resolves to the wrong point for anything inside the
    // canvas — real pointer hit-testing is unaffected (it doesn't go
    // through that path), but the test helper is, so invoke the node's
    // onTap directly instead of relying on synthesized tap coordinates.
    // Found by its stable per-entity key rather than its label text: labels
    // now live in a separate screen-anchored overlay, not inside the
    // node's own widget subtree — see knowledge_graph_screen.dart's class
    // doc.
    final nodeArea = find.byKey(const ValueKey('graph-node-2')); // JARVIS, id 2
    final gestureDetector = tester.widget<GestureDetector>(nodeArea);
    gestureDetector.onTap!();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Relations directes (2)'), findsOneWidget);
  });
}
