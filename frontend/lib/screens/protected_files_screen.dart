import 'dart:async';

import 'package:flutter/material.dart';

import '../core/protected_files_client.dart';
import '../models/protected_file_entry.dart';
import '../theme/app_theme.dart';

/// Phase 5's file-marking view: browse the whitelisted sandbox one
/// directory at a time (see [ProtectedFilesClient.listDirectory]'s doc for
/// why it's lazy rather than a recursive dump) and flip files/folders
/// "important" on or off, with a live sandbox-wide view alongside it.
///
/// Two-column layout: the directory browser (left, ~60%) is the original
/// single-column screen unchanged in behavior; the right ~40% is two
/// stacked, independently auto-refreshing panels — every marked path
/// sandbox-wide (not just the folder currently browsed) on top, the most
/// recent move_file/rename_file attempts below. Both poll the backend on a
/// timer (see [_pollInterval]) rather than reacting to some in-app event
/// bus: this screen has no channel to the chat WebSocket where an action
/// might actually happen (a different screen, a different connection
/// entirely — see [ChatScreen]'s doc on why it stays a single
/// `StatefulWidget` with no external state management), so polling is the
/// only way to reflect a change made elsewhere without a manual reload.
///
/// Styled to match the rest of the app's "terminal engineering" language
/// (see [AppTheme]'s doc): `[DIR]`/`[FILE]`/`[ON]`/`[OFF]` text tags, a
/// clickable shell-prompt breadcrumb, and dot-leader fills connecting a
/// name to its trailing state — reused across all three lists (the
/// directory browser and both side panels) rather than introduced fresh
/// for each.
class ProtectedFilesScreen extends StatefulWidget {
  ProtectedFilesScreen({super.key, ProtectedFilesClient? client})
    : client = client ?? ProtectedFilesClient();

  final ProtectedFilesClient client;

  @override
  State<ProtectedFilesScreen> createState() => _ProtectedFilesScreenState();
}

class _ProtectedFilesScreenState extends State<ProtectedFilesScreen> {
  static const _pollInterval = Duration(seconds: 4);

  // --- Left column: directory browser state ---

  // Path arguments sent to the backend for each level visited, root first —
  // truncating to index i+1 is "jump to breadcrumb segment i". Starts at
  // "." (the sandbox root itself).
  final List<String> _pathStack = ['.'];

  // Display labels parallel to _pathStack, for the breadcrumb — the
  // backend's own display_path doesn't include the root's own name for
  // non-root paths (see actions/consent.py), so the root's label is
  // captured from the first response and every drill-down after that just
  // appends the tapped entry's bare name.
  final List<String> _labelStack = [];

  ProtectedFilesDirectory? _directory;
  bool _loading = true;
  String? _error;

  // --- Right column: sandbox-wide panels, refreshed on a timer ---

  List<ProtectedPathEntry> _protectedPaths = [];
  List<AuditJournalEntry> _journal = [];
  bool _rightColumnLoadedOnce = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _loadRightColumn();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _loadRightColumn());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final directory = await widget.client.listDirectory(path: _pathStack.last);
      if (!mounted) return;
      setState(() {
        _directory = directory;
        if (_labelStack.length < _pathStack.length) {
          _labelStack.add(directory.displayPath);
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de charger le dossier : $e';
      });
    }
  }

  /// Silent by design: a transient failure here (backend momentarily busy,
  /// blip in connectivity) shouldn't flash an error over two panels that
  /// refresh every few seconds anyway — the next poll just tries again.
  Future<void> _loadRightColumn() async {
    try {
      final results = await Future.wait([
        widget.client.getProtectedPaths(),
        widget.client.getRecentActions(),
      ]);
      if (!mounted) return;
      setState(() {
        _protectedPaths = results[0] as List<ProtectedPathEntry>;
        _journal = results[1] as List<AuditJournalEntry>;
        _rightColumnLoadedOnce = true;
      });
    } catch (_) {
      // See doc above — deliberately swallowed.
    }
  }

  void _openDirectory(ProtectedFileEntry entry) {
    setState(() {
      _pathStack.add(entry.path);
      _labelStack.add(entry.name);
    });
    _load();
  }

  void _jumpToBreadcrumb(int index) {
    if (index >= _pathStack.length - 1) return;
    setState(() {
      _pathStack.removeRange(index + 1, _pathStack.length);
      _labelStack.removeRange(index + 1, _labelStack.length);
    });
    _load();
  }

  /// The right panel's "Fichiers protégés" entries only carry the marked
  /// file's own path, not each ancestor along the way — jumping there
  /// collapses the breadcrumb to just [root, parent] rather than
  /// reconstructing the full chain, which would need the backend to hand
  /// back every intermediate directory too. A reasonable simplification:
  /// this still lands in the right folder, "Retour" from a shortcut jump
  /// just doesn't retrace the exact path that got there.
  void _jumpToProtectedEntryParent(ProtectedPathEntry entry) {
    final rootLabel = _labelStack.isNotEmpty ? _labelStack.first : '';
    final slashIndex = entry.displayPath.lastIndexOf('/');
    setState(() {
      _pathStack
        ..clear()
        ..add('.');
      _labelStack
        ..clear()
        ..add(rootLabel);
      if (slashIndex != -1) {
        _pathStack.add(entry.parentPath);
        _labelStack.add(entry.displayPath.substring(0, slashIndex));
      }
    });
    _load();
  }

  Future<void> _toggle(ProtectedFileEntry entry, bool value) async {
    final previous = entry.protected;
    setState(() => entry.protected = value);
    try {
      await widget.client.setProtected(path: entry.path, protected: value);
      _loadRightColumn(); // reflect the change in "Fichiers protégés" immediately, not on the next poll tick
    } catch (e) {
      if (!mounted) return;
      setState(() => entry.protected = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Échec de la mise à jour : $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'nemo',
                style: AppTheme.textTheme.titleMedium?.copyWith(color: AppTheme.accent),
              ),
              TextSpan(
                text: ' > fichiers_proteges',
                style: AppTheme.textTheme.titleMedium,
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 3, child: _buildLeftColumn()),
            const VerticalDivider(width: 1, color: AppTheme.border),
            Expanded(flex: 2, child: _buildRightColumn()),
          ],
        ),
      ),
    );
  }

  // --- Left column ---

  Widget _buildLeftColumn() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accent),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, style: AppTheme.textTheme.bodyMedium?.copyWith(color: AppTheme.alert)),
        ),
      );
    }

    final directory = _directory;
    if (directory == null) return const SizedBox.shrink();

    return Column(
      children: [
        _buildBreadcrumb(),
        const Divider(height: 1, color: AppTheme.border),
        Expanded(child: _buildList(directory)),
      ],
    );
  }

  /// A shell-prompt-style path bar (`nemo:~/Smith/sandbox_test $`), echoing
  /// the `henri@nemo ~ $` / `nemo >` prompts `MessageBubble` uses elsewhere
  /// — every segment but the current one is tappable and jumps straight to
  /// that ancestor, replacing a generic "back" arrow with the same "path"
  /// vocabulary the rest of the app already speaks.
  Widget _buildBreadcrumb() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Text('nemo:~', style: AppTheme.textTheme.labelSmall?.copyWith(color: AppTheme.textMuted)),
            for (var i = 0; i < _labelStack.length; i++) ...[
              Text('/', style: AppTheme.textTheme.labelSmall?.copyWith(color: AppTheme.textMuted)),
              _BreadcrumbSegment(
                label: _labelStack[i],
                isCurrent: i == _labelStack.length - 1,
                onTap: () => _jumpToBreadcrumb(i),
              ),
            ],
            Text(' \$', style: AppTheme.textTheme.labelSmall?.copyWith(color: AppTheme.textMuted)),
          ],
        ),
      ),
    );
  }

  Widget _buildList(ProtectedFilesDirectory directory) {
    if (directory.entries.isEmpty) {
      return Center(
        child: Text('# dossier vide', style: AppTheme.textTheme.bodySmall),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: directory.entries.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: AppTheme.border),
      itemBuilder: (context, index) => _EntryRow(
        entry: directory.entries[index],
        onOpen: _openDirectory,
        onToggle: _toggle,
      ),
    );
  }

  // --- Right column ---

  Widget _buildRightColumn() {
    return Column(
      children: [
        Expanded(child: _buildProtectedPanel()),
        const Divider(height: 1, color: AppTheme.border),
        Expanded(child: _buildJournalPanel()),
      ],
    );
  }

  Widget _buildProtectedPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('fichiers_proteges'),
        Expanded(
          child: !_rightColumnLoadedOnce
              ? const SizedBox.shrink()
              : _protectedPaths.isEmpty
              ? Center(
                  child: Text('# aucun fichier protégé', style: AppTheme.textTheme.bodySmall),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: _protectedPaths.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: AppTheme.border),
                  itemBuilder: (context, index) {
                    final entry = _protectedPaths[index];
                    return _ProtectedPathRow(
                      entry: entry,
                      onTap: () => _jumpToProtectedEntryParent(entry),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildJournalPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('journal_recent'),
        Expanded(
          child: !_rightColumnLoadedOnce
              ? const SizedBox.shrink()
              : _journal.isEmpty
              ? Center(
                  child: Text('# aucune activité récente', style: AppTheme.textTheme.bodySmall),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: _journal.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: AppTheme.border),
                  itemBuilder: (context, index) => _JournalRow(entry: _journal[index]),
                ),
        ),
      ],
    );
  }

  Widget _sectionHeader(String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Text(
        '# $label',
        style: AppTheme.textTheme.labelSmall?.copyWith(
          color: AppTheme.accent,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _BreadcrumbSegment extends StatelessWidget {
  const _BreadcrumbSegment({required this.label, required this.isCurrent, required this.onTap});

  final String label;
  final bool isCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = AppTheme.textTheme.labelSmall?.copyWith(
      color: isCurrent ? AppTheme.accent : AppTheme.textSecondary,
      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w400,
    );
    if (isCurrent) {
      return Text(label, style: style);
    }
    return InkWell(onTap: onTap, child: Text(label, style: style));
  }
}

/// A `.`-repeated `Text` clipped to whatever width remains — the
/// table-of-contents dot leader reused across the directory browser and
/// both side panels to visually connect a name to its trailing state
/// (toggle, date, status) instead of leaving a blank gap. A very long
/// fixed string rather than measuring available width, so it never needs
/// to know that width itself.
class _DotLeader extends StatelessWidget {
  const _DotLeader();

  @override
  Widget build(BuildContext context) {
    return Text(
      '.' * 200,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
      style: AppTheme.textTheme.bodySmall?.copyWith(color: AppTheme.border, letterSpacing: 2),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.onOpen, required this.onToggle});

  final ProtectedFileEntry entry;
  final ValueChanged<ProtectedFileEntry> onOpen;
  final void Function(ProtectedFileEntry entry, bool value) onToggle;

  @override
  Widget build(BuildContext context) {
    final tagColor = entry.protected ? AppTheme.accent : AppTheme.textMuted;

    // Only the tag/name/leader area opens a directory on tap — the toggle
    // sits outside that InkWell so tapping it flips protection without also
    // triggering a drill-down navigation.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: entry.isDir ? () => onOpen(entry) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 46,
                      child: Text(
                        entry.isDir ? '[DIR]' : '[FILE]',
                        style: AppTheme.textTheme.labelSmall?.copyWith(
                          color: tagColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        entry.isDir ? '${entry.name}/' : entry.name,
                        style: AppTheme.textTheme.bodyMedium,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(child: _DotLeader()),
                    if (entry.isDir) ...[
                      const SizedBox(width: 8),
                      Text(
                        'cd ->',
                        style: AppTheme.textTheme.labelSmall?.copyWith(
                          color: AppTheme.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _TerminalToggle(
            value: entry.protected,
            onChanged: (value) => onToggle(entry, value),
          ),
        ],
      ),
    );
  }
}

/// `[ON]`/`[OFF]` text toggle — replaces a rounded Material `Switch` with
/// the same bracketed-tag vocabulary as the `[DIR]`/`[FILE]` markers above,
/// amber when active (matching [AppTheme.accent]'s "genuinely active"
/// meaning elsewhere) and muted when not, rather than introducing a color
/// outside the app's existing anthracite + amber palette.
class _TerminalToggle extends StatelessWidget {
  const _TerminalToggle({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final color = value ? AppTheme.accent : AppTheme.textMuted;
    return InkWell(
      onTap: () => onChanged(!value),
      child: Container(
        width: 48,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(vertical: 3),
        decoration: BoxDecoration(border: Border.all(color: color)),
        child: Text(
          value ? '[ON]' : '[OFF]',
          textAlign: TextAlign.center,
          style: AppTheme.textTheme.labelSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// One row of the "Fichiers protégés" side panel — the sandbox-wide list of
/// every currently-marked path. Tapping jumps the directory browser
/// straight to its parent folder (see
/// [_ProtectedFilesScreenState._jumpToProtectedEntryParent]).
class _ProtectedPathRow extends StatelessWidget {
  const _ProtectedPathRow({required this.entry, required this.onTap});

  final ProtectedPathEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final marked = entry.markedAt.toLocal();
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            Text(
              '[ON]',
              style: AppTheme.textTheme.labelSmall?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                entry.displayPath,
                style: AppTheme.textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
              ),
            ),
            const SizedBox(width: 6),
            const Expanded(child: _DotLeader()),
            const SizedBox(width: 6),
            Text(
              '${_pad(marked.day)}/${_pad(marked.month)}',
              style: AppTheme.textTheme.labelSmall?.copyWith(color: AppTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row of the "Journal récent" side panel — a condensed
/// move_file/rename_file attempt. Status color mirrors [AppTheme.statusOk]'s
/// own documented purpose ("a status genuinely needs to read independently
/// of the accent's primary-action meaning"): green for success, red
/// ([AppTheme.alert]) for anything refused/failed, amber
/// ([AppTheme.accent]) while still pending.
class _JournalRow extends StatelessWidget {
  const _JournalRow({required this.entry});

  final AuditJournalEntry entry;

  Color get _statusColor {
    switch (entry.resultStatus) {
      case 'success':
        return AppTheme.statusOk;
      case 'error':
      case 'blocked':
      case 'denied':
        return AppTheme.alert;
      default: // awaiting_consent
        return AppTheme.accent;
    }
  }

  @override
  Widget build(BuildContext context) {
    final time = entry.timestamp.toLocal();
    final timeLabel = '${_pad(time.hour)}:${_pad(time.minute)}:${_pad(time.second)}';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(timeLabel, style: AppTheme.textTheme.labelSmall?.copyWith(color: AppTheme.textMuted)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  entry.actionName,
                  style: AppTheme.textTheme.labelSmall?.copyWith(color: AppTheme.textSecondary),
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                ),
              ),
              if (entry.protected) ...[
                const SizedBox(width: 6),
                Text(
                  '[PROTEGE]',
                  style: AppTheme.textTheme.labelSmall?.copyWith(
                    color: AppTheme.alert,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Flexible(
                child: Text(
                  entry.summary,
                  style: AppTheme.textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                ),
              ),
              const SizedBox(width: 6),
              const Expanded(child: _DotLeader()),
              const SizedBox(width: 6),
              Text(
                '[${entry.resultStatus}]',
                style: AppTheme.textTheme.labelSmall?.copyWith(
                  color: _statusColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _pad(int n) => n.toString().padLeft(2, '0');
