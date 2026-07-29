import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:graphview/GraphView.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../core/graph_layout.dart';
import '../core/memory_client.dart';
import '../models/graph_models.dart';
import '../theme/memory_theme.dart';

/// Full-screen interactive canvas for JARVIS's Phase 3 knowledge graph —
/// the visual counterpart to [MemoryPanel]'s compact entity list, reached
/// via its "Voir la toile" button. Owns its own data fetch (same pattern as
/// [MemoryPanel]: an injectable [MemoryClient] so tests can mock it)
/// rather than taking already-loaded entities/relations as constructor
/// params, so it stays a self-contained route independent of how it was
/// reached.
///
/// Node importance ("degree" — how many relations reference an entity) is
/// computed once per load in [EntityGraphLayout.build] and drives node
/// size/contrast and label density; see that class for why degree is the
/// only importance signal available.
///
/// `graphview` lays out nodes and paints edges, but doesn't support
/// tapping/hovering an *edge* natively — only nodes are real widgets, edges
/// are canvas strokes. Edge hover is hand-rolled here: a translucent
/// [Listener] overlay converts pointer position to the graph's "scene"
/// coordinate space (inverting the shared [TransformationController]'s
/// matrix, the same one driving `graphview`'s internal [InteractiveViewer])
/// and does simple point-to-segment distance hit-testing against the live
/// node positions `graphview`'s force-directed algorithm computed.
///
/// Edge *drawing* is also hand-rolled ([_ClippedEdgeRenderer]): graphview's
/// built-in renderer clips a line's destination end to the node's
/// rectangular *layout box* (92×~50, mostly empty padding around the
/// visible circle) and never clips the source end at all, so lines visibly
/// ran through/under node circles instead of stopping at their edge.
///
/// Labels are hand-rolled too ([_computeLabelPlacements]/[_buildLabelOverlay]),
/// for a related reason: a `Text` widget living inside a node's widget (a
/// child of graphview's `InteractiveViewer`-transformed content) is
/// *world-anchored* — it scales with everything else, ballooning when
/// zoomed in and shrinking below legibility when zoomed out. Labels are
/// instead drawn in a separate overlay: each visible node's world position
/// is projected through the current [TransformationController] matrix
/// (the forward counterpart of [_toScenePoint]'s inverse), then rendered
/// at a constant on-screen font size, truncated to the space actually free
/// around it, with a priority pass (most-connected first) that drops a
/// label outright rather than let it collide with one already placed.
class KnowledgeGraphScreen extends StatefulWidget {
  KnowledgeGraphScreen({super.key, MemoryClient? client}) : client = client ?? MemoryClient();

  final MemoryClient client;

  @override
  State<KnowledgeGraphScreen> createState() => _KnowledgeGraphScreenState();
}

class _KnowledgeGraphScreenState extends State<KnowledgeGraphScreen> {
  bool _loading = true;
  String? _error;
  EntityGraphLayout? _layout;

  // Both null until the first successful load, then held for the screen's
  // lifetime: the force-directed layout only converges once and must keep
  // the same Graph/Algorithm identity across rebuilds, or graphview treats
  // it as structurally changed and re-shuffles/re-runs the simulation (see
  // RenderCustomLayoutBox._needsFullRecalculation in the graphview source).
  Algorithm? _algorithm;

  late final TransformationController _transformController;
  late final GraphViewController _graphViewController;

  /// Currently-hovered edge (if any), isolated in its own [ValueNotifier]
  /// rather than triggering `setState` on the whole screen — mouse-move
  /// fires often, and `setState` here would rebuild (and re-measure)
  /// the entire `GraphView.builder` subtree on every tick for no reason.
  final ValueNotifier<_HoverInfo?> _hover = ValueNotifier(null);

  /// Entity id of the node currently under the mouse or with an open detail
  /// sheet — drives the subtle halo described in the design brief ("only on
  /// interaction, never permanently on"). Same isolation rationale as
  /// [_hover] above.
  final ValueNotifier<int?> _highlightedNodeId = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    _transformController = TransformationController();
    _graphViewController = GraphViewController(transformationController: _transformController);
    _loadGraph();
  }

  @override
  void dispose() {
    // Not disposing _transformController here: graphview's own internal
    // GraphView state unconditionally disposes whatever TransformationController
    // it's handed (see GraphViewController's transformationController param),
    // regardless of who created it. Disposing it again here double-disposes
    // the same ChangeNotifier and crashes ("used after being disposed").
    _hover.dispose();
    _highlightedNodeId.dispose();
    super.dispose();
  }

  Future<void> _loadGraph() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entities = await widget.client.getEntities();
      final relations = await widget.client.getRelations();
      if (!mounted) return;
      final layout = EntityGraphLayout.build(entities: entities, relations: relations);
      setState(() {
        _layout = layout;
        _algorithm = FruchtermanReingoldAlgorithm(
          _forceConfiguration(),
          renderer: _ClippedEdgeRenderer(radiusByNode: _radiusByNode(layout)),
        );
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de charger la mémoire : $e';
      });
    }
  }

  /// Radius (post size-formula, see [nodeDiameter]) for every `graphview`
  /// node, keyed by the same `Node` instances `layout.graph` uses — built
  /// once alongside [_algorithm] so [_ClippedEdgeRenderer] can clip edges to
  /// the *actual* rendered circle rather than the node's full layout box.
  Map<Node, double> _radiusByNode(EntityGraphLayout layout) {
    return {
      for (final entry in layout.graphNodesById.entries)
        entry.value: nodeDiameter(layout.nodesByEntityId[entry.key]!, layout.maxDegree) / 2,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: MemoryTheme.themeData(),
      child: Scaffold(
        backgroundColor: MemoryTheme.background,
        appBar: AppBar(
          title: const Text('Toile de connaissances'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Rafraîchir',
              onPressed: _loading ? null : _loadGraph,
            ),
          ],
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                style: MemoryTheme.textTheme.bodyMedium?.copyWith(color: MemoryTheme.alert),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: _loadGraph, child: const Text('Réessayer')),
            ],
          ),
        ),
      );
    }
    final layout = _layout!;
    if (layout.nodesByEntityId.isEmpty) {
      return Center(
        child: Text('Aucune entité pour le moment.', style: MemoryTheme.textTheme.bodySmall),
      );
    }
    return _buildCanvas(layout);
  }

  Widget _buildCanvas(EntityGraphLayout layout) {
    return Stack(
      // Every child here is Positioned/Positioned.fill; without `expand`,
      // a Stack with no non-positioned child sizes itself to the smallest
      // size satisfying its (loose, from Scaffold.body) incoming
      // constraints — i.e. zero — and every Positioned.fill child collapses
      // to that same zero size along with it. That's what was making the
      // canvas render nothing: GraphView measured out at Size(0, 0).
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: ColoredBox(
            // Obsidian-style canvas: near-black, distinctly darker than the
            // panel's own background so nodes/edges pop against it.
            color: _canvasBackground,
            child: GraphView.builder(
              graph: layout.graph,
              algorithm: _algorithm!,
              controller: _graphViewController,
              autoZoomToFit: true,
              paint: Paint()
                ..color = MemoryTheme.textMuted.withValues(alpha: 0.34)
                ..strokeWidth = 1.0
                ..style = PaintingStyle.stroke,
              builder: (node) => _buildNodeWidget(node, layout),
            ),
          ),
        ),
        Positioned.fill(child: _buildLabelOverlay(layout)),
        // Translucent so it never steals the pan/zoom or node-tap gestures
        // happening underneath — see the class doc for why this exists.
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerHover: (event) => _handleHover(event.localPosition, layout),
            child: const SizedBox.expand(),
          ),
        ),
        ValueListenableBuilder<_HoverInfo?>(
          valueListenable: _hover,
          builder: (context, hover, _) {
            if (hover == null) return const SizedBox.shrink();
            return Positioned(
              left: hover.screenPosition.dx + 14,
              top: hover.screenPosition.dy + 14,
              child: IgnorePointer(child: _EdgeTooltip(edge: hover.edge)),
            );
          },
        ),
        Positioned(top: 12, left: 12, child: _buildLegend(layout)),
        Positioned(
          bottom: 16,
          right: 16,
          child: FloatingActionButton(
            heroTag: 'knowledgeGraphZoomToFit',
            backgroundColor: MemoryTheme.surfaceRaised,
            foregroundColor: MemoryTheme.accent,
            tooltip: 'Vue d\'ensemble',
            onPressed: () => _graphViewController.zoomToFit(),
            child: const Icon(Icons.center_focus_strong),
          ),
        ),
      ],
    );
  }

  Widget _buildNodeWidget(Node graphNode, EntityGraphLayout layout) {
    final entityId = graphNode.key!.value as int;
    final node = layout.nodesByEntityId[entityId]!;
    return _NodeVisual(
      node: node,
      maxDegree: layout.maxDegree,
      highlightedNodeId: _highlightedNodeId,
      onTap: () => _showNodeDetail(node, layout),
    );
  }

  /// See the class doc for why labels live in their own overlay rather
  /// than inside each node's widget. `IgnorePointer`-wrapped: labels are
  /// purely informational, and must never steal a tap/hover meant for the
  /// node or edge underneath.
  Widget _buildLabelOverlay(EntityGraphLayout layout) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _transformController,
        builder: (context, _) {
          final placements = _computeLabelPlacements(layout, _transformController.value);
          return Stack(
            children: [
              for (final placement in placements)
                Positioned(
                  left: placement.rect.left,
                  top: placement.rect.top,
                  width: placement.rect.width,
                  height: placement.rect.height,
                  child: Text(
                    placement.text,
                    maxLines: placement.wrapped ? null : 1,
                    softWrap: placement.wrapped,
                    overflow: placement.wrapped ? TextOverflow.visible : TextOverflow.clip,
                    textAlign: placement.wrapped ? TextAlign.center : TextAlign.start,
                    style: _labelTextStyle.copyWith(
                      color: MemoryTheme.textPrimary.withValues(alpha: placement.alpha),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLegend(EntityGraphLayout layout) {
    final types = layout.nodesByEntityId.values.map((n) => n.entity.type).toSet().toList()..sort();
    if (types.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: MemoryTheme.surface.withValues(alpha: 0.92),
        border: Border.all(color: MemoryTheme.border),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final type in types)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: typeColor(type), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Text(type, style: MemoryTheme.textTheme.labelSmall),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _showNodeDetail(GraphNode node, EntityGraphLayout layout) {
    _highlightedNodeId.value = node.entity.id;
    final relations = layout.edges
        .where((e) => e.source.entity.id == node.entity.id || e.destination.entity.id == node.entity.id)
        .toList();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: MemoryTheme.surfaceRaised,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(12))),
      builder: (sheetContext) => Theme(
        data: MemoryTheme.themeData(),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(node.entity.name, style: MemoryTheme.textTheme.titleMedium),
                      ),
                      const SizedBox(width: 8),
                      _TypeBadge(type: node.entity.type),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(node.entity.description, style: MemoryTheme.textTheme.bodyMedium),
                  const SizedBox(height: 18),
                  Text('Relations directes (${relations.length})', style: MemoryTheme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  if (relations.isEmpty)
                    Text('Aucune relation directe.', style: MemoryTheme.textTheme.bodySmall)
                  else
                    for (final edge in relations) _RelationTile(edge: edge, focus: node),
                ],
              ),
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      if (_highlightedNodeId.value == node.entity.id) _highlightedNodeId.value = null;
    });
  }

  // --- Edge hover hit-testing -----------------------------------------
  //
  // graphview only exposes tappable/hoverable widgets for nodes; edges are
  // plain canvas strokes painted by the algorithm's EdgeRenderer. To let a
  // relation's type/description show on hover, we convert the raw pointer
  // position into the same coordinate space graphview positions nodes in
  // ("scene" space, i.e. before the InteractiveViewer's pan/zoom transform)
  // and measure distance to each edge's line segment ourselves.

  void _handleHover(Offset localPosition, EntityGraphLayout layout) {
    final scenePoint = _toScenePoint(localPosition);
    if (_isInsideAnyNode(scenePoint, layout)) {
      if (_hover.value != null) _hover.value = null;
      return;
    }
    final scale = _transformController.value.getMaxScaleOnAxis();
    final edge = _nearestEdge(scenePoint, layout, maxDistance: 10 / scale);
    if (edge == null) {
      if (_hover.value != null) _hover.value = null;
    } else {
      _hover.value = _HoverInfo(edge: edge, screenPosition: localPosition);
    }
  }

  Offset _toScenePoint(Offset local) {
    final inverse = Matrix4.inverted(_transformController.value);
    final result = inverse.transform3(Vector3(local.dx, local.dy, 0));
    return Offset(result.x, result.y);
  }

  bool _isInsideAnyNode(Offset scenePoint, EntityGraphLayout layout) {
    for (final node in layout.graphNodesById.values) {
      if ((node.position & node.size).contains(scenePoint)) return true;
    }
    return false;
  }

  GraphEdge? _nearestEdge(Offset scenePoint, EntityGraphLayout layout, {required double maxDistance}) {
    GraphEdge? closest;
    var closestDistance = double.infinity;
    for (final edge in layout.edges) {
      final sourceNode = layout.graphNodesById[edge.source.entity.id];
      final destNode = layout.graphNodesById[edge.destination.entity.id];
      if (sourceNode == null || destNode == null) continue;
      final a = sourceNode.position + Offset(sourceNode.width / 2, sourceNode.height / 2);
      final b = destNode.position + Offset(destNode.width / 2, destNode.height / 2);
      final distance = _distanceToSegment(scenePoint, a, b);
      if (distance < maxDistance && distance < closestDistance) {
        closest = edge;
        closestDistance = distance;
      }
    }
    return closest;
  }

  double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final abLengthSquared = ab.dx * ab.dx + ab.dy * ab.dy;
    if (abLengthSquared == 0) return (p - a).distance;
    var t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / abLengthSquared;
    t = t.clamp(0.0, 1.0);
    final projection = a + ab * t;
    return (p - projection).distance;
  }
}

class _HoverInfo {
  const _HoverInfo({required this.edge, required this.screenPosition});

  final GraphEdge edge;
  final Offset screenPosition;
}

/// Obsidian-style canvas background: distinctly darker than
/// [MemoryTheme.background] (the panel's own near-black) so the graph reads
/// as its own surface, and neutral enough that node/edge colors are what
/// carries the hierarchy — not the backdrop.
const _canvasBackground = Color(0xFF0E1014);

/// Force-directed layout tuning.
///
/// An earlier pass tightened this well past the package defaults
/// (`repulsionPercentage: 0.09`, `attractionRate: 0.42`, up from `0.4`/
/// `0.15`) to fix a "tiny cluster in a vast empty canvas" symptom. Measured
/// against Henri's real graph (33 entities/40 relations) across repeated
/// runs — this algorithm reshuffles its random starting positions on every
/// load, so a single run is not a reliable signal — that tightening turned
/// out to be an overcorrection: it consistently produced *overlapping*
/// circles (measured minimum circle-separation ratio as low as 0.25, i.e.
/// nodes rendered on top of each other) and pushed the zoom-to-fit baseline
/// scale above 1.6–2.3× at common viewport sizes. That inflated baseline
/// is what made further pinch/scroll zoom feel like it "exploded" — the
/// per-frame scaling itself was never wrong (there is no separate
/// zoom-dependent radius calculation anywhere in this file; `nodeDiameter`
/// only depends on degree, and `InteractiveViewer`'s transform matrix is
/// the only thing that scales it on screen), the *starting point* for that
/// scaling was just already zoomed in past what "camera zoom" should feel
/// like from a true overview.
///
/// These values are close to the package defaults, just with 3× the
/// iterations for more consistent convergence (measured across 7+ runs:
/// zero overlapping circles, 20–55 edge crossings out of 780 possible
/// pairs, zoom-to-fit baseline scale consistently 0.5–0.9× — i.e. a
/// legible overview that leaves real headroom before manual zoom reaches
/// graphview's hardcoded 10× ceiling).
FruchtermanReingoldConfiguration _forceConfiguration() {
  return FruchtermanReingoldConfiguration(
    iterations: 300,
    repulsionPercentage: 0.4,
    repulsionRate: 0.2,
    attractionRate: 0.15,
  );
}

/// Diameter (px, before zoom scaling) for a node, given its degree
/// prominence (0..1, relative to [maxDegree]). Structural entities
/// ([GraphNode.isStructural]) get their own, systematically smaller range —
/// per the design brief, their size must never rival a real
/// preference/decision/project regardless of how many filesystem relations
/// happen to reference them.
double nodeDiameter(GraphNode node, int maxDegree) {
  final prominence = maxDegree == 0 ? 0.0 : node.degree / maxDegree;
  final minD = node.isStructural ? _structuralMinDiameter : _minDiameter;
  final maxD = node.isStructural ? _structuralMaxDiameter : _maxDiameter;
  return minD + (maxD - minD) * prominence;
}

const double _minDiameter = 8;
const double _maxDiameter = 22;
const double _structuralMinDiameter = 5;
const double _structuralMaxDiameter = 10;

/// Fixed layout-box size every node widget reports to graphview, regardless
/// of its actual circle diameter — see [_NodeVisual]'s doc for why this
/// must stay constant. Both [_ClippedEdgeRenderer] and
/// [_computeLabelPlacements] rely on [_boxWidth] to find each node's true
/// circle center (horizontally centered, vertically flush with the top of
/// the box) — labels no longer live inside this box (see the class doc),
/// so its height only needs to fit the largest possible circle.
const double _boxWidth = 42;
const double _boxHeight = _maxDiameter;

/// Returns the circle center in *scene* (world) coordinates for a node
/// whose graphview layout-box top-left is at [position] and whose visible
/// circle has the given [radius] — shared by [_ClippedEdgeRenderer] and
/// [_computeLabelPlacements] so the two never drift apart.
Offset _circleSceneCenter(Offset position, double radius) =>
    Offset(position.dx + _boxWidth / 2, position.dy + radius);

/// Draws edges as a subtle organic curve — Obsidian's graph view visually
/// bows connecting lines rather than drawing them arrow-straight — clipped
/// to stop exactly at each endpoint's *visible circle*, not graphview's
/// full (mostly empty) node layout box. graphview's own `ArrowEdgeRenderer`
/// clips only the destination end, against the node's rectangular layout
/// box, and never clips the source end at all — both nodes must resolve
/// their own true center, which requires knowing each node's actual circle
/// radius (a value graphview itself has no notion of, since it only ever
/// sees the outer box for layout purposes).
class _ClippedEdgeRenderer extends EdgeRenderer {
  _ClippedEdgeRenderer({required this.radiusByNode});

  final Map<Node, double> radiusByNode;

  Offset _circleCenter(Node node) {
    final radius = radiusByNode[node] ?? (node.height * 0.5);
    return _circleSceneCenter(getNodePosition(node), radius);
  }

  @override
  void renderEdge(Canvas canvas, Edge edge, Paint paint) {
    final source = edge.source;
    final destination = edge.destination;
    if (source == destination) return; // no self-relations in this data model

    final sourceRadius = radiusByNode[source] ?? 0;
    final destRadius = radiusByNode[destination] ?? 0;
    final sourceCenter = _circleCenter(source);
    final destCenter = _circleCenter(destination);

    final delta = destCenter - sourceCenter;
    final distance = delta.distance;
    if (distance <= sourceRadius + destRadius + 1) return; // circles touch/overlap — nothing to draw

    final direction = delta / distance;
    final start = sourceCenter + direction * sourceRadius;
    final end = destCenter - direction * destRadius;

    final mid = Offset.lerp(start, end, 0.5)!;
    final perpendicular = Offset(-direction.dy, direction.dx);
    // Bow amount is a small, capped fraction of the segment's own length —
    // short edges between neighbors barely curve, long edges across the
    // graph get a visible but still restrained arc.
    final bow = (distance * 0.08).clamp(0.0, 20.0);
    final control = mid + perpendicular * bow;

    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    canvas.drawPath(path, paint..style = PaintingStyle.stroke);
  }
}

/// A degree-scaled circle — see [nodeDiameter]. The outer [SizedBox] is a
/// fixed size regardless of the circle's actual diameter so graphview's
/// measured `node.size` never changes between rebuilds (a changing size
/// would visibly jitter connected edges, whose endpoints are derived from
/// it). The name label is deliberately *not* part of this widget — see the
/// class doc for why it's rendered in a separate screen-anchored overlay
/// instead.
class _NodeVisual extends StatelessWidget {
  const _NodeVisual({
    required this.node,
    required this.maxDegree,
    required this.highlightedNodeId,
    required this.onTap,
  });

  final GraphNode node;
  final int maxDegree;
  final ValueNotifier<int?> highlightedNodeId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final prominence = maxDegree == 0 ? 0.0 : node.degree / maxDegree;
    final diameter = nodeDiameter(node, maxDegree);
    final color = typeColor(node.entity.type);
    // Structural entities stay visibly muted even at high prominence —
    // they're a secondary category, never meant to compete visually with
    // real knowledge regardless of how connected they happen to be.
    final intensity = node.isStructural ? 0.3 + 0.25 * prominence : 0.42 + 0.58 * prominence;

    return MouseRegion(
      onEnter: (_) => highlightedNodeId.value = node.entity.id,
      onExit: (_) {
        if (highlightedNodeId.value == node.entity.id) highlightedNodeId.value = null;
      },
      child: GestureDetector(
        key: ValueKey('graph-node-${node.entity.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: _boxWidth,
          height: _boxHeight,
          child: Align(
            alignment: Alignment.topCenter,
            child: ValueListenableBuilder<int?>(
              valueListenable: highlightedNodeId,
              builder: (context, highlightedId, _) {
                final highlighted = highlightedId == node.entity.id;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  width: diameter,
                  height: diameter,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withValues(alpha: 0.14 + 0.16 * intensity),
                    border: Border.all(color: color.withValues(alpha: intensity), width: 1.4),
                    boxShadow: highlighted
                        ? [
                            BoxShadow(
                              color: color.withValues(alpha: 0.55),
                              blurRadius: diameter * 0.6,
                              spreadRadius: diameter * 0.12,
                            ),
                          ]
                        : const [],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Minimum degree-prominence (0..1) required for a node's label to show at
/// a given zoom [scale]. Zooming in progressively reveals more labels;
/// fully zoomed out shows only the most-connected entities, to keep the
/// overview legible as the graph grows past the initial ~25 entities.
double _labelThreshold(double scale) {
  if (scale >= 2.2) return 0.0;
  if (scale >= 1.3) return 0.2;
  if (scale >= 0.75) return 0.45;
  return 0.7;
}

/// One label's resolved screen-space placement — see
/// [_computeLabelPlacements].
class _LabelPlacement {
  const _LabelPlacement({
    required this.rect,
    required this.text,
    required this.alpha,
    required this.wrapped,
  });

  final Rect rect;
  final String text;
  final double alpha;

  /// True once zoomed in past [_wrapModeMinScale]: [text] is the *full*,
  /// untruncated name and should be rendered multi-line/centered rather
  /// than single-line/clipped — see [_computeLabelPlacements].
  final bool wrapped;
}

const TextStyle _labelTextStyle = TextStyle(fontSize: 11, fontWeight: FontWeight.w500, letterSpacing: 0.2);
const double _labelGap = 3;
const double _labelMinWidth = 30;
const double _labelMaxWidth = 104;

/// Zoom scale at which a shown label switches from single-line ellipsis
/// truncation to the full name, wrapped across multiple lines. Below this,
/// the compact overview behavior is unchanged. Chosen so it kicks in once
/// the node circle itself has grown enough on screen to plausibly anchor
/// 2-3 lines of text near it — see [_forceConfiguration]'s doc for why the
/// zoom-to-fit baseline now sits well under 1.0, making a fixed absolute
/// threshold like this meaningful rather than already exceeded at rest.
const double _wrapModeMinScale = 1.6;

/// Max width for a *wrapped* label (more generous than [_labelMaxWidth]:
/// at this zoom level nodes have more on-screen breathing room, and the
/// point is to show the full name, not fit it into the tightest box).
const double _wrapMaxWidth = 132;

/// Resolves which nodes get a visible label under the current transform,
/// and at what text/screen rect — the screen-anchored counterpart to
/// [_NodeVisual]'s world-anchored circle. Several things happen together
/// here, most-connected node first:
///
/// 1. **Constant size**: text is measured/drawn at [_labelTextStyle]
///    regardless of zoom, never the "exploding"/shrinking text that comes
///    from a Text widget living inside graphview's transformed content.
/// 2. **Truncate below [_wrapModeMinScale], wrap above it**: zoomed out,
///    a label's available width shrinks toward its nearest already-placed
///    neighbor (down to [_labelMinWidth]) and truncates with an ellipsis —
///    the compact overview behavior. Zoomed in past the threshold, the
///    full name is shown instead, wrapped across lines within
///    [_wrapMaxWidth] rather than continuing to truncate what is by then
///    plenty of on-screen room to read in full.
/// 3. **Overlap avoidance**: if a label's resolved rect still overlaps an
///    already-placed one, it's dropped outright — higher-degree nodes get
///    priority since they're processed first.
List<_LabelPlacement> _computeLabelPlacements(EntityGraphLayout layout, Matrix4 matrix) {
  final scale = matrix.getMaxScaleOnAxis();
  final threshold = _labelThreshold(scale);
  final wrapMode = scale >= _wrapModeMinScale;

  final candidates = <GraphNode>[
    for (final node in layout.nodesByEntityId.values)
      if ((layout.maxDegree == 0 ? 0.0 : node.degree / layout.maxDegree) >= threshold) node,
  ]..sort((a, b) {
      final byDegree = b.degree.compareTo(a.degree);
      return byDegree != 0 ? byDegree : a.entity.id.compareTo(b.entity.id);
    });

  final placements = <_LabelPlacement>[];
  final placedCenters = <Offset>[];

  for (final node in candidates) {
    final graphNode = layout.graphNodesById[node.entity.id];
    if (graphNode == null) continue;

    final radius = nodeDiameter(node, layout.maxDegree) / 2;
    final sceneCenter = _circleSceneCenter(graphNode.position, radius);
    final screenCenter = _project(matrix, sceneCenter);
    final screenRadius = radius * scale;

    String display;
    TextPainter painter;
    double rectWidth;
    if (wrapMode) {
      display = node.entity.name;
      painter = TextPainter(
        text: TextSpan(text: display, style: _labelTextStyle),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: _wrapMaxWidth);
      rectWidth = _wrapMaxWidth;
    } else {
      var budget = _labelMaxWidth;
      for (final otherCenter in placedCenters) {
        final distance = (otherCenter - screenCenter).distance;
        if (distance < budget * 1.4) {
          budget = math.min(budget, math.max(_labelMinWidth, distance * 0.8));
        }
      }
      display = _truncateToWidth(node.entity.name, budget);
      painter = TextPainter(
        text: TextSpan(text: display, style: _labelTextStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      rectWidth = painter.width;
    }

    final prominence = layout.maxDegree == 0 ? 0.0 : node.degree / layout.maxDegree;
    final intensity = node.isStructural ? 0.3 + 0.25 * prominence : 0.42 + 0.58 * prominence;

    final rect = Rect.fromLTWH(
      screenCenter.dx - rectWidth / 2,
      screenCenter.dy + screenRadius + _labelGap,
      rectWidth,
      painter.height,
    );

    if (placements.any((p) => p.rect.overlaps(rect))) continue;

    placements.add(
      _LabelPlacement(rect: rect, text: display, alpha: 0.5 + 0.5 * intensity, wrapped: wrapMode),
    );
    placedCenters.add(screenCenter);
  }

  return placements;
}

Offset _project(Matrix4 matrix, Offset scenePoint) {
  final result = matrix.transform3(Vector3(scenePoint.dx, scenePoint.dy, 0));
  return Offset(result.x, result.y);
}

/// Longest prefix of [text] (plus an ellipsis) whose [_labelTextStyle]
/// rendering fits within [maxWidth], found via binary search over prefix
/// length — cheap enough to run for every visible label on every
/// pan/zoom tick (a few `TextPainter.layout()` calls per label, not per
/// frame of an animation).
String _truncateToWidth(String text, double maxWidth) {
  final full = TextPainter(
    text: TextSpan(text: text, style: _labelTextStyle),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  if (full.width <= maxWidth) return text;

  var lo = 0;
  var hi = text.length;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    final candidate = '${text.substring(0, mid)}…';
    final painter = TextPainter(
      text: TextSpan(text: candidate, style: _labelTextStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    if (painter.width <= maxWidth) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo <= 0 ? '…' : '${text.substring(0, lo)}…';
}

/// Obsidian-style qualitative palette: one distinct, desaturated hue per
/// known entity type, spread evenly around the color wheel (~35° apart) at
/// a consistent moderate saturation/lightness so every type reads as part
/// of the same sober family — never saturated/neon, never indistinguishable
/// from its neighbors (the previous palette collapsed personne/projet/
/// préférence/concept/aspect into near-identical blue-grays). Deliberately
/// clear of [MemoryTheme.accent] (gold, ~40° hue) and [MemoryTheme.alert]
/// (red, ~4° hue) so this purely-descriptive encoding is never mistaken for
/// either of those meaningful colors.
///
/// `type` is an open string on the backend (see `memory_models.dart`), so a
/// type outside this curated map still gets a *stable* color via hashing
/// into the same palette, rather than a special/fallback look.
const Map<String, Color> _namedTypeColors = {
  'outil': Color(0xFFBDBD5F),
  'décision': Color(0xFF86BD5F),
  'projet': Color(0xFF5FBD71),
  'concept': Color(0xFF5FBDA9),
  'aspect': Color(0xFF5F9ABD),
  'étape': Color(0xFF5F62BD),
  'préférence': Color(0xFF945FBD),
  'personne': Color(0xFFBD5FAF),
  'autre': Color(0xFFBD5F77),
};

const List<Color> _hashFallbackPalette = <Color>[
  Color(0xFFBDBD5F),
  Color(0xFF86BD5F),
  Color(0xFF5FBD71),
  Color(0xFF5FBDA9),
  Color(0xFF5F9ABD),
  Color(0xFF5F62BD),
  Color(0xFF945FBD),
  Color(0xFFBD5FAF),
  Color(0xFFBD5F77),
];

/// Flat, heavily desaturated gray for "dossier"/"fichier" — deliberately
/// outside the hue-wheel family above so structural entities read as a
/// visually distinct, secondary category rather than competing for
/// attention with real knowledge (see [GraphNode.isStructural]).
const Color structuralColor = Color(0xFF697181);

Color typeColor(String type) {
  if (type == 'dossier' || type == 'fichier') return structuralColor;
  final named = _namedTypeColors[type];
  if (named != null) return named;
  return _hashFallbackPalette[type.hashCode.abs() % _hashFallbackPalette.length];
}

class _TypeBadge extends StatelessWidget {
  const _TypeBadge({required this.type});

  final String type;

  @override
  Widget build(BuildContext context) {
    final color = typeColor(type);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(type, style: MemoryTheme.textTheme.labelSmall?.copyWith(fontFamily: 'monospace')),
    );
  }
}

class _RelationTile extends StatelessWidget {
  const _RelationTile({required this.edge, required this.focus});

  final GraphEdge edge;
  final GraphNode focus;

  @override
  Widget build(BuildContext context) {
    final outgoing = edge.source.entity.id == focus.entity.id;
    final other = outgoing ? edge.destination : edge.source;
    final description = edge.relation.description;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(outgoing ? Icons.arrow_forward : Icons.arrow_back, size: 14, color: MemoryTheme.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${edge.relation.relationType} · ${other.entity.name}',
                  style: MemoryTheme.textTheme.bodySmall,
                ),
                if (description != null && description.isNotEmpty)
                  Text(description, style: MemoryTheme.textTheme.labelSmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EdgeTooltip extends StatelessWidget {
  const _EdgeTooltip({required this.edge});

  final GraphEdge edge;

  @override
  Widget build(BuildContext context) {
    final description = edge.relation.description;
    return Container(
      constraints: const BoxConstraints(maxWidth: 240),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: MemoryTheme.surfaceRaised,
        border: Border.all(color: MemoryTheme.border),
        borderRadius: BorderRadius.circular(4),
        boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(edge.relation.relationType, style: MemoryTheme.textTheme.titleSmall),
          if (description != null && description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(description, style: MemoryTheme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}
