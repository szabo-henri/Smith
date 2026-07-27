import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jarvis_frontend/widgets/consent_card.dart';

void main() {
  testWidgets('ConsentCard renders with example props without error', (tester) async {
    var lastDecision = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConsentCard(
            projectPath: 'backend',
            actionName: 'read_file',
            reason: 'JARVIS souhaite lire des fichiers dans ce dossier pour répondre à votre question.',
            onDecision: lastDecision.add,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Accès demandé : backend'), findsOneWidget);
    expect(find.text('Autoriser'), findsOneWidget);
    expect(find.text('Refuser'), findsOneWidget);
  });

  testWidgets('ConsentCard disables both buttons after the first decision', (tester) async {
    var decisions = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConsentCard(
            projectPath: 'backend',
            actionName: 'read_file',
            reason: 'reason',
            onDecision: decisions.add,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Autoriser'));
    await tester.tap(find.text('Autoriser'));
    await tester.pump();

    expect(decisions, [true]);
  });
}
