part of 'twiix_duel_game.dart';

const _shotYellow = Color(0xFFFFC964);

class _DuelShotControl extends StatefulWidget {
  const _DuelShotControl({
    super.key,
    required this.field,
    required this.strike,
    required this.color,
    required this.shotNumber,
    required this.onShoot,
  });

  final _DuelField field;
  final DuelStrike strike;
  final Color color;
  final int shotNumber;
  final VoidCallback onShoot;

  @override
  State<_DuelShotControl> createState() => _DuelShotControlState();
}

class _DuelShotControlState extends State<_DuelShotControl> {
  int? _powerPointer;
  Offset? _powerOrigin;

  _DuelField get field => widget.field;

  Widget _button(String text, IconData icon, VoidCallback callback) =>
      FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: widget.color,
          foregroundColor: _navy,
          minimumSize: const Size.fromHeight(46),
        ),
        onPressed: callback,
        icon: Icon(icon),
        label: Text(text),
      );

  Widget _meter(
    double value,
    double center,
    double halfWidth, {
    bool fill = false,
  }) => CustomPaint(
    painter: _DuelMeterPainter(value, center, halfWidth, fill),
    child: const SizedBox(height: 18, width: double.infinity),
  );

  Widget _normal() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _meter(
        field.charge,
        DuelStrike.timingCenter,
        DuelStrike.normal.timingHalfWidth(field.stage),
      ),
      const SizedBox(height: 4),
      _button(
        'Frapper · Tir ${widget.shotNumber}',
        DuelStrike.normal.icon,
        widget.onShoot,
      ),
    ],
  );

  Widget _panenka() {
    final armed = field.lob.armed;
    final signal = field.lobSignal;
    final (label, color, icon) = !armed
        ? (
            'Prépare ta feinte',
            DuelStrike.panenka.trail,
            Icons.visibility_outlined,
          )
        : switch (signal) {
            DuelLobSignal.waiting => (
              'Attends…',
              _shotYellow,
              Icons.hourglass_top_rounded,
            ),
            DuelLobSignal.open => (
              'MAINTENANT !',
              const Color(0xFF80FFA2),
              Icons.flash_on_rounded,
            ),
            DuelLobSignal.late => (
              'Signal passé',
              _red,
              Icons.timer_off_outlined,
            ),
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color, size: 16),
                  const SizedBox(width: 7),
                  Text(label, style: _display(13, color: color)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        _button(
          armed ? 'Piquer le ballon' : 'Feinter',
          DuelStrike.panenka.icon,
          armed ? widget.onShoot : field.feint,
        ),
        if (armed && signal == DuelLobSignal.late)
          Align(
            alignment: Alignment.center,
            child: TextButton(
              onPressed: field.feint,
              child: const Text('Rejouer la feinte'),
            ),
          ),
      ],
    );
  }

  Widget _power() {
    final challenge = field.power;
    final charging = challenge.charging;
    final inZone = charging && challenge.hitsWindow(field.stage);
    final label = challenge.overcharged
        ? 'Trop chargé !'
        : inZone
        ? 'Relâche maintenant !'
        : charging
        ? 'Charge en cours…'
        : 'Maintiens pour charger';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _meter(
          challenge.value,
          DuelPowerChallenge.center,
          challenge.halfWidth(field.stage),
          fill: true,
        ),
        const SizedBox(height: 5),
        Semantics(
          button: true,
          label: charging
              ? 'Relâcher le tir puissant'
              : 'Charger le tir puissant',
          onTap: () => charging ? widget.onShoot() : field.beginPower(),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if (_powerPointer != null) return;
              _powerPointer = event.pointer;
              _powerOrigin = event.position;
              field.beginPower();
            },
            onPointerMove: (event) {
              if (event.pointer != _powerPointer) return;
              if ((event.position - _powerOrigin!).distance > 24) {
                _powerPointer = null;
                _powerOrigin = null;
                field.cancelChallenge();
              }
            },
            onPointerUp: (event) {
              if (event.pointer != _powerPointer) return;
              _powerPointer = null;
              _powerOrigin = null;
              if (field.power.charging) widget.onShoot();
            },
            onPointerCancel: (event) {
              if (event.pointer != _powerPointer) return;
              _powerPointer = null;
              _powerOrigin = null;
              field.cancelChallenge();
            },
            child: ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: inZone ? _shotYellow : widget.color,
                  borderRadius: BorderRadius.circular(27),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 46),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.bolt_rounded, color: _navy, size: 21),
                      const SizedBox(width: 5),
                      Text(label, style: _display(14, color: _navy)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _curl() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, limits) {
          const height = 97.0;
          math.Point<double> point(Offset p) =>
              math.Point(p.dx / limits.maxWidth, p.dy / height);
          return Semantics(
            label: 'Courbe de tir. Glisse de l’anneau 1 au 4, puis relâche.',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (event) =>
                  field.beginCurl(point(event.localPosition)),
              onHorizontalDragUpdate: (event) =>
                  field.moveCurl(point(event.localPosition)),
              onHorizontalDragEnd: (_) {
                if (field.curl.tracing) widget.onShoot();
              },
              onHorizontalDragCancel: field.cancelChallenge,
              child: CustomPaint(
                painter: _DuelCurlPainter(
                  field.curlGates,
                  List.of(field.curl.trail),
                  field.curl.reached,
                  field.curl.radius(field.stage),
                ),
                child: const SizedBox(height: height, width: double.infinity),
              ),
            ),
          );
        },
      ),
      const SizedBox(height: 4),
      Text(
        field.curl.completed
            ? 'Courbe réussie · relâche pour tirer'
            : '${field.curl.reached} / 4 anneaux',
        textAlign: TextAlign.center,
        style: _display(12, color: DuelStrike.curl.trail),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: field,
    builder: (context, _) => switch (widget.strike) {
      DuelStrike.normal => _normal(),
      DuelStrike.panenka => _panenka(),
      DuelStrike.power => _power(),
      DuelStrike.curl => _curl(),
      DuelStrike.superShot => const SizedBox.shrink(),
    },
  );
}

class _DuelMeterPainter extends CustomPainter {
  const _DuelMeterPainter(this.value, this.center, this.half, this.fill);
  final double value;
  final double center;
  final double half;
  final bool fill;

  @override
  void paint(Canvas canvas, Size size) {
    final bar = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 3, size.width, size.height - 6),
      const Radius.circular(7),
    );
    canvas.drawRRect(bar, Paint()..color = const Color(0xFF29354A));
    canvas.save();
    canvas.clipRRect(bar);
    final travel = size.width - 6;
    if (fill) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, 3 + travel * value, size.height),
        Paint()..color = const Color(0xFF2787B0),
      );
    }
    canvas.drawRect(
      Rect.fromLTWH(
        3 + travel * (center - half),
        0,
        travel * half * 2,
        size.height,
      ),
      Paint()..color = _shotYellow,
    );
    canvas.restore();
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(3 + value * travel, size.height / 2),
          width: 5,
          height: size.height,
        ),
        const Radius.circular(3),
      ),
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_DuelMeterPainter oldDelegate) =>
      value != oldDelegate.value ||
      center != oldDelegate.center ||
      half != oldDelegate.half ||
      fill != oldDelegate.fill;
}

class _DuelCurlPainter extends CustomPainter {
  const _DuelCurlPainter(this.gates, this.trail, this.reached, this.radius);
  final List<math.Point<double>> gates;
  final List<math.Point<double>> trail;
  final int reached;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    const green = Color(0xFF80FFA2);
    Offset pos(math.Point<double> point) =>
        Offset(point.x * size.width, point.y * size.height);
    final nodes = gates.map(pos).toList();
    final frame = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(12),
    );
    canvas.drawRRect(frame, Paint()..color = const Color(0xFF18263B));
    canvas.save();
    canvas.clipRRect(frame);
    final guide = Path()..moveTo(nodes.first.dx, nodes.first.dy);
    for (var i = 1; i < nodes.length - 1; i++) {
      final a = nodes[i];
      final b = (a + nodes[i + 1]) / 2;
      guide.quadraticBezierTo(a.dx, a.dy, b.dx, b.dy);
    }
    guide.lineTo(nodes.last.dx, nodes.last.dy);
    canvas.drawPath(
      guide,
      Paint()
        ..color = green.withValues(alpha: .25)
        ..strokeWidth = 4
        ..style = PaintingStyle.stroke,
    );
    if (trail.length > 1) {
      canvas.drawPoints(
        ui.PointMode.polygon,
        trail.map(pos).toList(),
        Paint()
          ..color = green
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
    for (final (i, center) in nodes.indexed) {
      final color = i < reached
          ? green
          : i == reached
          ? _shotYellow
          : Colors.white54;
      final rx = radius * size.width / 3;
      final ry = radius * size.height;
      final ring = Rect.fromCenter(
        center: center,
        width: 2 * rx,
        height: 2 * ry,
      );
      canvas.drawOval(ring, Paint()..color = const Color(0xFF18263B));
      canvas.drawOval(
        ring,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = i == reached ? 2.4 : 1.5,
      );
      final label = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: _display(11, color: color),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, center - Offset(label.width / 2, label.height / 2));
      label.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DuelCurlPainter oldDelegate) =>
      reached != oldDelegate.reached ||
      radius != oldDelegate.radius ||
      !listEquals(gates, oldDelegate.gates) ||
      !listEquals(trail, oldDelegate.trail);
}
