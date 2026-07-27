import 'package:flutter/material.dart';

import '../core/websocket_client.dart';
import '../models/chat_message.dart';
import '../models/model_key.dart';
import '../widgets/consent_card.dart';
import '../widgets/message_bubble.dart';
import '../widgets/model_selector.dart';
import '../widgets/suggestion_card.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _wsClient = WebSocketClient();
  final _messages = <ChatMessage>[];
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();

  ModelKey _selectedModel = ModelKey.fast;
  SuggestionEvent? _pendingSuggestion;
  ConsentRequestEvent? _pendingConsent;
  bool _isStreaming = false;

  /// Model actually generating the in-flight reply. Distinct from
  /// [_selectedModel] because a suggestion can switch mid-request without
  /// touching the default used for the *next* message the user types.
  ModelKey? _activeGenerationModel;

  @override
  void initState() {
    super.initState();
    _wsClient.connect();
    _wsClient.events.listen(_handleEvent);
  }

  @override
  void dispose() {
    _wsClient.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // Each server frame updates the UI incrementally. The server may pause
  // *before* generating anything and send "suggestion" first — in that case
  // no assistant bubble exists yet, so the first "token" received (whether
  // it's the first one overall or the first one after a suggestion decision)
  // creates it lazily. "done" re-enables the input.
  void _handleEvent(ChatEvent event) {
    switch (event) {
      case TokenEvent(:final content):
        setState(() {
          final last = _messages.isEmpty ? null : _messages.last;
          if (last == null || last.role != ChatRole.assistant) {
            _messages.add(
              ChatMessage(role: ChatRole.assistant, content: content, model: _activeGenerationModel),
            );
          } else {
            last.content += content;
          }
        });
        _scrollToBottom();
      case SuggestionEvent():
        setState(() => _pendingSuggestion = event);
      case ConsentRequestEvent():
        // The server is paused mid-turn awaiting this decision — input stays
        // disabled (still _isStreaming) exactly as it would mid-generation.
        setState(() => _pendingConsent = event);
      case DoneEvent():
        setState(() {
          _isStreaming = false;
          _activeGenerationModel = null;
        });
    }
  }

  void _sendMessage() {
    final text = _inputController.text.trim();
    if (text.isEmpty || _isStreaming) return;

    setState(() {
      _messages.add(ChatMessage(role: ChatRole.user, content: text));
      _pendingSuggestion = null;
      _pendingConsent = null;
      _isStreaming = true;
      _activeGenerationModel = _selectedModel;
    });
    _wsClient.sendMessage(text, _selectedModel);
    _inputController.clear();
    _scrollToBottom();
  }

  // Accepting updates the default for future messages too — the switch
  // "sticks" until changed manually, same as picking it from the selector.
  void _acceptSuggestion() {
    final suggestion = _pendingSuggestion;
    if (suggestion == null) return;
    setState(() {
      _selectedModel = suggestion.suggestedModel;
      _activeGenerationModel = suggestion.suggestedModel;
      _pendingSuggestion = null;
    });
    _wsClient.confirmModel(suggestion.suggestedModel);
  }

  void _dismissSuggestion() {
    final model = _activeGenerationModel ?? _selectedModel;
    setState(() => _pendingSuggestion = null);
    _wsClient.confirmModel(model);
  }

  void _decideConsent(bool granted) {
    final consent = _pendingConsent;
    if (consent == null) return;
    setState(() => _pendingConsent = null);
    _wsClient.respondToConsent(projectPath: consent.projectPath, granted: granted);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('JARVIS'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(
              child: Text(
                'Modèle actif : ${_selectedModel.modelLabel}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: ModelSelector(
              selected: _selectedModel,
              onChanged: (model) => setState(() => _selectedModel = model),
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _messages.length,
              itemBuilder: (context, index) => MessageBubble(message: _messages[index]),
            ),
          ),
          if (_pendingSuggestion case final suggestion?)
            SuggestionCard(
              suggestedModel: suggestion.suggestedModel,
              reason: suggestion.reason,
              onAccept: _acceptSuggestion,
              onDismiss: _dismissSuggestion,
            ),
          if (_pendingConsent case final consent?)
            ConsentCard(
              projectPath: consent.projectPath,
              actionName: consent.actionName,
              reason: consent.reason,
              onDecision: _decideConsent,
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputController,
                      decoration: const InputDecoration(
                        hintText: 'Écris un message…',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _isStreaming ? null : _sendMessage,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
