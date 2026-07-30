import 'dart:math' as math;
import 'dart:ui' as ui show Gradient;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// A dedicated, saturated palette for the mascot — deliberately *not*
/// AppTheme's colors. AppTheme's palette is muted by design (see its own
/// class doc — "the single accent", "never decorative", restrained
/// throughout) for buttons/text elsewhere in the app; a glowing particle
/// sphere needs vivid, high-saturation color to read as alive/energetic,
/// which a deliberately-muted system palette structurally can't provide no
/// matter how the contour/blur is tuned — confirmed by trying exactly that
/// first and having it come back looking dull/grey regardless.
const _idleColor = Color(0xFF22E8E0);
const _listeningColor = Color(0xFFFF3B4E);
const _thinkingColor = Color(0xFFFFB020);
const _respondingColor = Color(0xFF00E676);

/// What the mascot is reflecting right now. A pure set of visual modes —
/// computed elsewhere (`ChatScreen`'s turn-state notifier, combined with
/// `VoiceModeScreen`'s own local recording flag) from state that already
/// exists for other reasons. This enum itself carries no app logic.
enum NemoOrbState { idle, listening, thinking, responding }

/// The mascot's own per-state color, exposed so other widgets that want to
/// visually echo the sphere's current state — e.g. `DriftingParticlesBackground`
/// behind it in `VoiceModeScreen` — read from the same single palette
/// instead of guessing/duplicating these values.
Color orbStateColor(NemoOrbState state) => switch (state) {
      NemoOrbState.idle => _idleColor,
      NemoOrbState.listening => _listeningColor,
      NemoOrbState.thinking => _thinkingColor,
      NemoOrbState.responding => _respondingColor,
    };

/// Smoothly animates between successive [NemoOrbState] colors, instead of
/// snapping instantly — shared by `NemoSphere` and
/// `DriftingParticlesBackground` so a state change reads as one coordinated
/// fade across every layer (membrane, nucleus, and the drifting background
/// particles) rather than each layer snapping or fading on its own
/// schedule. Deliberately not an `AnimationController`: both owners already
/// drive their own raw per-frame `Ticker` for their own animation
/// (rotation/pulse, drift), so this rides that same per-frame `dt` via
/// [advance] rather than running a second, independent animation clock
/// alongside it.
class OrbColorAnimator {
  OrbColorAnimator(NemoOrbState initial)
      : _fromColor = orbStateColor(initial),
        _toColor = orbStateColor(initial),
        _state = initial,
        _elapsedSeconds = _durationSeconds;

  // Long enough to read as a deliberate, elegant fade rather than a quick
  // flash (the 800-1200ms range a fast state flip like idle->listening
  // should still feel composed in), short enough not to visibly lag behind
  // fast state churn like rapid tap-to-talk cycles. Ease-in-out rather than
  // linear so the fade eases into and out of motion instead of moving at a
  // constant, mechanical rate.
  static const _durationSeconds = 1.0;
  static const _curve = Curves.easeInOut;

  NemoOrbState _state;
  Color _fromColor;
  Color _toColor;
  double _elapsedSeconds;

  /// Call whenever the owner's target [NemoOrbState] may have changed — a
  /// no-op if it hasn't. Restarting mid-fade (a state change arriving
  /// before the previous fade finished) begins the new fade from whatever
  /// color is *currently* on screen (via [color]), not from the old fade's
  /// target, so back-to-back state changes never jump backward first.
  void updateState(NemoOrbState state) {
    if (state == _state) return;
    _fromColor = color;
    _toColor = orbStateColor(state);
    _state = state;
    _elapsedSeconds = 0;
  }

  /// Advances the fade by `dt` real seconds; a no-op once it's finished.
  void advance(double dt) {
    if (_elapsedSeconds >= _durationSeconds) return;
    _elapsedSeconds = math.min(_durationSeconds, _elapsedSeconds + dt);
  }

  /// The current interpolated color — settles exactly on [orbStateColor]
  /// of the most recent [updateState] call once the fade completes.
  Color get color {
    final t = (_elapsedSeconds / _durationSeconds).clamp(0.0, 1.0);
    return Color.lerp(_fromColor, _toColor, _curve.transform(t))!;
  }
}

/// The "Nemo" mascot: a particle sphere modeled after a biological cell —
/// three clearly distinct zones (nucleus / cytoplasm / membrane), rather
/// than a single population with a brightness gradient. Lives full-size in
/// [VoiceModeScreen]; there's no small header version (a smaller
/// ring-based predecessor was judged to not give the mascot enough
/// presence).
///
/// Earlier iterations built the nucleus and membrane out of crossing
/// spiral-strand curves (each particle's position on its curve sampled
/// independently, radius drawn from a per-particle random spread). That
/// produced a *particle cloud* — organized enough not to look like pure
/// noise, but not organized enough to read as anything with real
/// structure: the membrane's silhouette landed as a near-perfect circle
/// (only a thin radius spread away from a fixed value), and up close the
/// texture looked like scattered dots rather than anything with grain or
/// direction.
///
/// This version replaces that with **contour-following fiber curves**
/// traced over a shared noise field (see [_FractalNoise]): starting from
/// many seed points, [_traceContour] repeatedly steps perpendicular to the
/// field's local gradient — the same construction used to draw elevation
/// contour lines on a topographic map — so each traced curve follows a
/// genuine level line of the terrain instead of an arbitrary parametric
/// spiral. The *same* height sample that shapes a curve's path also
/// perturbs its radius (see [_generateMembraneFibers] /
/// [_generateNucleusFibers]), so the silhouette's bumps and the fiber
/// texture are the same underlying structure viewed two ways, not two
/// independent effects layered on top of each other:
/// - **nucleus**: many short fiber curves at varying (mostly compact)
///   radii within `[0, _nucleusRadiusMax]` — a dense, veined little
///   cluster, not a single hollow shell;
/// - **cytoplasm**: a genuinely sparse scatter (see [_cytoplasmCount]) —
///   deliberately not built from fibers at all, since at this low a count
///   a woven pattern wouldn't read anyway, and the zone's whole job is to
///   look "mostly empty";
/// - **membrane**: long fiber curves confined to one crumpled surface
///   around [_membraneRadiusBase] — the silhouette is *that surface's own
///   irregular boundary*, not a circle with fine noise on top.
///
/// Every particle is still drawn once, sharp, no blur/glow pass —
/// `MaskFilter.blur` fuses nearby particles into a smear, which is exactly
/// what a dense zone must *not* do if individual particles are supposed to
/// stay legible.
///
/// **Depth without blur**: since every particle is drawn sharp, "volume"
/// has to come from size and brightness alone, driven by how far toward
/// or away from the viewer a particle currently is. Each frame, alongside
/// the existing rotation, every particle's rotated depth coordinate is
/// computed and quantized into one of [_depthBins] bins; particles nearer
/// the viewer render a bit bigger and brighter, particles on the far side
/// a bit smaller and dimmer. This can't be precomputed like the rest of a
/// particle's static attributes (depth changes as the sphere rotates), but
/// it's a single extra multiply-add per particle per frame — negligible
/// next to the rotation math already happening there. Batched rendering
/// still holds: particles are bucketed by `(layer, depthBin)` — a few
/// dozen buckets, not one draw call per particle — so draw-call count
/// stays trivial regardless of how dense any zone gets.
///
/// **Twinkle**: a further, independent brightness shimmer on top of all
/// of the above — see [_twinkleGroupCount]'s doc for the mechanism. The
/// point is to avoid reading as one object breathing in and out as a
/// whole (which is what a single shared pulse alone gives): a
/// handful of fixed groups, each with its own random phase *and* rate,
/// means individual particles brighten and dim out of sync with each
/// other and never resettle into a shared beat, closer to a living
/// texture than a single pulsing shape. Strongest on the nucleus, a
/// light touch on the membrane, off on the cytoplasm.
///
/// Each [NemoOrbState] gets its own dedicated color (see the palette above
/// — deliberately not AppTheme's) and its own rotation speed / pulse, so
/// the four states read as distinct at a glance rather than just recolored:
/// - [NemoOrbState.idle]: slow rotation, slow gentle breathing.
/// - [NemoOrbState.listening]: breathing driven additionally by
///   [amplitude] (see VoiceRecorder.amplitudeStream) — visibly reacts to
///   how loud you're actually speaking.
/// - [NemoOrbState.thinking]: markedly faster rotation and no breathing —
///   spin alone carries this state's motion, on purpose, so it doesn't
///   read as "loud" the way a pulse would.
/// - [NemoOrbState.responding]: quicker, more energetic breathing than
///   idle, moderate rotation.
///
/// Rotation and breathing are driven by *accumulated* angle/phase
/// (advanced each frame by that state's speed), not by recomputing an
/// angle from absolute elapsed time — the latter would jump discontinuously
/// every time the state (and so the speed) changes; accumulating means a
/// state change only ever changes the rate of motion, never its position.
class NemoSphere extends StatefulWidget {
  const NemoSphere({
    super.key,
    required this.state,
    this.amplitude = 0.0,
    this.size = 220,
  });

  final NemoOrbState state;

  /// Normalized 0..1 mic level — only used while [state] is
  /// [NemoOrbState.listening]; ignored otherwise.
  final double amplitude;

  final double size;

  @override
  State<NemoSphere> createState() => _NemoSphereState();
}

/// One particle's fixed unit-length direction, its radius (0 at the
/// sphere's center, ~1 at the silhouette), which render `band` it belongs
/// to (see the `_band*` constants below — richer than just "zone": the
/// membrane splits into a fill/fiber pair and the nucleus splits into
/// radial sub-bands, all still resolvable back to a true zone via
/// [_bandLayer]), and which [_twinkleGroupCount] group it twinkles with
/// (see [_twinklePhase]/[_twinkleFreq]). Nothing here ever changes after
/// generation: only direction ever gets rotated, and only `band`
/// (combined with the *current frame's* depth and twinkle phase, both
/// computed in the painter) drives brightness/size — see the class doc.
class _Particle {
  const _Particle(this.x, this.y, this.z, this.r, this.band, this.twinkleGroup);

  final double x;
  final double y;
  final double z;
  final double r;
  final int band;
  final int twinkleGroup;
}

// ---------------------------------------------------------------------
// The three zones. Cytoplasm spans the gap between the nucleus and the
// membrane; its own sparsity (see [_cytoplasmCount]) is what makes that
// gap read as "mostly empty" rather than as a fourth populated zone.
// `_membraneRadiusBase` is a nominal radius, not a hard bound — the
// membrane's actual per-particle radius is that base plus noise, clamped
// to never dip below `_membraneRadiusFloor` (see [_generateMembraneFibers]
// / [_generateMembraneFill]). That floor sits comfortably above
// `_cytoplasmRadiusMax`, leaving a completely unpopulated buffer band
// between them — not a hope that projection/brightness tricks will make
// the gap *read* as empty, but an actual empty band in 3D radius.
// ---------------------------------------------------------------------
const _nucleusRadiusMax = 0.32;
const _cytoplasmRadiusMin = 0.35;
const _cytoplasmRadiusMax = 0.64;
const _membraneRadiusBase = 0.87;
const _membraneRadiusFloor = 0.76;
// A genuinely sparse handful of particles, not a soft-density scatter —
// the emptiness of this zone is meant to be a hard structural fact (see
// also the nucleus's own radius clamp in [_generateNucleusFibers], which
// keeps its relief bump from ever bleeding past `_nucleusRadiusMax` into
// this zone), not something brightness/size tricks merely approximate.
const _cytoplasmCount = 45;

const _layerCytoplasm = 0;
const _layerMembrane = 1;
const _layerNucleus = 2;

// Render bands: richer than a plain zone id. The membrane is split into
// three: a `Fringe` band (a sparse, outward-decaying scatter *beyond* the
// main crumpled surface — see [_generateMembraneFringe] — this is what
// gives the silhouette a soft, progressively-thinning edge instead of a
// hard cutoff at the noise field's own max), a `Fill` band (a dim,
// non-fiber scatter across the whole crumpled surface — see
// [_generateMembraneFill] — that's what turns the ring into a solid
// "couronne pleine" instead of separated contour lines with black
// between them), and a brighter `Fiber` band (the traced curves
// themselves, still visible as distinct ridges on top of that fill). The
// nucleus is split into [_nucleusRadialBandCount] concentric bands so its
// brightness/size can fall off from center to edge (see
// [_generateNucleusFibers]) — a gradient the *fiber texture itself*
// doesn't provide, since a contour curve's brightness has no reason to
// depend on where in the nucleus it sits unless something else imposes
// that. `_bandLayer` maps every band back to its true zone, for the
// handful of things (color blend, twinkle amount) that only need to vary
// per zone, not per sub-band.
const _bandCytoplasm = 0;
const _bandMembraneFringe = 1;
const _bandMembraneFill = 2;
const _bandMembraneFiber = 3;
const _bandNucleusStart = 4;
const _nucleusRadialBandCount = 5;
const _bandCount = _bandNucleusStart + _nucleusRadialBandCount;

const _bandLayer = [
  _layerCytoplasm,
  _layerMembrane,
  _layerMembrane,
  _layerMembrane,
  _layerNucleus,
  _layerNucleus,
  _layerNucleus,
  _layerNucleus,
  _layerNucleus,
];

// Static brightness / size / white-blend baseline per band — a flat
// value within a band (no further per-particle variation) rather than a
// continuous per-radius formula, because what should vary continuously
// now is depth (below) and, for the nucleus, which of its radial bands a
// particle's whole curve lives in (see [_generateNucleusFibers]) — not
// anything computed per individual particle.
//
// The nucleus's dot size is deliberately *smaller* than the membrane
// fiber's, not bigger — sizing it larger once packed the nucleus's small
// area with fully-overlapping dots that saturated into a flat filled
// disc. Smaller dots leave visible background between them even at high
// packing density, which is what makes the grain legible. Its five bands
// (brightest/biggest at index 0, near the nucleus's own center, down to
// dimmest/smallest at index 4, near its own edge) are what gives it a
// sense of volume instead of reading as a flat scribble at one uniform
// brightness. The fringe band is dimmer and smaller than everything else
// on the membrane — it's meant to read as a faint trailing-off, not an
// equally-solid extra layer.
const _bandBrightness = [0.16, 0.26, 0.50, 0.72, 1.00, 0.90, 0.78, 0.62, 0.46];
const _bandSizeFactor = [0.55, 0.42, 0.72, 0.85, 0.60, 0.54, 0.48, 0.42, 0.36];
const _bandColorBlend = [0.05, 0.10, 0.16, 0.22, 0.60, 0.50, 0.40, 0.30, 0.20];

// How many discrete steps a particle's *current* rotated depth is
// quantized into for the size/brightness depth cue — see the class doc.
// Fine enough to read as a smooth front-to-back falloff, coarse enough
// that `_bandCount * _depthBins` stays a trivial number of draw calls.
const _depthBins = 8;

// Each bin's representative position on the front(+1)/back(-1) depth
// axis, and — critically — how "edge-on" that position is (`edgeOn`,
// peaking at the equator `z2 = 0` and falling toward *both* poles). A
// particle whose rotated depth is near either pole is, by construction,
// one whose projected 2D distance from the sphere's center is small
// (`sqrt(1 - z2*z2)`, the same quantity) *regardless of its own 3D
// radius* — orthographic projection puts near-pole particles near the
// screen center no matter which zone they belong to. Left unweighted,
// that leaves a dense zone's own inward taper visible enough to wash out
// the cytoplasm gap next to it. Weighting brightness/size by `edgeOn`
// suppresses exactly that near-center leak — not as a targeted patch, but
// as the natural consequence of the same depth cue the mascot already
// needed, since near-pole particles are also (by definition) viewed
// almost face-on/away rather than side-on.
final _depthBrightnessFactor = List.generate(_depthBins, (i) {
  final t = (i + 0.5) / _depthBins; // 0 = back pole, 1 = front pole
  final z2 = t * 2 - 1;
  final edgeOn = 0.12 + 0.88 * math.sqrt(math.max(0.0, 1 - z2 * z2));
  final frontBackTilt = 0.75 + 0.45 * t;
  return edgeOn * frontBackTilt;
});
final _depthSizeFactor = List.generate(_depthBins, (i) {
  final t = (i + 0.5) / _depthBins;
  final z2 = t * 2 - 1;
  final edgeOn = 0.35 + 0.65 * math.sqrt(math.max(0.0, 1 - z2 * z2));
  final frontBackTilt = 0.85 + 0.30 * t;
  return edgeOn * frontBackTilt;
});

// ---------------------------------------------------------------------
// "Twinkle": a per-particle brightness shimmer, independent of rotation
// and independent of the shared breathing pulse ([_NemoSpherePainter]'s
// `globalPulse`). Rather than storing an individual phase per particle
// (which would force one draw call *per particle* to render, defeating
// the whole batching scheme), every particle is assigned one of
// [_twinkleGroupCount] groups at generation time; each group gets its
// own fixed, randomly-chosen phase *and* frequency (varying the rate too,
// not just the phase, is what keeps groups from ever resettling into a
// synchronized-looking beat with each other). Each frame, only
// `_twinkleGroupCount` sine evaluations are needed (one per group, shared
// by every particle in it) — cheap — and particles are bucketed one
// dimension further, by `(layer, depthBin, twinkleGroup)`, so the shimmer
// still renders through the same batched drawPoints calls as everything
// else. `_layerTwinkleAmount` controls how strongly each zone shimmers:
// strongest on the nucleus (the "conscience" effect the mascot is
// centered on), a light touch on the membrane, none on the sparse
// cytoplasm.
const _twinkleGroupCount = 6;
const _layerTwinkleAmount = [0.0, 0.12, 0.32];
final _twinkleRandom = math.Random(77);
final _twinklePhase = List.generate(
  _twinkleGroupCount,
  (_) => _twinkleRandom.nextDouble() * 2 * math.pi,
);
final _twinkleFreq = List.generate(
  _twinkleGroupCount,
  (_) => 0.35 + _twinkleRandom.nextDouble() * 0.55,
);

double _length3(double x, double y, double z) => math.sqrt(x * x + y * y + z * z);

({double x, double y, double z}) _normalize3(double x, double y, double z) {
  final len = _length3(x, y, z);
  if (len < 1e-9) return (x: 0.0, y: 1.0, z: 0.0);
  return (x: x / len, y: y / len, z: z / len);
}

({double x, double y, double z}) _cross3(
  double ax,
  double ay,
  double az,
  double bx,
  double by,
  double bz,
) =>
    (x: ay * bz - az * by, y: az * bx - ax * bz, z: ax * by - ay * bx);

/// A uniform random direction on the unit sphere, via the standard
/// z-in-[-1,1]/theta trick.
({double x, double y, double z}) _randomUnitVector(math.Random random) {
  final z = random.nextDouble() * 2 - 1;
  final theta = random.nextDouble() * 2 * math.pi;
  final rxy = math.sqrt(math.max(0.0, 1 - z * z));
  return (x: rxy * math.cos(theta), y: z, z: rxy * math.sin(theta));
}

/// An orthonormal tangent basis (`t1`, `t2`) at direction `(x, y, z)` on
/// the unit sphere — used both to sample [_FractalNoise] in two
/// directions perpendicular to the surface (for [_traceContour]'s
/// gradient estimate) and to step along the traced contour. Built by
/// crossing the direction with an arbitrary "up" vector that's never
/// near-parallel to it, then crossing again for the second tangent — no
/// explicit normalize needed for `t2` since two already-orthonormal unit
/// vectors cross to a third unit vector.
({({double x, double y, double z}) t1, ({double x, double y, double z}) t2})
    _tangentBasis(double x, double y, double z) {
  final upX = x.abs() > 0.9 ? 0.0 : 1.0;
  final upY = x.abs() > 0.9 ? 1.0 : 0.0;
  final c1 = _cross3(x, y, z, upX, upY, 0.0);
  final t1 = _normalize3(c1.x, c1.y, c1.z);
  final t2 = _cross3(x, y, z, t1.x, t1.y, t1.z);
  return (t1: t1, t2: t2);
}

/// A multi-octave sum of sine waves over 3D position — a cheap,
/// deterministic stand-in for Perlin/simplex noise. Each octave is a
/// random unit frequency vector (so ridges aren't axis-aligned) scaled by
/// an increasing frequency and a decreasing amplitude (`lacunarity`/
/// `gain`, the standard fBm knobs), giving the result a fractal,
/// multi-scale character — big rolling lumps from the low octaves, finer
/// crumple from the higher ones — rather than one smooth single wave.
class _FractalNoise {
  _FractalNoise(
    math.Random random, {
    this.octaves = 3,
    this.baseFrequency = 2.2,
    this.lacunarity = 2.1,
    this.gain = 0.55,
  })  : _freq = List.generate(octaves, (i) {
          final f = baseFrequency * math.pow(lacunarity, i);
          final dir = _randomUnitVector(random);
          return (x: dir.x * f, y: dir.y * f, z: dir.z * f);
        }),
        _phase = List.generate(octaves, (_) => random.nextDouble() * 2 * math.pi),
        _amp = List.generate(octaves, (i) => math.pow(gain, i).toDouble());

  final int octaves;
  final double baseFrequency;
  final double lacunarity;
  final double gain;
  final List<({double x, double y, double z})> _freq;
  final List<double> _phase;
  final List<double> _amp;

  /// Roughly in `[-1, 1]` — an amplitude-weighted average of per-octave
  /// sine values, each individually bounded to `[-1, 1]`.
  double sample(double x, double y, double z) {
    var total = 0.0;
    var ampSum = 0.0;
    for (var i = 0; i < octaves; i++) {
      final f = _freq[i];
      final dot = x * f.x + y * f.y + z * f.z;
      total += _amp[i] * math.sin(dot + _phase[i]);
      ampSum += _amp[i];
    }
    return ampSum == 0 ? 0.0 : total / ampSum;
  }
}

// Finite-difference step used to estimate a noise field's local gradient
// at generation time (see [_traceContour]); small enough to approximate a
// derivative, large enough to stay well clear of floating-point noise.
const _contourGradientEps = 0.035;
const _contourGradientFloor = 1e-5;

/// Traces one contour (level line) of `noise`, starting at `seed`: at
/// each step, estimates the field's gradient in the local tangent plane
/// via finite differences, rotates it 90° (`(-g2, g1)` instead of
/// `(g1, g2)`) to get a direction *perpendicular* to the gradient — i.e.
/// tangent to the level line through the current point, the same
/// construction used to draw elevation contours on a topographic map —
/// and steps a small angle in that direction, renormalizing back onto the
/// unit sphere. `direction` (+1/-1) walks the same contour the other way,
/// so a single seed can grow a curve in both directions. Stops early if
/// the gradient goes flat (a local max/min of the field, where "the
/// direction perpendicular to the gradient" is undefined) rather than
/// stepping somewhere meaningless.
List<({double x, double y, double z})> _traceContour(
  ({double x, double y, double z}) seed,
  _FractalNoise noise,
  int steps,
  double stepAngle,
  double direction,
) {
  var p = _normalize3(seed.x, seed.y, seed.z);
  final points = <({double x, double y, double z})>[];
  for (var i = 0; i < steps; i++) {
    final tb = _tangentBasis(p.x, p.y, p.z);
    final h0 = noise.sample(p.x, p.y, p.z);
    final h1 = noise.sample(
      p.x + _contourGradientEps * tb.t1.x,
      p.y + _contourGradientEps * tb.t1.y,
      p.z + _contourGradientEps * tb.t1.z,
    );
    final h2 = noise.sample(
      p.x + _contourGradientEps * tb.t2.x,
      p.y + _contourGradientEps * tb.t2.y,
      p.z + _contourGradientEps * tb.t2.z,
    );
    final g1 = (h1 - h0) / _contourGradientEps;
    final g2 = (h2 - h0) / _contourGradientEps;
    final glen = _length3(g1, g2, 0);
    if (glen < _contourGradientFloor) break;
    final dx = -g2 / glen * direction;
    final dy = g1 / glen * direction;
    final stepX = tb.t1.x * dx + tb.t2.x * dy;
    final stepY = tb.t1.y * dx + tb.t2.y * dy;
    final stepZ = tb.t1.z * dx + tb.t2.z * dy;
    p = _normalize3(
      p.x + stepAngle * stepX,
      p.y + stepAngle * stepY,
      p.z + stepAngle * stepZ,
    );
    points.add(p);
  }
  return points;
}

/// Builds one fiber curve's worth of particles: traces [_traceContour] in
/// both directions from `seed`, and at every traced point (plus a couple
/// of laterally-jittered companions, for a little visible thickness to
/// the fiber rather than a mathematically thin line) samples `noise`
/// again and calls `radiusAt` with that height to get the particle's
/// final radius — the *same* height that shaped the curve's path also
/// shapes how far out it sits, which is what keeps the silhouette bumps
/// and the fiber texture visually correlated rather than looking like two
/// unrelated effects.
List<_Particle> _generateFiberCurve({
  required ({double x, double y, double z}) seed,
  required _FractalNoise noise,
  required int steps,
  required double stepAngle,
  required double Function(double height) radiusAt,
  required int band,
  required int particlesPerPoint,
  required double lateralJitter,
  required math.Random random,
}) {
  final particles = <_Particle>[];
  for (final direction in [1.0, -1.0]) {
    final points = _traceContour(seed, noise, steps, stepAngle, direction);
    for (final p in points) {
      final h = noise.sample(p.x, p.y, p.z);
      particles.add(
        _Particle(p.x, p.y, p.z, radiusAt(h), band, random.nextInt(_twinkleGroupCount)),
      );
      if (particlesPerPoint > 1) {
        final tb = _tangentBasis(p.x, p.y, p.z);
        for (var k = 1; k < particlesPerPoint; k++) {
          final jx = (random.nextDouble() - 0.5) * lateralJitter;
          final jy = (random.nextDouble() - 0.5) * lateralJitter;
          final jp = _normalize3(
            p.x + tb.t1.x * jx + tb.t2.x * jy,
            p.y + tb.t1.y * jx + tb.t2.y * jy,
            p.z + tb.t1.z * jx + tb.t2.z * jy,
          );
          final jh = noise.sample(jp.x, jp.y, jp.z);
          particles.add(
            _Particle(
              jp.x,
              jp.y,
              jp.z,
              radiusAt(jh),
              band,
              random.nextInt(_twinkleGroupCount),
            ),
          );
        }
      }
    }
  }
  return particles;
}

/// Seed directions for fiber curves: a Fibonacci lattice (even angular
/// coverage by construction, not randomly sampled) so curves start
/// spread uniformly across the whole sphere rather than clustering by
/// chance — each curve is long enough (`steps * stepAngle` radians per
/// direction) to wind a long way from its seed, so even coverage of
/// *starting points* is what actually keeps the final fiber mesh from
/// leaving angular gaps.
List<({double x, double y, double z})> _fibonacciSeeds(int count) {
  final goldenAngle = math.pi * (3 - math.sqrt(5));
  return List.generate(count, (i) {
    final y = 1 - (i / (count - 1)) * 2;
    final radiusAtY = math.sqrt(math.max(0.0, 1 - y * y));
    final theta = goldenAngle * i;
    return (x: math.cos(theta) * radiusAtY, y: y, z: math.sin(theta) * radiusAtY);
  });
}

// The membrane is one crumpled surface, not a circle: every particle's
// radius is `_membraneRadiusBase` plus noise, clamped to never dip below
// `_membraneRadiusFloor` — so the silhouette's own bumps and dents come
// directly from the same field that shapes the fiber curves winding
// across it (see [_generateMembraneFibers]), while the floor keeps that
// crumpling from ever reaching down into the cytoplasm's radius range,
// no matter how far a contour curve wanders angularly.
//
// `_newMembraneNoise` (not just plain [_FractalNoise] defaults) exists
// because the default 3-octave spectrum turned out to visibly favor
// whichever single octave's frequency vector happened to be strongest —
// each octave is one plane wave in 3D, and a plane wave's level sets on
// a sphere are literal circles around its own axis, so a field dominated
// by one octave traces contours that read as concentric rings around
// that axis rather than free-roaming grooves. With only 3 octaves and
// gain 0.55, octave 0 alone carries ~54% of the total weight — enough to
// make that ring pattern the dominant visible structure. More octaves
// (5) at a flatter gain (0.7) spreads the weight much more evenly
// (octave 0 down to ~36%) across five independent random axes instead of
// three, which is what actually breaks the single-axis symmetry rather
// than just adding more fine detail on top of it.
_FractalNoise _newMembraneNoise() => _FractalNoise(
      math.Random(51),
      octaves: 5,
      baseFrequency: 2.0,
      lacunarity: 1.9,
      gain: 0.7,
    );

const _membraneReliefAmplitude = 0.12;
const _membraneSeedCount = 90;
// `steps * stepAngle` covers a substantial arc per direction — long
// enough for flowing fibers, short enough (an earlier, longer attempt
// wandered close to a full hemisphere per direction) to stay reasonably
// near each curve's own seed neighborhood.
const _membraneCurveSteps = 34; // per direction — ~87° of arc each way
const _membraneStepAngle = 0.045;
const _membraneParticlesPerPoint = 1;
const _membraneLateralJitter = 0.02;

double _membraneRadiusAt(double h) =>
    (_membraneRadiusBase + _membraneReliefAmplitude * h).clamp(_membraneRadiusFloor, 1.0);

List<_Particle> _generateMembraneFibers(math.Random random) {
  final noise = _newMembraneNoise();
  final particles = <_Particle>[];
  for (final seed in _fibonacciSeeds(_membraneSeedCount)) {
    particles.addAll(_generateFiberCurve(
      seed: seed,
      noise: noise,
      steps: _membraneCurveSteps,
      stepAngle: _membraneStepAngle,
      radiusAt: _membraneRadiusAt,
      band: _bandMembraneFiber,
      particlesPerPoint: _membraneParticlesPerPoint,
      lateralJitter: _membraneLateralJitter,
      random: random,
    ));
  }
  return particles;
}

// A dim, non-fiber scatter across the membrane's whole crumpled surface
// (same noise field, same radius formula as the fiber curves — so it
// bumps in sync with them) that exists purely to fill the black gaps
// *between* individual contour lines, turning the ring into a solid
// "couronne pleine" rather than a handful of thin separated curves. The
// fiber curves stay visible as distinctly brighter ridges on top of this
// base fill (see `_bandMembraneFill` vs `_bandMembraneFiber` in
// [_bandBrightness]/[_bandSizeFactor]).
const _membraneFillCount = 20000;

List<_Particle> _generateMembraneFill(math.Random random) {
  final noise = _newMembraneNoise();
  return List.generate(_membraneFillCount, (_) {
    final dir = _randomUnitVector(random);
    final h = noise.sample(dir.x, dir.y, dir.z);
    return _Particle(
      dir.x,
      dir.y,
      dir.z,
      _membraneRadiusAt(h),
      _bandMembraneFill,
      random.nextInt(_twinkleGroupCount),
    );
  });
}

// A sparse scatter reaching *beyond* the membrane's main crumpled
// surface, with an exponent-biased extra radius (most particles land
// just past the surface, progressively fewer reach further out) — this
// is what turns the silhouette's edge into a soft, gradually-thinning
// falloff instead of a hard cutoff at the noise field's own maximum.
// Same noise field and base radius formula as the fill/fiber layers, so
// the fringe follows the same crumpled shape rather than escaping from
// an arbitrary smooth sphere.
const _membraneFringeCount = 2600;
const _membraneFringeMaxExtra = 0.09;
const _membraneFringeBias = 2.4;

// Direction placement for the fringe deliberately isn't fully
// independent random sampling: at only 2600 particles spread over the
// *whole* sphere (and thinning further still via the radius bias above),
// plain Poisson-random directions visibly clump — some patches get
// several particles close together by chance, others get gaps — which
// reads as granular "blobs" rather than an evenly, finely scattered
// dusting, especially once each blob's dot is drawn at a size big enough
// to be individually legible. A Fibonacci lattice (even angular coverage
// by construction, same technique [_fibonacciSeeds] uses) with a modest
// jitter on top keeps the *local* organic irregularity without the
// large-scale clustering.
const _membraneFringeJitterTheta = 0.35;
const _membraneFringeJitterY = 0.12;

List<_Particle> _generateMembraneFringe(math.Random random) {
  final noise = _newMembraneNoise();
  final goldenAngle = math.pi * (3 - math.sqrt(5));
  return List.generate(_membraneFringeCount, (i) {
    final y = 1 - (i / (_membraneFringeCount - 1)) * 2;
    final jitterY =
        (y + (random.nextDouble() - 0.5) * _membraneFringeJitterY).clamp(-1.0, 1.0);
    final radiusAtY = math.sqrt(math.max(0.0, 1 - jitterY * jitterY));
    final theta = goldenAngle * i + (random.nextDouble() - 0.5) * _membraneFringeJitterTheta;
    final dir = _normalize3(
      math.cos(theta) * radiusAtY,
      jitterY,
      math.sin(theta) * radiusAtY,
    );
    final h = noise.sample(dir.x, dir.y, dir.z);
    final bias = math.pow(random.nextDouble(), _membraneFringeBias).toDouble();
    final extra = _membraneFringeMaxExtra * bias;
    return _Particle(
      dir.x,
      dir.y,
      dir.z,
      _membraneRadiusAt(h) + extra,
      _bandMembraneFringe,
      random.nextInt(_twinkleGroupCount),
    );
  });
}

// The nucleus uses the exact same contour-fiber construction as the
// membrane, at a smaller scale in every sense: a higher-frequency noise
// field (so its crumple pattern reads as its own fine grain rather than a
// shrunk copy of the membrane's), and — critically — curves distributed
// across a *range* of radii within `[0, _nucleusRadiusMax]` rather than
// one shell, so it fills a compact volume with fiber texture instead of
// forming a second small hollow membrane. Each curve's `band` is derived
// from that same curve radius (see below), which is what layers the
// center-bright/edge-dim radial gradient *on top of* the fiber texture —
// without it, every curve looks equally bright regardless of how deep in
// the nucleus it sits, which is what read as a flat scribble rather than
// something with volume.
const _nucleusReliefAmplitude = 0.055;
const _nucleusSeedCount = 55;
const _nucleusCurveSteps = 26;
const _nucleusStepAngle = 0.05;
const _nucleusParticlesPerPoint = 2;
const _nucleusLateralJitter = 0.012;

List<_Particle> _generateNucleusFibers(math.Random random) {
  final noise = _FractalNoise(math.Random(23), octaves: 3, baseFrequency: 3.6);
  final particles = <_Particle>[];
  for (final seed in _fibonacciSeeds(_nucleusSeedCount)) {
    final curveRadius = _nucleusRadiusMax * (0.3 + 0.7 * random.nextDouble());
    final radialFraction = (curveRadius / _nucleusRadiusMax).clamp(0.0, 1.0);
    final band = _bandNucleusStart +
        (radialFraction * _nucleusRadialBandCount).floor().clamp(0, _nucleusRadialBandCount - 1);
    // Clamped to `_nucleusRadiusMax` — otherwise the outermost curves'
    // relief bump could occasionally overshoot into the cytoplasm's own
    // range, undermining its "hard cutoff" (see [_cytoplasmCount]'s doc).
    double radiusAt(double h) =>
        (curveRadius + _nucleusReliefAmplitude * h * radialFraction)
            .clamp(0.0, _nucleusRadiusMax);
    particles.addAll(_generateFiberCurve(
      seed: seed,
      noise: noise,
      steps: _nucleusCurveSteps,
      stepAngle: _nucleusStepAngle,
      radiusAt: radiusAt,
      band: band,
      particlesPerPoint: _nucleusParticlesPerPoint,
      lateralJitter: _nucleusLateralJitter,
      random: random,
    ));
  }
  return particles;
}

// Exponent (< 1) used to push a uniform `[-1, 1]` sample away from 0
// toward its own extremes — the same kind of power-curve remap used
// elsewhere in this file for a *center* bias (e.g. the nucleus's own
// `math.pow(random.nextDouble(), 0.55)`), just applied here to push mass
// *away* from the midpoint instead of toward it. The lower this is, the
// more strongly a near-zero sample gets amplified outward, so it's what
// actually controls how empty the midpoint trough reads.
const _cytoplasmMidGapPower = 0.4;

/// A sparse scatter filling the cytoplasm band — deliberately low density
/// (`_cytoplasmCount` is a small fraction of either neighboring zone's
/// particle count) so it reads as genuinely, mostly empty rather than a
/// third populated zone; unlike the nucleus/membrane, this zone isn't
/// built from fiber curves at all — at this sparsity a woven pattern
/// wouldn't be visible anyway.
///
/// Radius isn't drawn uniformly across the band: a plain uniform spread
/// (or any monotonic density) reads as a continuous gradient bridging the
/// nucleus and membrane, not a genuine hollow — even a low, flat density
/// still fills in evenly all the way across. Instead, radius is sampled
/// as `midpoint + push * halfSpan`, where `push` is a `[-1, 1]` value
/// pushed away from 0 by [_cytoplasmMidGapPower] (< 1, so — same
/// reasoning as a center-bias power curve, just aimed outward instead of
/// inward — a sample already near 0 gets stretched further from it,
/// thinning the density right around the midpoint radius to near zero,
/// while density rises again toward both the nucleus's edge and the
/// membrane's inner edge, where `push` approaches ±1).
List<_Particle> _generateCytoplasmScatter(math.Random random) {
  const mid = (_cytoplasmRadiusMin + _cytoplasmRadiusMax) / 2;
  const halfSpan = (_cytoplasmRadiusMax - _cytoplasmRadiusMin) / 2;
  return List.generate(_cytoplasmCount, (_) {
    final dir = _randomUnitVector(random);
    final t = random.nextDouble() * 2 - 1;
    final push = t.sign * math.pow(t.abs(), _cytoplasmMidGapPower).toDouble();
    final r = mid + push * halfSpan;
    return _Particle(
      dir.x,
      dir.y,
      dir.z,
      r,
      _bandCytoplasm,
      random.nextInt(_twinkleGroupCount),
    );
  });
}

List<_Particle> _generateParticleCloud() {
  // One fixed seed per source: a stable, "designed" look across sessions
  // rather than a different cloud shape every time voice mode opens.
  return [
    ..._generateNucleusFibers(math.Random(11)),
    ..._generateCytoplasmScatter(math.Random(13)),
    ..._generateMembraneFill(math.Random(29)),
    ..._generateMembraneFibers(math.Random(17)),
    ..._generateMembraneFringe(math.Random(37)),
  ];
}

class _NemoSphereState extends State<NemoSphere> with SingleTickerProviderStateMixin {
  static final List<_Particle> _particles = _generateParticleCloud();

  // Scratch space for the per-frame (band, depthBin, twinkleGroup) bucketing
  // in [_NemoSpherePainter.paint] — allocated once here (a long-lived
  // `State`, unlike the painter, which is a fresh instance every build) and
  // cleared-and-refilled every frame rather than rebuilt via `List.generate`
  // each time. Re-running `List.generate(_bandCount * _depthBins *
  // _twinkleGroupCount, (_) => <Offset>[])` every frame allocated ~430 new
  // growable lists plus one new `Offset` per particle (~34,500 of them at
  // the current particle count) on every single tick — real, avoidable GC
  // churn on the UI thread for a step that doesn't need fresh containers,
  // only fresh contents. `List.clear()` keeps each bucket's already-grown
  // backing array, so after the first few warm-up frames appending doesn't
  // need to reallocate that either. Shared as a `static` (like `_particles`)
  // rather than per-instance: paint() calls are synchronous on the UI
  // thread and never interleave, so one scratch buffer is safe even if
  // multiple `NemoSphere`s existed at once, and avoids paying for this
  // allocation again per instance.
  static final List<List<Offset>> _bucketScratch = List.generate(
    _bandCount * _depthBins * _twinkleGroupCount,
    (_) => <Offset>[],
  );

  // Full turns per second.
  static const _rotationSpeed = {
    NemoOrbState.idle: 0.06,
    NemoOrbState.listening: 0.09,
    NemoOrbState.thinking: 0.45,
    NemoOrbState.responding: 0.15,
  };

  // Breathing cycles per second (0 = no breathing — thinking's motion is
  // rotation alone).
  static const _pulseSpeed = {
    NemoOrbState.idle: 0.22,
    NemoOrbState.listening: 1.1,
    NemoOrbState.thinking: 0.0,
    NemoOrbState.responding: 1.4,
  };

  late final Ticker _ticker;
  late final OrbColorAnimator _colorAnimator;
  Duration _lastTick = Duration.zero;
  double _rotationAngle = 0;
  double _pulsePhase = 0;

  // Elapsed real seconds, always advancing at the same rate regardless of
  // [NemoOrbState] — unlike rotation/pulse, the twinkle is meant to read
  // as a constant baseline "alive" signal, not something that speeds up
  // or stops with the current turn state.
  double _twinkleTime = 0;

  @override
  void initState() {
    super.initState();
    _colorAnimator = OrbColorAnimator(widget.state);
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant NemoSphere oldWidget) {
    super.didUpdateWidget(oldWidget);
    _colorAnimator.updateState(widget.state);
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    setState(() {
      _rotationAngle += 2 * math.pi * _rotationSpeed[widget.state]! * dt;
      _pulsePhase += 2 * math.pi * _pulseSpeed[widget.state]! * dt;
      _twinkleTime += dt;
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
      size: Size.square(widget.size),
      painter: _NemoSpherePainter(
        particles: _particles,
        bucketScratch: _bucketScratch,
        rotationAngle: _rotationAngle,
        pulsePhase: _pulsePhase,
        twinkleTime: _twinkleTime,
        state: widget.state,
        color: _colorAnimator.color,
        amplitude: widget.amplitude,
      ),
    );
  }
}

// The display size the mascot's dot scale was originally tuned at — see
// `baseDotDiameter`'s doc in [_NemoSpherePainter.paint] for why dot size
// is anchored to this rather than scaling `1:1` with a larger [NemoSphere
// .size].
const _dotDiameterReferenceSize = 260.0;

class _NemoSpherePainter extends CustomPainter {
  const _NemoSpherePainter({
    required this.particles,
    required this.bucketScratch,
    required this.rotationAngle,
    required this.pulsePhase,
    required this.twinkleTime,
    required this.state,
    required this.color,
    required this.amplitude,
  });

  final List<_Particle> particles;

  /// Reused across frames by the owning `_NemoSphereState` — see its own
  /// doc for why this is cleared-and-refilled here rather than freshly
  /// allocated every [paint] call.
  final List<List<Offset>> bucketScratch;

  final double rotationAngle;
  final double pulsePhase;
  final double twinkleTime;
  final NemoOrbState state;
  final Color color;
  final double amplitude;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2;

    final wave = 0.5 + 0.5 * math.sin(pulsePhase);
    final amp = amplitude.clamp(0.0, 1.0);

    final radiusScale = switch (state) {
      NemoOrbState.idle => 0.82 + 0.10 * wave,
      NemoOrbState.listening => 0.78 + 0.10 * wave + 0.22 * amp,
      NemoOrbState.thinking => 0.86,
      NemoOrbState.responding => 0.84 + 0.16 * wave,
    };
    final sphereRadius = maxRadius * radiusScale;

    // Every state's overall "aliveness" also modulates brightness a touch,
    // in sync with its pulse — thinking has pulseSpeed 0 so wave is always
    // 0 there, which is intentional (rotation alone carries that state).
    final globalPulse = 0.78 + 0.22 * wave;

    // A slow secondary tilt (around X) tied to the same ever-increasing
    // rotation angle — keeps the sphere from looking like it's spinning on
    // a fixed flat plane, without needing a second accumulated phase.
    final tilt = math.sin(rotationAngle * 0.15) * 0.3;
    final cosY = math.cos(rotationAngle);
    final sinY = math.sin(rotationAngle);
    final cosX = math.cos(tilt);
    final sinX = math.sin(tilt);

    // Each twinkle group's current shimmer, evaluated once per frame (not
    // once per particle) — see the [_twinkleGroupCount] doc. In [-1, 1].
    final twinkleSin = List.generate(
      _twinkleGroupCount,
      (g) => math.sin(2 * math.pi * _twinkleFreq[g] * twinkleTime + _twinklePhase[g]),
    );

    // Bucketed by (band, depth bin, twinkle group) — band and twinkle
    // group are static per particle (fixed at generation), depth bin is
    // recomputed every frame from the particle's *rotated* z (see class
    // doc: this is the one thing that legitimately can't be precomputed,
    // since it depends on the current rotation). Still fully batched via
    // canvas.drawPoints: a few hundred buckets total at most, never one
    // draw call per particle.
    //
    // `bucketScratch` is reused, not reallocated: clearing keeps each
    // bucket's already-grown backing array instead of paying for ~430 new
    // `List` allocations (plus one `Offset` per particle either way) on
    // every single frame — see its owner's doc for the measured cost this
    // avoided.
    final buckets = bucketScratch;
    for (final bucket in buckets) {
      bucket.clear();
    }
    for (final particle in particles) {
      final x1 = particle.x * cosY + particle.z * sinY;
      final z1 = -particle.x * sinY + particle.z * cosY;
      final y2 = particle.y * cosX - z1 * sinX;
      final z2 = particle.y * sinX + z1 * cosX;
      final depthT = ((z2 + 1) / 2).clamp(0.0, 1.0);
      final depthBin = (depthT * _depthBins).floor().clamp(0, _depthBins - 1);
      final bucketKey =
          (particle.band * _depthBins + depthBin) * _twinkleGroupCount + particle.twinkleGroup;
      buckets[bucketKey].add(
        Offset(
          center.dx + x1 * particle.r * sphereRadius,
          center.dy + y2 * particle.r * sphereRadius,
        ),
      );
    }

    // Dot diameter is anchored to the display size this whole look was
    // originally tuned at ([_dotDiameterReferenceSize], the mascot's
    // original 260px default) rather than scaling `1:1` with the current
    // `size.width`. Particle *spacing* already grows linearly with the
    // sphere's own geometry for free (positions are `direction * r *
    // sphereRadius`, and `sphereRadius` scales with `size.width`) — but
    // letting dot diameter grow at that same linear rate turns individual
    // points into visibly overlapping "blobs" well before the spacing
    // does, especially in the sparse outer fringe where a dot's absolute
    // pixel size (not just its size relative to its neighbors) is what
    // makes it read as "a fine point" vs. "a circle". A square-root
    // curve keeps dots from ballooning in step with a much larger
    // display size while still letting them grow a little, rather than
    // staying frozen at the reference size forever.
    final baseDotDiameter =
        (_dotDiameterReferenceSize / 95) * math.sqrt(size.width / _dotDiameterReferenceSize);

    // A subtle, optional directional-light suggestion, scoped to just the
    // particles via `saveLayer` + `BlendMode.modulate` (multiply): drawing
    // a white-to-gray radial gradient over the layer only *darkens* pixels
    // that already have particle coverage — `modulate` multiplies both
    // color and alpha, so the fully-transparent background (alpha 0)
    // stays exactly 0 rather than picking up a flat gradient wash. This
    // reads as "brighter toward the upper-center light, dimmer away from
    // it" without touching the particle/bucket system at all.
    canvas.saveLayer(Offset.zero & size, Paint());
    for (var band = 0; band < _bandCount; band++) {
      final bandColor = Color.lerp(color, Colors.white, _bandColorBlend[band])!;
      final twinkleAmount = _layerTwinkleAmount[_bandLayer[band]];
      for (var depthBin = 0; depthBin < _depthBins; depthBin++) {
        for (var group = 0; group < _twinkleGroupCount; group++) {
          final offsets = buckets[(band * _depthBins + depthBin) * _twinkleGroupCount + group];
          if (offsets.isEmpty) continue;

          final twinkle = 1 + twinkleAmount * twinkleSin[group];
          final alpha = (_bandBrightness[band] *
                  _depthBrightnessFactor[depthBin] *
                  globalPulse *
                  twinkle)
              .clamp(0.0, 1.0);
          final diameter =
              baseDotDiameter * _bandSizeFactor[band] * _depthSizeFactor[depthBin];

          // Sharp only — no MaskFilter/blur anywhere. Depth and twinkle
          // are both carried entirely by `diameter`/`alpha` above, never
          // by softening the edges, so every particle stays an
          // individually distinct dot even in the densest zones
          // (nucleus, membrane).
          //
          // `StrokeCap.square` rather than `.round`: for `PointMode.points`
          // each point still needs *some* cap to render at all (the default
          // `.butt` draws nothing for a zero-length point), but `.round`
          // rasterizes every single point as its own anti-aliased circle —
          // real per-point fragment-shader cost, multiplied across roughly
          // 34,500 particles and ~400 batched `drawPoints` calls, every
          // frame. `.square` renders flat squares instead: markedly cheaper
          // on the raster thread, and at these dot sizes (well under 3px,
          // scattered across a deliberately irregular noise-based field)
          // round-vs-square per dot isn't distinguishable by eye.
          canvas.drawPoints(
            PointMode.points,
            offsets,
            Paint()
              ..color = bandColor.withValues(alpha: alpha)
              ..strokeWidth = diameter
              ..strokeCap = StrokeCap.square,
          );
        }
      }
    }

    final lightCenter = Offset(center.dx, center.dy - sphereRadius * 0.35);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(
          lightCenter,
          sphereRadius * 1.7,
          const [Colors.white, Color(0xFF9BA1A8)],
          const [0.0, 1.0],
        )
        ..blendMode = BlendMode.modulate,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NemoSpherePainter oldDelegate) => true;
}
