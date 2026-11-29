import 'dart:async';
import 'dart:math' as math;

// Keep compatibility with Flutter versions that bundle Material.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:shared_preferences/shared_preferences.dart';

const _blue = Color(0xFF49CFFF);
const _red = Color(0xFFFF4A82);
const _navy = Color(0xFF0B1020);
const _pitchSize = Size(360, 350);
const _goal = Rect.fromLTRB(49, 66, 311, 179);
const _ballSpot = Offset(180, 281);

enum _Camp {
  marseille('Marseille', _blue),
  paris('Paris', _red);

  const _Camp(this.label, this.color);
  final String label;
  final Color color;
  String get recordKey => 'twiix_duel_record_$name';
}

enum _Result {
  goal('BUT !', Color(0xFF8EF6A7), Icons.check_rounded),
  save('ARRÊT !', _blue, Icons.back_hand_outlined),
  miss('HORS CADRE', _red, Icons.close_rounded);

  const _Result(this.label, this.color, this.icon);
  final String label;
  final Color color;
  final IconData icon;
}

double _mix(double a, double b, double t) => a + (b - a) * t;
double _unit(double x) => x.clamp(0.0, 1.0).toDouble();
double _ease(double x) => 1 - (1 - x) * (1 - x);
double _smooth(double x) => x * x * (3 - 2 * x);

class TwiixDuelPage extends StatefulWidget {
  const TwiixDuelPage({super.key});

  @override
  State<TwiixDuelPage> createState() => _TwiixDuelPageState();
}

class _TwiixDuelPageState extends State<TwiixDuelPage>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final _DuelField _field;
  Duration? _previous;
  SharedPreferences? _prefs;
  final _records = <_Camp, int>{};
  final _shots = <_Result>[];
  _Camp? _camp;
  bool _shooting = false;
  int get _goals => _shots.where((shot) => shot == _Result.goal).length;

  @override
  void initState() {
    super.initState();
    _field = _DuelField(_finishShot);
    _ticker = createTicker((elapsed) {
      final previous = _previous;
      _previous = elapsed;
      if (previous != null) {
        final dt = (elapsed - previous).inMicroseconds / 1000000;
        _field.step(math.min(dt, 0.05));
      }
    });
    unawaited(_loadRecords());
  }

  Future<void> _loadRecords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _prefs = prefs;
      setState(() {
        for (final camp in _Camp.values) {
          _records[camp] = math.max(
            _records[camp] ?? 0,
            prefs.getInt(camp.recordKey) ?? 0,
          );
        }
      });
      for (final camp in _Camp.values) {
        if (_records[camp]! > (prefs.getInt(camp.recordKey) ?? 0)) {
          await prefs.setInt(camp.recordKey, _records[camp]!);
        }
      }
    } catch (_) {
      // A local storage failure should not interrupt the match.
    }
  }

  void _start(_Camp camp) {
    setState(() {
      _camp = camp;
      _shots.clear();
      _shooting = false;
      _field.reset(camp);
    });
    if (!_ticker.isActive) {
      _previous = null;
      _ticker.start();
    }
  }

  void _finishShot(_Result result) {
    if (!mounted) return;
    setState(() {
      _shots.add(result);
      _shooting = false;
    });
    final camp = _camp!;
    if (_shots.length == 5) {
      _ticker.stop();
      if (_goals > (_records[camp] ?? 0)) {
        setState(() => _records[camp] = _goals);
        unawaited(_saveRecord(camp, _goals));
      }
    }
  }

  Future<void> _saveRecord(_Camp camp, int score) async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      if (score > (prefs.getInt(camp.recordKey) ?? 0)) {
        await prefs.setInt(camp.recordKey, score);
      }
    } catch (_) {
      // Keep the current session's score if storage is unavailable.
    }
  }

  void _shoot() {
    if (_shooting || _shots.length == 5 || !_field.hasAim) return;
    setState(() => _shooting = true);
    _field.shoot(_shots.length);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camp = _camp;
    final last = _shots.isEmpty ? null : _shots.last;
    final done = _shots.length == 5;
    return Scaffold(
      backgroundColor: _navy,
      appBar: AppBar(
        backgroundColor: _navy,
        title: const Text('Le Duel des Twiix'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (camp == null) ...[
              const _DuelTag('MARSEILLE × PARIS'),
              const SizedBox(height: 14),
              Text('La séance\nde tirs au but', style: _display(37)),
              const SizedBox(height: 12),
              const Text(
                'Cinq tirs pour battre le gardien. Choisis ton camp, vise dans '
                'la cage et déclenche au bon moment.',
                style: TextStyle(color: Colors.white70, height: 1.5),
              ),
              const SizedBox(height: 22),
              for (final team in _Camp.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    tileColor: team.color.withValues(alpha: 0.13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: team.color.withValues(alpha: 0.45)),
                    ),
                    leading: Icon(Icons.sports_soccer, color: team.color),
                    title: Text(team.label, style: _display(20)),
                    subtitle: Text('Record : ${_records[team] ?? 0}/5'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _start(team),
                  ),
                ),
            ] else ...[
              Row(
                children: [
                  Expanded(child: _DuelTag(camp.label.toUpperCase(), color: camp.color)),
                  const SizedBox(width: 8),
                  Text('Record  ${_records[camp] ?? 0}/5', style: _display(15)),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('$_goals / 5 buts', style: _display(23)),
                  Row(
                    children: List.generate(5, (i) {
                      final result = i < _shots.length ? _shots[i] : null;
                      return Padding(
                        padding: const EdgeInsets.only(left: 5),
                        child: Icon(
                          result?.icon ?? Icons.circle_outlined,
                          size: 18,
                          color: result?.color ?? Colors.white30,
                          semanticLabel: result?.label ?? 'Tir à jouer',
                        ),
                      );
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: AspectRatio(
                  aspectRatio: _pitchSize.aspectRatio,
                  child: LayoutBuilder(
                    builder: (context, limits) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: _shooting || done ? null : (event) {
                        final point = Offset(
                          event.localPosition.dx * _pitchSize.width / limits.maxWidth,
                          event.localPosition.dy * _pitchSize.height / limits.maxHeight,
                        );
                        if (!_goal.inflate(26).contains(point)) return;
                        _field.aimAt(point);
                        setState(() {});
                      },
                      child: CustomPaint(
                        painter: _DuelPainter(_field),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (last != null && !_shooting && !_field.hasAim)
                _TouchlineReaction(camp: camp, result: last),
              if (done) ...[
                Text(
                  _goals == 5 ? 'CARTON PLEIN !' : 'SÉANCE TERMINÉE',
                  style: _display(25, color: camp.color),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => _start(camp),
                  icon: const Icon(Icons.replay),
                  label: const Text('Rejouer'),
                ),
                TextButton(
                  onPressed: () {
                    _ticker.stop();
                    setState(() => _camp = null);
                  },
                  child: const Text('Changer de camp'),
                ),
              ] else ...[
                Text(
                  _shooting ? 'Le tir est parti…'
                      : _field.hasAim ? 'Attends l’ouverture et frappe !'
                      : last == null ? 'Touche la cage pour viser.'
                      : '${last.label}  •  Vise pour le prochain tir.',
                  style: TextStyle(color: last?.color ?? Colors.white70),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: camp.color,
                    foregroundColor: _navy,
                    minimumSize: const Size.fromHeight(50),
                  ),
                  onPressed: !_shooting && _field.hasAim ? _shoot : null,
                  icon: const Icon(Icons.sports_soccer),
                  label: Text('Frapper  ·  Tir ${_shots.length + 1}/5'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

TextStyle _display(double size, {Color? color}) => TextStyle(
  fontSize: size,
  color: color,
  letterSpacing: -0.35,
  fontWeight: FontWeight.w900,
  height: 1.06,
);

class _DuelTag extends StatelessWidget {
  const _DuelTag(this.label, {this.color = _blue});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        color: color.withValues(alpha: 0.14),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            letterSpacing: 1.4,
            fontSize: 12,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    ),
  );
}

class _TouchlineReaction extends StatelessWidget {
  const _TouchlineReaction({required this.camp, required this.result});
  final _Camp camp;
  final _Result result;

  @override
  Widget build(BuildContext context) {
    final happy = result == _Result.goal;
    final asset = camp == _Camp.marseille ? 'gauche' : 'droit';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            height: 61,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: 138,
                maxWidth: 138,
                minHeight: 122,
                maxHeight: 122,
                child: Transform.translate(
                  offset: Offset(happy ? -46.0 : -92.0, happy ? -61.0 : 0.0),
                  child: Image.asset(
                    'assets/images/mascotte_twiix_${asset}_motion.webp',
                    fit: BoxFit.fill,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              happy ? 'Bien joué, ZIN !'
                  : result == _Result.save ? 'Il avait lu ton tir !'
                  : 'Tout près du cadre !',
              style: _display(16, color: result.color),
            ),
          ),
        ],
      ),
    );
  }
}

class _DuelField extends ChangeNotifier {
  _DuelField(this.onShot);
  final ValueChanged<_Result> onShot;

  static const kickAt = 0.53;
  static const arrival = 1.06;
  static const finish = 1.88;
  _Camp camp = _Camp.marseille;
  double clock = 0;
  double time = 0;
  Offset? aim;
  Offset target = _goal.center;
  _Result? outcome;
  _Result? feedback;
  double fromX = 180;
  double diveX = 180;
  double diveSide = 1;
  bool active = false;

  bool get hasAim => aim != null;
  double get roamingX => 180 + 74 * math.sin(clock * 2.55);
  double get flight => _unit((time - kickAt) / (arrival - kickAt));
  double get dive => _smooth(_unit((time - 0.68) / 0.38));

  void reset(_Camp selection) {
    camp = selection;
    clock = 0;
    time = 0;
    aim = null;
    feedback = null;
    active = false;
    notifyListeners();
  }

  void aimAt(Offset point) {
    if (active) return;
    aim = point;
    feedback = null;
    notifyListeners();
  }

  void shoot(int attempt) {
    if (active || aim == null) return;
    target = aim!;
    fromX = roamingX;
    final dx = target.dx - fromX;
    diveSide = dx >= 0 ? 1 : -1;
    final reach = 34 + attempt * 3.5;
    diveX = (fromX + dx.clamp(-reach, reach) * 0.81)
        .clamp(_goal.left + 19, _goal.right - 19).toDouble();
    final band = Rect.fromCenter(
      center: Offset(diveX + diveSide * 15, 137),
      width: 56,
      height: 68,
    );
    final mouth = _goal.deflate(6);
    outcome = !mouth.contains(target) ? _Result.miss
        : band.contains(target) ? _Result.save
        : _Result.goal;
    feedback = null;
    aim = null;
    time = 0;
    active = true;
    notifyListeners();
  }

  void step(double dt) {
    if (!active) {
      clock += dt;
    } else {
      time += dt;
      if (time >= arrival) feedback = outcome;
      if (time >= finish) {
        active = false;
        onShot(outcome!);
      }
    }
    notifyListeners();
  }
}

class _DuelPainter extends CustomPainter {
  _DuelPainter(this.field) : super(repaint: field);
  final _DuelField field;

  static const _white = Color(0xFFF0FBFF);
  static const _grass = Color(0xFF14664C);
  static const _boots = Color(0xFF111827);
  static const _skin = Color(0xFFD89C72);
  final _paint = Paint()..strokeCap = StrokeCap.round;

  void _line(Canvas c, Offset a, Offset b, Color color, double width) {
    c.drawLine(a, b, _paint..color = color..strokeWidth = width);
  }

  void _oval(Canvas c, Offset p, double w, double h, Color color) {
    c.drawOval(Rect.fromCenter(center: p, width: w, height: h), _paint..color = color);
  }

  void _part(Canvas c, Offset joint, Offset elbow, Offset tip, Color color,
      {double thickness = 7, bool isLeg = false}) {
    _line(c, joint, elbow, color, thickness);
    _line(c, elbow, tip, isLeg ? _white : _skin, thickness - 1.5);
    _oval(c, tip, isLeg ? thickness + 4 : 5.5, isLeg ? 4.5 : 5.5,
        isLeg ? _boots : _skin);
  }

  void _athlete(
    Canvas c,
    Offset hip, {
    required Color jersey,
    required double scale,
    required double tilt,
    required Offset frontKnee,
    required Offset frontFoot,
    required Offset rearKnee,
    required Offset rearFoot,
    required Offset frontElbow,
    required Offset frontHand,
    required Offset rearElbow,
    required Offset rearHand,
    required bool keeper,
  }) {
    c.save();
    c.translate(hip.dx, hip.dy);
    c.rotate(tilt);
    c.scale(scale);
    const shoulder = Offset(0, -22);
    _part(c, const Offset(-3, 0), rearKnee, rearFoot, const Color(0xFF1C2844),
        isLeg: true);
    _part(c, shoulder, rearElbow, rearHand, jersey, thickness: 6);
    _part(c, const Offset(3, 0), frontKnee, frontFoot, const Color(0xFF28354E),
        isLeg: true);
    final body = Path()
      ..moveTo(-11, -23)..lineTo(10, -23)..lineTo(7, 1)
      ..lineTo(-7, 1)..close();
    c.drawPath(body, _paint..color = jersey);
    _line(c, const Offset(-2, -21), const Offset(-2, -6), _white, 2);
    _part(c, const Offset(8, -20), frontElbow, frontHand, jersey, thickness: 7);
    if (keeper) {
      _oval(c, frontHand, 7, 6, _white);
      _oval(c, rearHand, 7, 6, _white);
    }
    _oval(c, const Offset(0, -30), 16, 17, _skin);
    _oval(c, const Offset(-1, -35), 16, 8, const Color(0xFF342828));
    _oval(c, const Offset(5, -29), 2, 2, _boots);
    c.restore();
  }

  void _drawPitch(Canvas c) {
    const sky = Rect.fromLTWH(0, 0, 360, 113);
    c.drawRect(sky, Paint()..shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF10172B), Color(0xFF365171)],
    ).createShader(sky));
    for (final x in [22.0, 338.0]) {
      final glow = Rect.fromCircle(center: Offset(x, 23), radius: 44);
      c.drawOval(glow, Paint()..shader = const RadialGradient(
        colors: [Color(0x99D9F5FF), Color(0x00D9F5FF)],
      ).createShader(glow));
      _line(c, Offset(x, 27), Offset(x, 76), const Color(0xFF667899), 2);
      for (var i = -1; i <= 1; i++) {
        _oval(c, Offset(x + i * 6, 22), 5, 3, _white);
      }
    }
    c.drawRect(const Rect.fromLTWH(0, 47, 360, 63), _paint..color = _navy);
    for (var row = 0; row < 5; row++) {
      for (var col = 0; col < 43; col++) {
        final seed = row * 11 + col * 19;
        final color = seed % 8 == 0 ? field.camp.color : const Color(0xFF65758E);
        final wave = math.sin(field.clock * 3 + col * 0.2);
        _oval(c, Offset(4 + col * 8.4, 53 + row * 8 + wave), 3, 3,
            color.withValues(alpha: 0.45 + (seed % 4) * 0.10));
      }
    }
    c.drawRect(const Rect.fromLTWH(0, 92, 360, 258), _paint..color = _grass);
    const mowing = Color(0xFF1C7655);
    for (final band in [const Rect.fromLTWH(0, 112, 360, 21),
      const Rect.fromLTWH(0, 158, 360, 38), const Rect.fromLTWH(0, 243, 360, 54)]) {
      c.drawRect(band, _paint..color = mowing);
    }
    const marking = Color(0xAAE9F7D7);
    _line(c, const Offset(7, 233), const Offset(353, 233), marking, 1.5);
    _line(c, const Offset(7, 233), const Offset(42, 137), marking, 1.5);
    _line(c, const Offset(353, 233), const Offset(318, 137), marking, 1.5);
    _line(c, const Offset(42, 137), const Offset(318, 137), marking, 1.5);
    c.drawArc(const Rect.fromLTWH(110, 211, 140, 48), 0, math.pi, false,
        Paint()..color = marking..style = PaintingStyle.stroke..strokeWidth = 1.5);
    _oval(c, _ballSpot + const Offset(0, 5), 10, 4, marking);
  }

  void _drawNet(Canvas c) {
    final pulse = field.active && field.feedback == _Result.goal
        ? math.sin((field.time - _DuelField.arrival) * 24) *
            (1 - _unit((field.time - _DuelField.arrival) / 0.5)) * 6
        : 0.0;
    c.drawRect(_goal, _paint..color = const Color(0x28202A36));
    for (var x = _goal.left + 12; x < _goal.right; x += 12) {
      final shift = pulse * math.exp(-math.pow((x - field.target.dx) / 64, 2));
      final strand = Path()
        ..moveTo(x, _goal.top)
        ..quadraticBezierTo(x + shift, _goal.center.dy, x, _goal.bottom);
      c.drawPath(strand, Paint()
        ..color = const Color(0x76E6F5F6)..style = PaintingStyle.stroke
        ..strokeWidth = 0.8);
    }
    for (var y = _goal.top + 10; y < _goal.bottom; y += 10) {
      _line(c, Offset(_goal.left, y), Offset(_goal.right, y),
          const Color(0x64E6F5F6), 0.8);
    }
  }

  void _keeper(Canvas c) {
    final recovery = field.active
        ? _smooth(_unit((field.time - 1.35) / 0.49))
        : 0.0;
    final d = field.active ? field.dive * (1 - recovery) : 0.0;
    final side = field.diveSide;
    final run = math.sin(field.clock * 15);
    final x = field.active ? _mix(field.fromX, field.diveX, d) : field.roamingX;
    final landing = field.active
        ? _unit((field.time - _DuelField.arrival) / 0.28) * (1 - recovery)
        : 0.0;
    final y = 151 - math.sin(d * math.pi * 0.80) * 14 + landing * 11;
    _oval(c, Offset(x, 175), 37 + d * 18, 6, const Color(0x550C1F2E));
    _athlete(
      c, Offset(x, y),
      jersey: const Color(0xFFF6BC4C),
      scale: 0.91,
      tilt: d * side * 1.15,
      frontKnee: Offset(10 - d * 5, 10 + d * 3),
      frontFoot: Offset(12 + run * (1 - d) * 3, 24),
      rearKnee: Offset(-10 + d * 6, 11),
      rearFoot: Offset(-13 - run * (1 - d) * 3, 23 - d * 5),
      frontElbow: Offset(16 * (1 - d) + side * 18 * d, -14 - d * 7),
      frontHand: Offset(22 * (1 - d) + side * 29 * d, -11 - d * 14),
      rearElbow: Offset(-16 * (1 - d) + side * 11 * d, -14 - d * 7),
      rearHand: Offset(-22 * (1 - d) + side * 23 * d, -10 - d * 18),
      keeper: true,
    );
  }

  void _shooter(Canvas c) {
    final t = field.active ? field.time : 0.0;
    final step = _unit(t / _DuelField.kickAt);
    final force = _unit(1 - (t - _DuelField.kickAt).abs() / 0.21);
    final recovery = _smooth(_unit((t - 0.76) / 0.47));
    final stride = math.sin(step * 3 * math.pi);
    final pump = 1 - force;
    final x = _mix(118, 163, _ease(step)) + recovery * 8;
    final y = _mix(307, 276, step)
        - math.sin(step * math.pi) * stride.abs() * 7;
    _oval(c, Offset(x, y + 24), 42, 9, const Color(0x55091D1B));
    _athlete(
      c, Offset(x, y),
      jersey: field.camp.color,
      scale: 1.28 - step * 0.14,
      tilt: 0.1 + force * 0.34 - recovery * 0.14,
      frontKnee: Offset(5 + stride * 13 * pump + force * 10, 11 - force * 6),
      frontFoot: Offset(6 + stride * 15 * pump + force * 23, 23 - force * 17),
      rearKnee: Offset(-8 - stride * 12 * pump, 11),
      rearFoot: Offset(-9 - stride * 16 * pump, 24 - math.max(0.0, stride) * 8 * pump),
      frontElbow: Offset(13 - stride * 8 * pump, -11),
      frontHand: Offset(19 - stride * 12 * pump - force * 6, -12 - recovery * 9),
      rearElbow: Offset(-12 + stride * 8, -11),
      rearHand: Offset(-18 + stride * 9, -13 - force * 6),
      keeper: false,
    );
  }

  Offset _ballAt(double t) {
    final p = _ease(t);
    return Offset.lerp(_ballSpot, field.target, p)!
        .translate(0, -math.sin(t * math.pi) * 31);
  }

  void _ball(Canvas c) {
    final f = field.active ? field.flight : 0.0;
    var at = _ballAt(f);
    var radius = _mix(7, 4.1, f);
    if (field.active && f >= 1) {
      final after = _unit((field.time - _DuelField.arrival) / 0.48);
      if (field.outcome == _Result.save) {
        at += Offset(field.diveSide * after * 35, after * 36 - math.sin(after * math.pi) * 13);
      } else if (field.outcome == _Result.miss) {
        at += Offset((field.target.dx - 180) * after * 0.32, -after * 24);
        radius *= 1 - after * 0.58;
      } else {
        at += Offset(0, after * 23);
      }
    }
    if (f > 0 && f < 1) {
      for (var i = 3; i >= 1; i--) {
        _oval(c, _ballAt(_unit(f - i * 0.036)), radius * (1.9 - i * 0.32),
            radius * (1.9 - i * 0.32), _white.withValues(alpha: 0.42 / i));
      }
    }
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(f * 22 + (field.active && f >= 1 ? field.time * 8 : 0));
    c.drawCircle(Offset.zero, radius, _paint..color = _white);
    for (var i = 0; i < 5; i++) {
      final angle = i * math.pi * 2 / 5;
      _oval(c, Offset(math.cos(angle), math.sin(angle)) * (radius * 0.66),
          radius * 0.42, radius * 0.42, _boots);
    }
    _oval(c, Offset.zero, radius * 0.52, radius * 0.52, _boots);
    c.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / _pitchSize.width, size.height / _pitchSize.height);
    _drawPitch(canvas);
    _drawNet(canvas);
    _keeper(canvas);
    _line(canvas, _goal.topLeft, _goal.topRight, _white, 5);
    _line(canvas, _goal.topLeft, _goal.bottomLeft, _white, 5);
    _line(canvas, _goal.topRight, _goal.bottomRight, _white, 5);
    _shooter(canvas);
    _ball(canvas);
    final aim = field.aim;
    if (aim != null) {
      final targetColor = _goal.deflate(6).contains(aim) ? _white : _red;
      canvas.drawCircle(aim, 9, Paint()
        ..color = targetColor..style = PaintingStyle.stroke..strokeWidth = 1.7);
      _line(canvas, aim.translate(-13, 0), aim.translate(-5, 0), targetColor, 1.4);
      _line(canvas, aim.translate(5, 0), aim.translate(13, 0), targetColor, 1.4);
    }
    final feedback = field.feedback;
    if (feedback != null) {
      final label = TextPainter(
        text: TextSpan(text: feedback.label, style: _display(24, color: feedback.color)),
        textDirection: TextDirection.ltr,
      )..layout();
      final badge = Rect.fromCenter(
        center: const Offset(180, 205), width: label.width + 30, height: 37,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(badge, const Radius.circular(14)),
          _paint..color = _navy.withValues(alpha: 0.91));
      label.paint(canvas, Offset(180 - label.width / 2, 205 - label.height / 2));
      label.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DuelPainter oldDelegate) => oldDelegate.field != field;
}
