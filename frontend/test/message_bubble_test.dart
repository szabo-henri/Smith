import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jarvis_frontend/models/chat_message.dart';
import 'package:jarvis_frontend/models/model_key.dart';
import 'package:jarvis_frontend/widgets/message_bubble.dart';

const _markdownWithCodeBlock = '''
### Title

Some **bold** text and a list:

- item one
- item two

```python
def hello():
    print("hi")
```
''';

void main() {
  testWidgets(
      'MessageBubble renders assistant Markdown with a code block without error',
      (
    tester,
  ) async {
    final message = ChatMessage(
      role: ChatRole.assistant,
      content: _markdownWithCodeBlock,
      model: ModelKey.fast,
    );

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: MessageBubble(message: message))),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(MessageBubble), findsOneWidget);
    // One "[copier]" for the whole response block, one for the code block
    // inside it — both present in the tree (hover-gated via Opacity, not
    // conditionally built), confirming the custom code-block builder ran.
    expect(find.text('[copier]'), findsNWidgets(2));
  });

  testWidgets('MessageBubble tolerates an unterminated code fence (mid-stream)',
      (tester) async {
    final message = ChatMessage(
      role: ChatRole.assistant,
      content: '```python\ndef hello():\n    print("hi"',
      model: ModelKey.fast,
    );

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: MessageBubble(message: message))),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'MessageBubble renders a system notice distinctly, as plain text not Markdown',
      (tester) async {
    final message = ChatMessage(
      role: ChatRole.system,
      content: "Chemin en dehors des dossiers autorisés, action refusée : '/etc/hostname' is outside every allowed root",
    );

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: MessageBubble(message: message))),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('action refusée'), findsOneWidget);
  });
}
