import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jarvis_frontend/widgets/strict_consent_card.dart';

void main() {
  testWidgets('StrictConsentCard renders the protected-file warning distinctly', (tester) async {
    var lastDecision = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StrictConsentCard(
            projectPath: 'important.txt',
            actionName: 'rename_file',
            reason: '⚠ FICHIER PROTÉGÉ : « important.txt » est marqué comme important.',
            onDecision: lastDecision.add,
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('FICHIER PROTÉGÉ — CONFIRMATION STRICTE'), findsOneWidget);
    expect(find.text('Renommage demandé : important.txt'), findsOneWidget);
    // Distinct button labels from ConsentCard's "Autoriser"/"Refuser" — part
    // of what makes this a genuinely different widget, not a recolor.
    expect(find.text('Confirmer malgré tout'), findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);
    expect(find.text('Autoriser'), findsNothing);
  });

  testWidgets('StrictConsentCard disables both buttons after the first decision', (tester) async {
    var decisions = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StrictConsentCard(
            projectPath: 'important.txt',
            actionName: 'move_file',
            reason: 'reason',
            onDecision: decisions.add,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Confirmer malgré tout'));
    await tester.tap(find.text('Confirmer malgré tout'));
    await tester.pump();

    expect(decisions, [true]);
  });
}
