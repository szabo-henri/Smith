import 'package:flutter/material.dart';

/// Phase 0 placeholder: no WebSocket wiring yet, just the screen shell.
class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('JARVIS')),
      body: const Center(child: Text('Chat coming in a later phase.')),
    );
  }
}
