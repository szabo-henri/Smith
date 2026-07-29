// Bridges JARVIS's memory graph (entities/relations from the REST API) to
// `graphview`'s `Graph`/`Node`/`Edge` types, which its force-directed
// algorithm and `GraphView` widget consume directly. Kept separate from
// `graph_models.dart` so that file can stay free of the `graphview`
// dependency.

import 'package:flutter/foundation.dart' show ValueKey;
import 'package:graphview/GraphView.dart';

import '../models/graph_models.dart';
import '../models/memory_models.dart';

/// Result of turning a flat entity/relation list into a `graphview`-ready
/// graph, plus the lookups `KnowledgeGraphScreen` needs to go from a
/// `graphview` `Node`/`Edge` back to the domain data it represents.
class EntityGraphLayout {
  EntityGraphLayout._({
    required this.graph,
    required this.nodesByEntityId,
    required this.graphNodesById,
    required this.edges,
    required this.maxDegree,
  });

  /// Computes degree from [relations] (see [GraphNode.degree]), builds the
  /// `graphview` [Graph] from [entities]/[relations], and resolves every
  /// relation to its two [GraphNode] endpoints in [edges].
  ///
  /// A relation referencing an entity id absent from [entities] (stale data
  /// mid-refresh) is skipped rather than crashing on a null lookup.
  factory EntityGraphLayout.build({
    required List<MemoryEntity> entities,
    required List<MemoryRelation> relations,
  }) {
    final degreeByEntityId = <int, int>{for (final entity in entities) entity.id: 0};
    for (final relation in relations) {
      degreeByEntityId.update(relation.fromEntityId, (d) => d + 1, ifAbsent: () => 1);
      degreeByEntityId.update(relation.toEntityId, (d) => d + 1, ifAbsent: () => 1);
    }

    final nodesByEntityId = <int, GraphNode>{
      for (final entity in entities)
        entity.id: GraphNode(entity: entity, degree: degreeByEntityId[entity.id] ?? 0),
    };

    final graph = Graph()..isTree = false;
    final graphNodesById = <int, Node>{};
    for (final entity in entities) {
      final node = Node.Id(entity.id);
      graphNodesById[entity.id] = node;
      graph.addNode(node);
    }

    final edges = <GraphEdge>[];
    for (final relation in relations) {
      final sourceGraphNode = nodesByEntityId[relation.fromEntityId];
      final destGraphNode = nodesByEntityId[relation.toEntityId];
      final sourceNode = graphNodesById[relation.fromEntityId];
      final destNode = graphNodesById[relation.toEntityId];
      if (sourceGraphNode == null || destGraphNode == null || sourceNode == null || destNode == null) {
        continue;
      }
      // Edge.key must be set explicitly: without one, Edge.hashCode falls
      // back to Object.hash(source, destination), so a second relation
      // between the same ordered entity pair (different relation_type)
      // collides with the first and Graph.addEdgeS silently drops it.
      graph.addEdgeS(Edge(sourceNode, destNode, key: ValueKey(relation.id)));
      edges.add(GraphEdge(relation: relation, source: sourceGraphNode, destination: destGraphNode));
    }

    final maxDegree = nodesByEntityId.values.fold(0, (max, n) => n.degree > max ? n.degree : max);

    return EntityGraphLayout._(
      graph: graph,
      nodesByEntityId: nodesByEntityId,
      graphNodesById: graphNodesById,
      edges: edges,
      maxDegree: maxDegree,
    );
  }

  /// The `graphview` graph — pass directly to `GraphView.builder`.
  final Graph graph;

  /// Our [GraphNode]s (entity + degree), keyed by entity id.
  final Map<int, GraphNode> nodesByEntityId;

  /// The underlying `graphview` [Node]s, keyed by entity id — the same
  /// instances referenced by [graph], mutated in place with their final
  /// position once the force-directed algorithm runs. Needed for the manual
  /// edge hit-testing `KnowledgeGraphScreen` does (`graphview` doesn't
  /// support tapping/hovering an edge natively).
  final Map<int, Node> graphNodesById;

  /// Every relation resolved to its two [GraphNode] endpoints.
  final List<GraphEdge> edges;

  /// Highest degree among all nodes — 0 for an empty or edge-less graph.
  /// Used to normalize node size/prominence to a 0..1 scale.
  final int maxDegree;
}
