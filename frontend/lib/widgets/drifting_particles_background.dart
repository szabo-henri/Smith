import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'nemo_sphere.dart';

/// A sparse field of independently drifting particles filling whatever
/// space it's given — the ambient backdrop behind [VoiceModeScreen]'s
/// mascot. Replaces an earlier fixed/twinkling starfield: this reads as a
/// slow-moving haze of matter rather than a night sky, and — unlike that
/// version — its color follows [state], the same [NemoOrbState] the sphere
/// itself is displaying, via the shared [OrbColorAnimator] (built on
/// [orbStateColor], the mascot's own palette, not a color invented here).
/// Deliberately a separate widget from `NemoSphere`: this has nothing to do
/// with its own particle system, it's an independent background layer that
/// happens to borrow the sphere's current color. Replaces an earlier static
/// halo of a few fixed gray dots just outside the sphere's own edge — cut
/// in favor of this single, animated, color-matched particle layer instead
/// of two separate un-animated/animated decorations.
///
/// Each particle has its own fixed drift velocity (direction and, within a
/// very narrow band, speed) and just moves in a straight line forever —
/// no attraction toward the sphere, no shared pattern. Positions are
/// stored as *fractions* of the available size (not fixed pixels) so the
/// field reprojects correctly regardless of the window's current
/// dimensions, and a particle's position at any moment is computed
/// directly from its start position, its velocity, and elapsed time (then
/// wrapped into `[0, 1)`) rather than by mutating stored state every frame
/// — cheap, and it makes a particle crossing an edge and reappearing on
/// the opposite side (wrap-around) fall out of a plain modulo instead of
/// needing explicit reset logic.
///
/// Placement isn't independent-random across the whole field: particles
/// are generated around a handful of loose cluster centers (see
/// [_clusterCount]), each cluster scattering its members with a
/// center-biased radius — the same kind of clumps-and-gaps look
/// [StarfieldBackground]'s old jittered-grid approach deliberately
/// avoided (an even sky), except here unevenness is exactly the brief:
/// "des amas et des zones vides" reading as organic drift rather than a
/// mechanically uniform scatter. Because a particle's own drift direction
/// is independent of which cluster it was born in, clusters themselves
/// dissolve over time rather than staying visually intact — which is fine,
/// since nothing here promises clusters persist, only that the *initial*
/// distribution isn't a uniform grid.
class DriftingParticlesBackground extends StatefulWidget {
  const DriftingParticlesBackground({super.key, required this.state});

  /// Mirrors whatever [NemoOrbState] the sphere is currently showing, so
  /// this background's color always matches it. A state change fades in via
  /// the same shared [OrbColorAnimator] the sphere itself uses, rather than
  /// snapping instantly, so the two layers visibly transition together.
  final NemoOrbState state;

  @override
  State<DriftingParticlesBackground> createState() => _DriftingParticlesBackgroundState();
}

class _DriftParticle {
  const _DriftParticle(this.fx0, this.fy0, this.vx, this.vy, this.radius, this.alpha);

  final double fx0;
  final double fy0;

  /// Fractions of the field's own size crossed per second — small enough
  /// that a full traverse of the screen takes several minutes, for a
  /// "floating", barely-moving effect rather than anything that reads as
  /// motion at a glance.
  final double vx;
  final double vy;

  final double radius;
  final double alpha;
}

// A handful of loose clusters, not a uniform scatter — see the class doc.
// Kept low so the whole field stays light: a couple dozen widely-scattered
// clumps rather than an evenly-populated backdrop that would compete with
// the sphere for attention.
const _clusterCount = 10;
const _particleCount = 60;

// Fraction of the field's diagonal a cluster's particles scatter across;
// `_clusterSpreadBias` (> 1) biases that scatter toward the cluster's own
// center, the same center-bias technique used for the mascot's own radial
// particle placement — most members land close to the center, a few reach
// further out, rather than a hard-edged uniform disc.
const _clusterSpread = 0.14;
const _clusterSpreadBias = 1.6;

const _speedMin = 0.0025;
const _speedMax = 0.009;
const _radiusMin = 1.0;
const _radiusMax = 2.2;

// A first pass at 0.04-0.11 sat far enough under the perception threshold
// to read as not rendering at all (confirmed by diffing a rendered
// screenshot against its own background: an 8%-per-channel difference,
// invisible in practice). A second pass at 0.16-0.32 — [StarfieldBackground]
// 's own dimmest tier — rendered, but still read as "barely there" rather
// than legible without effort. This range sits clearly above that: still a
// hard ceiling well under the sphere's own brightness (the mascot's dimmest
// band alone is `_bandBrightness[0] = 0.16` applied to *thousands* of
// overlapping particles, versus a handful of these fully isolated dots —
// there's no risk of these competing with it even at this alpha), but high
// enough to read as distinct dots rather than a background tint.
const _alphaMin = 0.30;
const _alphaMax = 0.55;

double _wrap01(double v) => v - v.floor();

List<_DriftParticle> _generateParticles() {
  final random = math.Random(5);
  final clusters = List.generate(
    _clusterCount,
    (_) => (fx: random.nextDouble(), fy: random.nextDouble()),
  );
  return List.generate(_particleCount, (_) {
    final cluster = clusters[random.nextInt(clusters.length)];
    final angle = random.nextDouble() * 2 * math.pi;
    final bias = math.pow(random.nextDouble(), _clusterSpreadBias).toDouble();
    final dist = bias * _clusterSpread;
    final moveAngle = random.nextDouble() * 2 * math.pi;
    final speed = _speedMin + random.nextDouble() * (_speedMax - _speedMin);
    return _DriftParticle(
      _wrap01(cluster.fx + math.cos(angle) * dist),
      _wrap01(cluster.fy + math.sin(angle) * dist),
      math.cos(moveAngle) * speed,
      math.sin(moveAngle) * speed,
      _radiusMin + random.nextDouble() * (_radiusMax - _radiusMin),
      _alphaMin + random.nextDouble() * (_alphaMax - _alphaMin),
    );
  });
}

final List<_DriftParticle> _particles = _generateParticles();

class _DriftingParticlesBackgroundState extends State<DriftingParticlesBackground>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final OrbColorAnimator _colorAnimator;
  Duration _lastTick = Duration.zero;
  double _time = 0;

  @override
  void initState() {
    super.initState();
    _colorAnimator = OrbColorAnimator(widget.state);
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant DriftingParticlesBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _colorAnimator.updateState(widget.state);
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    setState(() {
      _time += dt;
      _colorAnimator.advance(dt);
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DriftingParticlesPainter(time: _time, color: _colorAnimator.color),
    );
  }
}

class _DriftingParticlesPainter extends CustomPainter {
  const _DriftingParticlesPainter({required this.time, required this.color});

  final double time;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final particle in _particles) {
      final fx = _wrap01(particle.fx0 + particle.vx * time);
      final fy = _wrap01(particle.fy0 + particle.vy * time);
      paint.color = color.withValues(alpha: particle.alpha);
      canvas.drawCircle(
        Offset(fx * size.width, fy * size.height),
        particle.radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DriftingParticlesPainter oldDelegate) =>
      oldDelegate.time != time || oldDelegate.color != color;
}
