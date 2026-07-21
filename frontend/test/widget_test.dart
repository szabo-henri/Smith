import 'package:flutter_test/flutter_test.dart';

import 'package:jarvis_frontend/main.dart';

void main() {
  testWidgets('JarvisApp renders the chat screen title', (tester) async {
    await tester.pumpWidget(const JarvisApp());

    expect(find.text('JARVIS'), findsOneWidget);
  });
}
