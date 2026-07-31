import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../core/conversation_sessions.dart';
import '../core/memory_client.dart';
import '../core/tts_client.dart';
import '../core/websocket_client.dart';
import '../models/chat_message.dart';
import '../models/model_key.dart';
import '../theme/app_theme.dart';
import '../widgets/chat_input_bar.dart';
import '../widgets/consent_card.dart';
import '../widgets/conversation_sidebar.dart';
import '../widgets/message_bubble.dart';
import '../widgets/nemo_sphere.dart';
import '../widgets/ollama_status_indicator.dart';
import '../widgets/strict_consent_card.dart';
import '../widgets/suggestion_card.dart';
import '../widgets/welcome_view.dart';
import 'memory_panel.dart';
import 'protected_files_screen.dart';
import 'voice_mode_screen.dart';

/// The part of a `[PARLER]`-initiated turn `VoiceModeScreen` doesn't own —
/// waiting for the assistant's text reply, then speaking it aloud. Private
/// to this file: `VoiceModeScreen` only ever sees the resulting
/// [NemoOrbState] via [_ChatScreenState._turnStateNotifier], never this
/// enum itself.
enum _VoiceReplyPhase { waitingReply, speaking }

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
  final _ttsClient = TtsClient();
  final _audioPlayer = AudioPlayer();
  final _messages = <ChatMessage>[];
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();

  ModelKey _selectedModel = ModelKey.fast;
  SuggestionEvent? _pendingSuggestion;
  ConsentRequestEvent? _pendingConsent;
  bool _isStreaming = false;

  /// Non-null exactly while a `[PARLER]`-initiated turn is past its own
  /// recording/transcription phase (owned by `VoiceModeScreen`) — waiting
  /// for the assistant's text reply, then speaking it aloud. Set by
  /// [_handleConversationTranscript], advanced to `speaking` and cleared
  /// again by [_speakLastReply], which runs once [DoneEvent] fires for
  /// that turn (see [_handleEvent]).
  _VoiceReplyPhase? _voiceReplyPhase;

  /// `VoiceModeScreen`'s live view of "what's happening with the current
  /// turn" — idle/thinking/responding, *never* listening (this screen has
  /// no idea whether `VoiceModeScreen` is currently recording; that's
  /// purely local to it). Updated by [_syncTurnState] at every point where
  /// `_isStreaming`/[_voiceReplyPhase]/the last message could have changed
  /// what it should show. A `ValueNotifier` rather than a plain field read
  /// in `build()`, because `VoiceModeScreen` is a separate pushed route —
  /// it can't just "rebuild along with" this screen's own `setState`.
  final _turnStateNotifier = ValueNotifier<NemoOrbState>(NemoOrbState.idle);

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
    _audioPlayer.dispose();
    _turnStateNotifier.dispose();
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
      case ActionResultEvent(:final status, :final reason):
        // Only a refusal/failure needs its own notice — a bare "success"
        // frame would just be noise next to the assistant's own reply, and
        // arrives too early relative to it to read as confirmation anyway.
        if (status == 'blocked' || status == 'error') {
          setState(() {
            _messages.add(
              ChatMessage(
                role: ChatRole.system,
                content: (reason == null || reason.isEmpty)
                    ? 'Action refusée.'
                    : reason,
              ),
            );
          });
          _scrollToBottom();
        }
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
        if (_voiceReplyPhase == _VoiceReplyPhase.waitingReply) {
          _speakLastReply();
        }
        _syncTurnState();
    }
  }

  void _sendMessage() {
    final text = _inputController.text.trim();
    if (text.isEmpty || _isStreaming) return;
    _inputController.clear();
    _submitUserMessage(text);
  }

  /// Recomputes [_turnStateNotifier] from state that already exists for
  /// other reasons (`_isStreaming`, [_voiceReplyPhase], whether the last
  /// message is the assistant's) — called after every mutation that could
  /// change it, rather than made a `build()`-time getter, since
  /// `VoiceModeScreen` needs to react to it from an entirely separate
  /// pushed route, not just from this widget's own rebuilds.
  void _syncTurnState() {
    if (_voiceReplyPhase == _VoiceReplyPhase.speaking) {
      _turnStateNotifier.value = NemoOrbState.responding;
      return;
    }
    if (_isStreaming) {
      final last = _messages.isEmpty ? null : _messages.last;
      final hasStartedResponding = last != null && last.role == ChatRole.assistant;
      _turnStateNotifier.value =
          hasStartedResponding ? NemoOrbState.responding : NemoOrbState.thinking;
      return;
    }
    _turnStateNotifier.value = NemoOrbState.idle;
  }

  /// Pushes the full-screen voice-mode experience (see
  /// screens/voice_mode_screen.dart) — `[PARLER]`'s only job now.
  void _openVoiceMode() {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => VoiceModeScreen(
          turnState: _turnStateNotifier,
          onTranscript: _handleConversationTranscript,
        ),
      ),
    );
  }

  // VoiceModeScreen's callback: unlike [VoiceButton]'s transcript (which
  // only fills the text field for manual review/send), this sends
  // immediately, no confirmation — that's the whole point of full voice
  // conversation mode. [_voiceReplyPhase] is what tells [DoneEvent] to speak
  // the reply once it lands.
  void _handleConversationTranscript(String text) {
    if (text.isEmpty || _isStreaming) return;
    _submitUserMessage(text, voiceReply: true);
  }

  void _submitUserMessage(String text, {bool voiceReply = false}) {
    setState(() {
      _messages.add(ChatMessage(role: ChatRole.user, content: text));
      _pendingSuggestion = null;
      _pendingConsent = null;
      _isStreaming = true;
      _activeGenerationModel = _selectedModel;
      _viewingHistory = false;
      if (voiceReply) _voiceReplyPhase = _VoiceReplyPhase.waitingReply;
    });
    _wsClient.sendMessage(text, _selectedModel);
    _scrollToBottom();
    _syncTurnState();
  }

  // Synthesizes and plays the just-completed assistant reply aloud, then
  // returns the voice-mode screen to idle (ready for another tap-to-talk —
  // this does not close it; see VoiceModeScreen's doc). Runs after
  // [DoneEvent] — never mid-stream — so the full reply text is available
  // in one shot rather than needing per-token re-synthesis.
  Future<void> _speakLastReply() async {
    final last = _messages.isEmpty ? null : _messages.last;
    final text =
        last != null && last.role == ChatRole.assistant ? last.content.trim() : '';

    if (text.isEmpty) {
      setState(() => _voiceReplyPhase = null);
      _syncTurnState();
      return;
    }

    setState(() => _voiceReplyPhase = _VoiceReplyPhase.speaking);
    _syncTurnState();
    try {
      final wav = await _ttsClient.synthesize(text);
      await _audioPlayer.play(BytesSource(wav));
      await _audioPlayer.onPlayerComplete.first;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lecture vocale impossible : $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _voiceReplyPhase = null);
        _syncTurnState();
      }
    }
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
    _audioPlayer.stop();
    setState(() {
      _messages.clear();
      _pendingSuggestion = null;
      _pendingConsent = null;
      _isStreaming = false;
      _activeGenerationModel = null;
      _viewingHistory = false;
      _voiceReplyPhase = null;
    });
    _syncTurnState();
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
    _audioPlayer.stop();
    setState(() {
      _messages
        ..clear()
        ..addAll(parsed);
      _pendingSuggestion = null;
      _pendingConsent = null;
      _isStreaming = false;
      _activeGenerationModel = null;
      _viewingHistory = true;
      _voiceReplyPhase = null;
    });
    _syncTurnState();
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
          IconButton(
            icon: const Icon(Icons.shield_outlined),
            tooltip: 'Fichiers protégés',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => ProtectedFilesScreen()),
            ),
          ),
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
          consent.protected
              ? StrictConsentCard(
                  projectPath: consent.projectPath,
                  actionName: consent.actionName,
                  reason: consent.reason,
                  onDecision: _decideConsent,
                )
              : ConsentCard(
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
      onOpenVoiceMode: _openVoiceMode,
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
