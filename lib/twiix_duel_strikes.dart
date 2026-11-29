import 'dart:math' as math;

/// The timing window and movement of each shot, shared by the gauge and play.
enum DuelStrike {
  normal('Normal', 'Frappe équilibrée.', 0.74, 1.00, 1.00, 0.53, 0.53),
  panenka(
    'Panenka',
    'Pique le ballon au-dessus du gardien. Vise haut.',
    0.56,
    0.78,
    0.95,
    0.45,
    0.91,
  ),
  power(
    'Puissant',
    'Une frappe éclair. La fenêtre est plus étroite.',
    0.83,
    0.67,
    1.21,
    0.65,
    0.28,
  ),
  curl(
    'Enroulée',
    'Contourne le gardien en visant un côté.',
    0.69,
    0.76,
    1.10,
    0.51,
    0.66,
  ),
  superShot(
    'Super frappe',
    'But garanti. Consomme les 5 charges.',
    0.74,
    1.00,
    1.00,
    0.95,
    0.37,
  );

  const DuelStrike(
    this.label,
    this.hint,
    this.center,
    this.precision,
    this.speed,
    this.kickAt,
    this.flightDuration,
  );
  final String label;
  final String hint;
  final double center;
  final double precision;
  final double speed;
  final double kickAt;
  final double flightDuration;
  double get arrival => kickAt + flightDuration;

  bool get isOptional => this != normal && this != superShot;

  double timingHalfWidth(int stage) =>
      math.max(0.047, 0.116 - stage * 0.010) * precision;

  double chargeAt(double clock, int stage) =>
      1 - ((clock * (1.48 + stage * 0.08) * speed) % 2 - 1).abs();

  bool hitsWindow(double charge, int stage) =>
      (charge - center).abs() <= timingHalfWidth(stage);

  DuelStrikeResult resolve({
    required double charge,
    required int stage,
    required bool onTarget,
    required bool covered,
  }) {
    if (this == superShot) return DuelStrikeResult.goal;
    if (!onTarget || !hitsWindow(charge, stage)) return DuelStrikeResult.miss;
    return covered ? DuelStrikeResult.save : DuelStrikeResult.goal;
  }

  ({double travel, double bend, double lift}) trajectory(
    double progress, {
    double curlDirection = 1,
  }) {
    final t = progress.clamp(0, 1).toDouble();
    if (t == 0 || t == 1) return (travel: t, bend: 0.0, lift: 0.0);
    final arc = math.sin(t * math.pi);
    final travel = switch (this) {
      panenka => t,
      power => 1 - math.pow(1 - t, 2.65).toDouble(),
      curl => t * t * (3 - 2 * t),
      _ => 1 - (1 - t) * (1 - t),
    };
    final height = switch (this) {
      panenka => 78.0,
      power => 7.0,
      curl => 25.0,
      superShot => 24.0,
      _ => 31.0,
    };
    final bend = switch (this) {
      curl => curlDirection * arc * 61,
      superShot => math.sin(t * 2 * math.pi) * arc * 8,
      _ => 0.0,
    };
    return (travel: travel, bend: bend, lift: arc * height);
  }
}

enum DuelStrikeResult { goal, save, miss }

/// Charge belongs to the local career, so ending a series or closing the Duel
/// does not lose progress. One full meter stores exactly one super strike.
class DuelStrikeProgress {
  static const requiredCharge = 5;
  final Map<DuelStrike, int> _goals = {};
  int _charge = 0;

  int get charge => _charge;
  bool get ready => _charge == requiredCharge;
  int goals(DuelStrike strike) => _goals[strike] ?? 0;

  void score(DuelStrike strike) {
    if (strike == DuelStrike.normal) return;
    _goals[strike] = goals(strike) + 1;
    if (strike.isOptional && !ready) _charge++;
  }

  bool consume() {
    if (!ready) return false;
    _charge = 0;
    return true;
  }

  void restore(Object? charge, Object? goals) {
    _charge = charge is int ? charge.clamp(0, requiredCharge).toInt() : 0;
    _goals.clear();
    if (goals is! Map) return;
    for (final strike in DuelStrike.values) {
      final count = goals[strike.name];
      if (count is int && count > 0) _goals[strike] = count;
    }
  }

  Map<String, int> encodeGoals() =>
      _goals.map((strike, count) => MapEntry(strike.name, count));
}
