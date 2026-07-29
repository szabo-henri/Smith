import 'dart:async';

import 'package:flutter/material.dart';

import '../core/memory_client.dart';
import '../models/memory_models.dart';
import '../theme/memory_theme.dart';
import '../widgets/memory/entity_list_view.dart';
import 'knowledge_graph_screen.dart';

/// Side panel for JARVIS's Phase 3 knowledge graph: trigger an extraction
/// run manually, see its result, browse the current entities. Opened from
/// [ChatScreen] as an `endDrawer` — a REST-only surface, entirely
/// independent of the chat WebSocket (see [MemoryClient]).
///
/// Runs its own dark [MemoryTheme] regardless of the app's ambient theme —
/// see that class for the "console de contrôle" rationale.
class MemoryPanel extends StatefulWidget {
  MemoryPanel({super.key, MemoryClient? client}) : client = client ?? MemoryClient();

  final MemoryClient client;

  @override
  State<MemoryPanel> createState() => _MemoryPanelState();
}

class _MemoryPanelState extends State<MemoryPanel> {
  static const _pollInterval = Duration(seconds: 2);
  static const _pollTimeout = Duration(minutes: 2);

  List<MemoryEntity> _entities = [];
  List<MemoryRelation> _relations = [];
  bool _loadingGraph = true;
  String? _graphLoadError;

  bool _isExtracting = false;
  String? _extractionStatusText;
  ExtractionRun? _lastRun;
  bool _showDetail = false;

  @override
  void initState() {
    super.initState();
    _loadGraph();
  }

  Future<void> _loadGraph() async {
    setState(() {
      _loadingGraph = true;
      _graphLoadError = null;
    });
    try {
      final entities = await widget.client.getEntities();
      final relations = await widget.client.getRelations();
      if (!mounted) return;
      setState(() {
        _entities = entities;
        _relations = relations;
        _loadingGraph = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingGraph = false;
        _graphLoadError = 'Impossible de charger la mémoire : $e';
      });
    }
  }

  Future<void> _startExtraction() async {
    if (_isExtracting) return;
    setState(() {
      _isExtracting = true;
      _extractionStatusText = 'Démarrage de l\'extraction…';
      _showDetail = false;
    });

    try {
      final runId = await widget.client.startExtraction();
      final run = await _pollUntilFinished(runId);
      if (!mounted || run == null) return;

      setState(() {
        _lastRun = run;
        _isExtracting = false;
        _extractionStatusText = null;
      });
      await _loadGraph();
      if (!mounted) return;
      _showRunResultSnackBar(run);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isExtracting = false;
        _extractionStatusText = null;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Extraction impossible : $e')));
    }
  }

  /// Polls `GET /memory/extract/{runId}` every [_pollInterval] until the
  /// run reports success/error, or [_pollTimeout] elapses. Returns null
  /// (rather than throwing) if the panel is closed/disposed mid-poll —
  /// there's nothing left to update.
  Future<ExtractionRun?> _pollUntilFinished(int runId) async {
    final deadline = DateTime.now().add(_pollTimeout);

    while (mounted) {
      final run = await widget.client.getExtractionStatus(runId);
      if (run.isFinished) return run;
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'toujours en cours après ${_pollTimeout.inMinutes} minutes, abandon du suivi',
        );
      }
      if (!mounted) return null;
      setState(() => _extractionStatusText = 'Extraction en cours…');
      await Future.delayed(_pollInterval);
    }
    return null;
  }

  void _showRunResultSnackBar(ExtractionRun run) {
    final message = run.isSuccess
        ? 'Extraction terminée : ${run.entitiesCreated} entité(s) créée(s), '
              '${run.entitiesUpdated} mise(s) à jour, ${run.relationsCreated} relation(s).'
        : 'Extraction terminée en erreur.';

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(label: 'Détail', onPressed: () => setState(() => _showDetail = true)),
      ),
    );
  }

  Future<void> _confirmAndResetMemory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: MemoryTheme.surfaceRaised,
        title: Text('Réinitialiser la mémoire ?', style: MemoryTheme.textTheme.titleMedium),
        content: Text(
          'Supprime définitivement toutes les entités, relations et l\'historique des runs '
          'd\'extraction. Cette action est irréversible.',
          style: MemoryTheme.textTheme.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: MemoryTheme.alert,
              foregroundColor: MemoryTheme.onAlert,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Confirmer la suppression'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await widget.client.resetMemory(confirm: true);
      if (!mounted) return;
      setState(() {
        _lastRun = null;
        _showDetail = false;
      });
      await _loadGraph();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Mémoire réinitialisée.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Échec du reset : $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: MemoryTheme.themeData(),
      child: Drawer(
        backgroundColor: MemoryTheme.background,
        width: 380,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Mémoire', style: MemoryTheme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  '${_entities.length} entité(s) · ${_relations.length} relation(s)',
                  style: MemoryTheme.textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                _buildGraphButton(),
                const SizedBox(height: 20),
                _buildExtractionSection(),
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Entités', style: MemoryTheme.textTheme.titleSmall),
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 18, color: MemoryTheme.textSecondary),
                      tooltip: 'Rafraîchir',
                      onPressed: _loadingGraph ? null : _loadGraph,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Expanded(child: _buildEntitiesSection()),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                _buildResetSection(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the full-screen graph canvas ([KnowledgeGraphScreen]), which
  /// loads its own copy of the entities/relations via [widget.client] —
  /// this panel's compact list stays as a quick-scan complement, not a
  /// replacement, so a node's own tap-to-detail in the canvas is optional
  /// rather than the only way to see an entity's fields.
  Widget _buildGraphButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _entities.isEmpty
            ? null
            : () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => KnowledgeGraphScreen(client: widget.client))),
        style: OutlinedButton.styleFrom(
          foregroundColor: MemoryTheme.accent,
          side: const BorderSide(color: MemoryTheme.accent),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
        icon: const Icon(Icons.hub_outlined, size: 18),
        label: const Text('Voir la toile'),
      ),
    );
  }

  Widget _buildExtractionSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _isExtracting ? null : _startExtraction,
            child: Text(_isExtracting ? 'Extraction en cours…' : 'Lancer l\'extraction'),
          ),
        ),
        if (_isExtracting) ...[
          const SizedBox(height: 10),
          const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: 6),
          Text(_extractionStatusText ?? '', style: MemoryTheme.textTheme.labelSmall),
        ],
        if (!_isExtracting && _lastRun != null) ...[
          const SizedBox(height: 10),
          Text(
            _lastRun!.isSuccess
                ? 'Dernier run : succès'
                : 'Dernier run : ${_lastRun!.status}',
            style: MemoryTheme.textTheme.bodySmall,
          ),
          TextButton(
            onPressed: () => setState(() => _showDetail = !_showDetail),
            style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
            child: Text(_showDetail ? 'Masquer le détail' : 'Voir le détail'),
          ),
          if (_showDetail)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: MemoryTheme.surface,
                border: Border.all(color: MemoryTheme.border),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                _lastRun!.summary ?? '(aucun résumé)',
                style: MemoryTheme.textTheme.bodySmall,
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildEntitiesSection() {
    if (_loadingGraph) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (_graphLoadError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          _graphLoadError!,
          style: MemoryTheme.textTheme.bodySmall?.copyWith(color: MemoryTheme.alert),
        ),
      );
    }
    return SingleChildScrollView(child: EntityListView(entities: _entities));
  }

  Widget _buildResetSection() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _confirmAndResetMemory,
        icon: const Icon(Icons.delete_outline, size: 18),
        label: const Text('Réinitialiser la mémoire'),
      ),
    );
  }
}
