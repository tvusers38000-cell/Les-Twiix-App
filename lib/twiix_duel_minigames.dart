import 'dart:math' as math;

/// The early goals leave room to learn each control. Later progression uses
/// the same curve for the keeper and for the shot challenges.
const duelMaxStage = 24;

double duelDifficulty(int streak) =>
    math.pow(streak.clamp(0, duelMaxStage) / duelMaxStage, 1.35).toDouble();

enum DuelLobSignal { waiting, open, late }

/// Starts only when the player taps Feinter. Missing the cue by pressing too
/// early or too late shoots wide; letting the cue pass does not itself shoot.
class DuelLobChallenge {
  double? _elapsed;

  bool get armed => _elapsed != null;

  double get feintShift {
    final t = ((_elapsed ?? 0) / 0.75).clamp(0.0, 1.0);
    return math.sin(math.pi * t);
  }

  void start() => _elapsed = 0;

  void advance(double dt) {
    final elapsed = _elapsed;
    if (elapsed != null) _elapsed = elapsed + dt;
  }

  double opensAt(double variation) => 0.65 + variation.clamp(0, 1) * 0.70;

  double openFor(int stage) => 0.95 - duelDifficulty(stage) * 0.50;

  DuelLobSignal signal(int stage, double variation) {
    final elapsed = _elapsed ?? 0;
    final opens = opensAt(variation);
    if (elapsed < opens) return DuelLobSignal.waiting;
    if (elapsed <= opens + openFor(stage)) return DuelLobSignal.open;
    return DuelLobSignal.late;
  }

  void reset() => _elapsed = null;
}

class DuelPowerChallenge {
  double? _held;

  bool get charging => _held != null;
  double get value => ((_held ?? 0) / 1.55).clamp(0.0, 1.0).toDouble();
  static const center = 0.78;
  double halfWidth(int stage) => 0.153 - duelDifficulty(stage) * 0.082;
  bool get overcharged => value >= 1;
  bool hitsWindow(int stage) => (value - center).abs() <= halfWidth(stage);

  void start() => _held = 0;

  void advance(double dt) {
    final held = _held;
    if (held != null) _held = held + dt;
  }

  void reset() => _held = null;
}

/// The middle gates move between shots and the route mirrors the chosen
/// corner. Line-segment checks keep a quick gesture reliable on slower phones.
class DuelCurlChallenge {
  static const gateCount = 4;
  final trail = <math.Point<double>>[];
  int reached = 0;
  bool get tracing => trail.isNotEmpty;
  bool get completed => reached == gateCount;
  double radius(int stage) => 0.186 - duelDifficulty(stage) * 0.087;

  List<math.Point<double>> gates(double direction, double variation) {
    final wave = variation.clamp(0, 1) * 0.13;
    return [
      math.Point(direction > 0 ? 0.12 : 0.88, 0.74),
      math.Point(direction > 0 ? 0.35 : 0.65, 0.38 + wave),
      math.Point(direction > 0 ? 0.62 : 0.38, 0.22 + wave),
      math.Point(direction > 0 ? 0.88 : 0.12, 0.49 + wave),
    ];
  }

  bool start(
    math.Point<double> point,
    List<math.Point<double>> gates,
    int stage,
  ) {
    reset();
    if (_distance(point, point, gates.first) > radius(stage)) return false;
    reached = 1;
    trail.add(point);
    return true;
  }

  void move(
    math.Point<double> point,
    List<math.Point<double>> gates,
    int stage,
  ) {
    if (!tracing) return;
    final last = trail.last;
    if (!completed && _distance(last, point, gates[reached]) <= radius(stage)) {
      reached++;
    }
    if (trail.length >= 96) trail.removeAt(0);
    trail.add(point);
  }

  static double _distance(
    math.Point<double> a,
    math.Point<double> b,
    math.Point<double> gate,
  ) {
    // Horizontal units are stretched on the slim play surface.
    const aspect = 3.0;
    final dx = (b.x - a.x) * aspect;
    final dy = b.y - a.y;
    final x = (gate.x - a.x) * aspect;
    final y = gate.y - a.y;
    final length = dx * dx + dy * dy;
    final t = length == 0 ? 0.0 : ((x * dx + y * dy) / length).clamp(0.0, 1.0);
    return math.sqrt(math.pow(x - dx * t, 2) + math.pow(y - dy * t, 2));
  }

  void reset() {
    reached = 0;
    trail.clear();
  }
}
