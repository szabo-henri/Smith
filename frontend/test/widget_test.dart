import 'package:flutter_test/flutter_test.dart';

import 'package:jarvis_frontend/main.dart';

void main() {
  testWidgets('NemoApp renders the chat screen without error', (tester) async {
    await tester.pumpWidget(const NemoApp());
    await tester.pump();

    expect(find.text('Nemo'), findsOneWidget);
    expect(find.text('Rapide'), findsOneWidget);
    expect(find.text('Approfondi'), findsOneWidget);
  });
}
