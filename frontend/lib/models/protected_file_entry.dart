// Dart mirror of the JSON shapes returned by the backend's Phase 5
// protected-files endpoints (see
// `backend/src/jarvis_backend/api/protected_files.py`).

/// One entry in a directory listing from `GET /protected-files/list` — a
/// file or a subdirectory, with its current protection state.
class ProtectedFileEntry {
  ProtectedFileEntry({
    required this.path,
    required this.displayPath,
    required this.name,
    required this.isDir,
    required this.protected,
  });

  factory ProtectedFileEntry.fromJson(Map<String, dynamic> json) {
    return ProtectedFileEntry(
      path: json['path'] as String,
      displayPath: json['display_path'] as String,
      name: json['name'] as String,
      isDir: json['is_dir'] as bool,
      protected: json['protected'] as bool,
    );
  }

  final String path;
  final String displayPath;
  final String name;
  final bool isDir;

  /// Not `final`: the marking screen flips this in place on toggle rather
  /// than rebuilding the whole list from a fresh request, so the switch
  /// reflects the change immediately (see the UI requirement in Phase 5's
  /// spec: "état reflété immédiatement").
  bool protected;
}

/// One directory level, as returned by `GET /protected-files/list` — the
/// marking screen drills down by re-requesting this with a child's [path].
class ProtectedFilesDirectory {
  ProtectedFilesDirectory({
    required this.path,
    required this.displayPath,
    required this.entries,
  });

  factory ProtectedFilesDirectory.fromJson(Map<String, dynamic> json) {
    final entries = (json['entries'] as List<dynamic>)
        .map((e) => ProtectedFileEntry.fromJson(e as Map<String, dynamic>))
        .toList();
    return ProtectedFilesDirectory(
      path: json['path'] as String,
      displayPath: json['display_path'] as String,
      entries: entries,
    );
  }

  final String path;
  final String displayPath;
  final List<ProtectedFileEntry> entries;
}

/// One row from `GET /protected-files/` — a currently-marked path
/// sandbox-wide (not scoped to any one directory), for the marking screen's
/// "Fichiers protégés" side panel.
class ProtectedPathEntry {
  ProtectedPathEntry({
    required this.path,
    required this.displayPath,
    required this.parentPath,
    required this.markedAt,
  });

  factory ProtectedPathEntry.fromJson(Map<String, dynamic> json) {
    return ProtectedPathEntry(
      path: json['path'] as String,
      displayPath: json['display_path'] as String,
      parentPath: json['parent_path'] as String,
      markedAt: DateTime.parse(json['marked_at'] as String),
    );
  }

  final String path;
  final String displayPath;

  /// Absolute path of the containing directory — what the side panel
  /// passes back to the directory browser to jump straight to it.
  final String parentPath;
  final DateTime markedAt;
}

/// One row from `GET /protected-files/recent-actions` — a condensed
/// move_file/rename_file attempt, for the marking screen's "Journal récent"
/// side panel. Deliberately not the full audit row shape (see that
/// endpoint's doc): just enough to render one log line.
class AuditJournalEntry {
  AuditJournalEntry({
    required this.timestamp,
    required this.actionName,
    required this.summary,
    required this.resultStatus,
    required this.protected,
  });

  factory AuditJournalEntry.fromJson(Map<String, dynamic> json) {
    return AuditJournalEntry(
      timestamp: DateTime.parse(json['timestamp'] as String),
      actionName: json['action_name'] as String,
      summary: json['summary'] as String,
      resultStatus: json['result_status'] as String,
      protected: json['protected'] as bool,
    );
  }

  final DateTime timestamp;
  final String actionName;
  final String summary;
  final String resultStatus;
  final bool protected;
}
