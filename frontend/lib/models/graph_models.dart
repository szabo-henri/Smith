// Data structures for the knowledge graph canvas (`KnowledgeGraphScreen`).
// Distinct from `memory_models.dart`: these wrap `MemoryEntity`/`MemoryRelation`
// with the extra info the canvas needs to render (degree) and resolved
// endpoints, but stay free of any `graphview` package types themselves — the
// bridge to `graphview`'s `Node`/`Edge` types lives in `graph_layout.dart`.

import 'memory_models.dart';

/// One node of the knowledge graph canvas: a [MemoryEntity] plus its
/// computed importance. Degree — how many relations reference this entity,
/// as either endpoint — is the only importance signal available (the
/// backend doesn't store one), so it's computed once per graph build in
/// `graph_layout.dart` rather than recalculated per frame.
class GraphNode {
  GraphNode({required this.entity, required this.degree});

  final MemoryEntity entity;
  final int degree;

  /// "dossier"/"fichier" entities come from filesystem actions (see
  /// `docs/ARCHITECTURE.md`'s action catalog) — structural byproducts of
  /// browsing, not durable knowledge about Henri. The canvas renders them
  /// as a visually secondary category (smaller, more desaturated) so they
  /// don't compete with real preferences/decisions/projects.
  bool get isStructural => entity.type == 'dossier' || entity.type == 'fichier';
}

/// One edge of the knowledge graph canvas, resolved to its two [GraphNode]
/// endpoints (rather than raw entity ids) so widgets can render labels/types
/// without a second lookup back into the entity list.
class GraphEdge {
  GraphEdge({required this.relation, required this.source, required this.destination});

  final MemoryRelation relation;
  final GraphNode source;
  final GraphNode destination;
}
