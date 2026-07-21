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
  testWidgets('MessageBubble renders assistant Markdown with a code block without error', (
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
    // The code block's copy button confirms the custom builder actually ran.
    expect(find.byIcon(Icons.copy), findsOneWidget);
  });

  testWidgets('MessageBubble tolerates an unterminated code fence (mid-stream)', (tester) async {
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
}
