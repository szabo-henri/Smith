import 'package:flutter/material.dart';

import '../core/conversation_sessions.dart';
import '../core/memory_client.dart';
import '../core/websocket_client.dart';
import '../models/chat_message.dart';
import '../models/model_key.dart';
import '../theme/app_theme.dart';
import '../widgets/chat_input_bar.dart';
import '../widgets/consent_card.dart';
import '../widgets/conversation_sidebar.dart';
import '../widgets/message_bubble.dart';
import '../widgets/ollama_status_indicator.dart';
import '../widgets/suggestion_card.dart';
import '../widgets/welcome_view.dart';
import 'memory_panel.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  // Not final: _startNewConversation() replaces this with a fresh instance
  // (fresh backend session_id, empty message history server-side) rather
  // than reusing a connection whose in-memory context no longer matches
  // whatever's on screen — see that method's doc.
  late WebSocketClient _wsClient;
  final _memoryClient = MemoryClient();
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

  /// True right after loading a past conversation from the sidebar, until
  /// the user actually sends a new message. See [_loadPastConversation]'s
  /// doc for why this exists: the backend has no way to resume a session's
  /// actual model context, only to display its past messages, and this
  /// banner is what keeps that limitation from being silently misleading.
  bool _viewingHistory = false;

  /// Set the moment the in-flight assistant message is first created (the
  /// first token of this turn), read back on [DoneEvent] to compute
  /// [ChatMessage.generationDuration] — see that field's doc for why the
  /// clock starts there rather than at send time.
  DateTime? _generationStartedAt;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  void _connect() {
    _wsClient = WebSocketClient();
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
            _generationStartedAt = DateTime.now();
            _messages.add(
              ChatMessage(
                  role: ChatRole.assistant,
                  content: content,
                  model: _activeGenerationModel),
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
          final startedAt = _generationStartedAt;
          final last = _messages.isEmpty ? null : _messages.last;
          if (startedAt != null &&
              last != null &&
              last.role == ChatRole.assistant) {
            last.generationDuration = DateTime.now().difference(startedAt);
          }
          _generationStartedAt = null;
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
      _viewingHistory = false;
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
    _wsClient.respondToConsent(
        projectPath: consent.projectPath, granted: granted);
  }

  /// Tears down the current connection and opens a fresh one: a new
  /// `session_id` and an empty message history server-side, matching what
  /// "new conversation" should actually mean — reusing the existing
  /// connection would leave the backend's in-memory context carrying
  /// whatever was said before, invisibly, even though the screen looks
  /// blank.
  void _startNewConversation() {
    _wsClient.dispose();
    setState(() {
      _messages.clear();
      _pendingSuggestion = null;
      _pendingConsent = null;
      _isStreaming = false;
      _activeGenerationModel = null;
      _viewingHistory = false;
    });
    _connect();
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  /// Displays a past conversation's turns, parsed back into bubbles from
  /// their stored transcripts. Also reconnects (see [_startNewConversation]
  /// for why) — the model has no memory of these turns; [_viewingHistory]
  /// is what tells the user that plainly rather than letting them assume
  /// otherwise the moment they type something.
  void _loadPastConversation(ConversationSession session) {
    final parsed = <ChatMessage>[];
    for (final turn in session.turns) {
      parsed.addAll(_parseTranscriptTurn(turn.transcript, turn.model));
    }

    _wsClient.dispose();
    setState(() {
      _messages
        ..clear()
        ..addAll(parsed);
      _pendingSuggestion = null;
      _pendingConsent = null;
      _isStreaming = false;
      _activeGenerationModel = null;
      _viewingHistory = true;
    });
    _connect();
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    _scrollToBottom();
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
    final isEmpty = _messages.isEmpty;
    return Scaffold(
      appBar: AppBar(
        leading: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu),
            tooltip: 'Historique',
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        title: const Text('Nemo'),
        actions: [
          const OllamaStatusIndicator(),
          const SizedBox(width: 16),
          // Builder gives a context below this Scaffold, needed for
          // Scaffold.of(context) to find it and open the endDrawer.
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.storage_outlined),
              tooltip: 'Mémoire',
              onPressed: () => Scaffold.of(context).openEndDrawer(),
            ),
          ),
        ],
      ),
      drawer: ConversationSidebar(
        client: _memoryClient,
        onSelectSession: _loadPastConversation,
        onNewConversation: _startNewConversation,
      ),
      endDrawer: MemoryPanel(),
      body: SafeArea(child: isEmpty ? _buildWelcomeBody() : _buildActiveBody()),
    );
  }

  Widget _buildWelcomeBody() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const WelcomeView(),
              const SizedBox(height: 28),
              _buildInputBar()
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveBody() {
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: _messages.length,
            itemBuilder: (context, index) =>
                MessageBubble(message: _messages[index]),
          ),
        ),
        if (_viewingHistory) _buildHistoryBanner(),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: _buildInputBar(),
        ),
      ],
    );
  }

  Widget _buildHistoryBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.history, size: 16, color: AppTheme.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Conversation archivée — l\'envoi d\'un message en démarre une nouvelle.',
              style: AppTheme.textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return ChatInputBar(
      controller: _inputController,
      selectedModel: _selectedModel,
      onModelChanged: (model) => setState(() => _selectedModel = model),
      onSend: _sendMessage,
      onTranscript: _handleTranscript,
      isStreaming: _isStreaming,
    );
  }

  // Appends rather than overwrites, so a transcript never silently discards
  // whatever the user had already typed before switching to voice.
  void _handleTranscript(String text) {
    setState(() {
      final existing = _inputController.text;
      _inputController.text = existing.isEmpty ? text : '$existing $text';
      _inputController.selection =
          TextSelection.collapsed(offset: _inputController.text.length);
    });
  }
}

/// Splits a stored transcript ("Henri : ...\nNemo : ...") back into the two
/// bubbles it represents. Falls back to showing the raw transcript as a
/// single note if it doesn't match that shape — a differently-formatted or
/// legacy row must never crash the sidebar's "load" action.
List<ChatMessage> _parseTranscriptTurn(String transcript, String modelTag) {
  final match = RegExp(
    r'^Henri\s*:\s*(.*?)\nNemo\s*:\s*(.*)$',
    dotAll: true,
  ).firstMatch(transcript);
  if (match == null) {
    return [ChatMessage(role: ChatRole.assistant, content: transcript)];
  }
  return [
    ChatMessage(role: ChatRole.user, content: match.group(1)!.trim()),
    ChatMessage(
      role: ChatRole.assistant,
      content: match.group(2)!.trim(),
      model: ModelKey.fromModelTag(modelTag),
    ),
  ];
}
