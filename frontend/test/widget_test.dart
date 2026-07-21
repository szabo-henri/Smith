import 'package:flutter_test/flutter_test.dart';

import 'package:jarvis_frontend/main.dart';

void main() {
  testWidgets('JarvisApp renders the chat screen without error', (tester) async {
    await tester.pumpWidget(const JarvisApp());

    expect(find.text('JARVIS'), findsOneWidget);
    expect(find.text('Rapide'), findsOneWidget);
    expect(find.text('Approfondi'), findsOneWidget);
  });
}
