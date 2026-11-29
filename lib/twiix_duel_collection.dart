part of 'twiix_duel_game.dart';

const _collectionBackground = Color(0xFF0B0A10);
const _collectionCard = Color(0xFF15141B);
const _collectionPink = Color(0xFFFF2B87);

class _DuelWardrobePage extends StatefulWidget {
  const _DuelWardrobePage({
    required this.selected,
    required this.bestStreak,
    required this.progress,
    required this.gauche,
    required this.droit,
    required this.onEquip,
  });

  final _DuelKit selected;
  final int bestStreak;
  final Map<_DuelKit, int> progress;
  final ui.Image? gauche;
  final ui.Image? droit;
  final Future<void> Function(_DuelKit) onEquip;

  @override
  State<_DuelWardrobePage> createState() => _DuelWardrobePageState();
}

class _DuelWardrobePageState extends State<_DuelWardrobePage> {
  final _portraits = <_DuelKit, ui.Image>{};
  late _DuelKit _selected;
  bool _equipping = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.selected;
    unawaited(_loadPortraits());
  }

  Future<void> _loadPortraits() async {
    final gauche = widget.gauche?.clone();
    final droit = widget.droit?.clone();
    try {
      for (final kit in _DuelKit.values) {
        if (!mounted) return;
        if (kit.hasIllustration) continue;
        final source = kit == _DuelKit.minuit
            ? droit ?? gauche
            : gauche ?? droit;
        if (source == null) continue;
        try {
          final image = await _makePortrait(source, kit);
          if (!mounted) {
            image.dispose();
            return;
          }
          setState(() => _portraits[kit] = image);
        } catch (error) {
          debugPrint('Vestiaire du Duel : portrait indisponible : $error');
        }
      }
    } finally {
      gauche?.dispose();
      droit?.dispose();
    }
  }

  Future<ui.Image> _makePortrait(ui.Image source, _DuelKit kit) async {
    final sourceRect = _atlasCell(source, 0);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final width = (224 * sourceRect.width / sourceRect.height).round();
    canvas.drawImageRect(
      source,
      sourceRect,
      Rect.fromLTWH(0, 0, width.toDouble(), 224),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    late final ui.Image base;
    try {
      base = await picture.toImage(width, 224);
    } finally {
      picture.dispose();
    }
    if (kit == _DuelKit.original) return base;
    try {
      final dyed = await _makeKit(base, kit, rear: false, portrait: true);
      if (dyed == null) return base;
      base.dispose();
      return dyed;
    } catch (_) {
      base.dispose();
      rethrow;
    }
  }

  Future<void> _equip(_DuelKit kit) async {
    if (_equipping || _selected == kit) return;
    setState(() {
      _selected = kit;
      _equipping = true;
    });
    try {
      await widget.onEquip(kit);
    } finally {
      if (mounted) setState(() => _equipping = false);
    }
  }

  @override
  void dispose() {
    for (final image in _portraits.values) {
      image.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _collectionBackground,
      appBar: AppBar(
        title: const Text('Vestiaire'),
        backgroundColor: const Color(0xFF07060A),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 22, 14, 26),
          children: [
            Text('VESTIAIRE', textAlign: TextAlign.center, style: _display(30)),
            const SizedBox(height: 12),
            const Text(
              'Choisis la tenue de ton tireur',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white60,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _collectionCard,
                  border: Border.all(color: Colors.white12),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  child: Text(
                    'RECORD  ${widget.bestStreak} ${widget.bestStreak == 1 ? 'BUT' : 'BUTS'}',
                    style: _display(15, color: _collectionPink),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            LayoutBuilder(
              builder: (context, bounds) {
                const gap = 10.0;
                final twoColumns =
                    bounds.maxWidth >= 304 &&
                    MediaQuery.textScalerOf(context).scale(16) <= 21;
                Widget card(_DuelKit kit) => _DuelWardrobeCard(
                  kit: kit,
                  image: _portraits[kit],
                  progress: widget.progress[kit] ?? 0,
                  equipped: _selected == kit,
                  busy: _equipping,
                  onEquip: () => unawaited(_equip(kit)),
                );
                final kits = _DuelKit.values;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!twoColumns)
                      for (final kit in kits)
                        Padding(
                          padding: const EdgeInsets.only(bottom: gap),
                          child: card(kit),
                        )
                    else
                      for (var i = 0; i < kits.length; i += 2)
                        Padding(
                          padding: const EdgeInsets.only(bottom: gap),
                          child: IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: card(kits[i])),
                                const SizedBox(width: gap),
                                Expanded(
                                  child: i + 1 < kits.length
                                      ? card(kits[i + 1])
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                        ),
                  ],
                );
              },
            ),
            const SizedBox(height: 22),
            const Text(
              'Même frappe, autre tenue.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white54,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DuelWardrobeCard extends StatelessWidget {
  const _DuelWardrobeCard({
    required this.kit,
    required this.image,
    required this.progress,
    required this.equipped,
    required this.busy,
    required this.onEquip,
  });
  final _DuelKit kit;
  final ui.Image? image;
  final int progress;
  final bool equipped;
  final bool busy;
  final VoidCallback onEquip;

  @override
  Widget build(BuildContext context) {
    final unlocked = progress >= kit.requirement;
    final radius = BorderRadius.circular(20);
    final accent = equipped ? _collectionPink : kit.tint;
    final photo = image;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _collectionCard,
        borderRadius: radius,
        border: Border.all(
          color: equipped ? accent : Colors.white12,
          width: equipped ? 2 : 1,
        ),
        boxShadow: equipped
            ? [BoxShadow(color: accent.withValues(alpha: .24), blurRadius: 16)]
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            AspectRatio(
              aspectRatio: 1.10,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, .28),
                      radius: .76,
                      colors: [
                        kit.tint.withValues(alpha: .31),
                        const Color(0xFF101018),
                      ],
                    ),
                  ),
                  child: kit.hasIllustration
                      ? Image.asset(
                          'assets/images/duel_collection/kit_${kit.name}.webp',
                          fit: BoxFit.contain,
                          cacheWidth: 540,
                          excludeFromSemantics: true,
                          errorBuilder: (_, error, stackTrace) =>
                              Icon(kit.icon, color: kit.tint, size: 44),
                        )
                      : photo == null
                      ? Icon(kit.icon, color: kit.tint, size: 44)
                      : CustomPaint(painter: _DuelPortraitPainter(photo, kit)),
                ),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              kit.label.toUpperCase(),
              textAlign: TextAlign.center,
              style: _display(15, color: accent),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 29),
              child: Text(
                kit.description,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11,
                  height: 1.25,
                ),
              ),
            ),
            if (kit.hasMatchAtlas) ...[
              const SizedBox(height: 5),
              const Text(
                'Gauche et Droit',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (unlocked)
              SizedBox(
                height: 34,
                child: Center(
                  child: Text(
                    equipped ? 'Tenue active' : 'Tenue débloquée',
                    style: TextStyle(
                      color: accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 34),
                child: Column(
                  children: [
                    Text(
                      kit.challenge,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$progress / ${kit.requirement}',
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 7),
            FilledButton(
              onPressed: unlocked && !equipped && !busy ? onEquip : null,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(38),
                padding: const EdgeInsets.symmetric(horizontal: 3),
                backgroundColor: const Color(0xFF35303F),
                foregroundColor: Colors.white,
                disabledBackgroundColor: equipped
                    ? _collectionPink
                    : const Color(0xFF202026),
                disabledForegroundColor: equipped
                    ? _collectionBackground
                    : Colors.white38,
              ),
              child: Text(
                equipped
                    ? 'ÉQUIPÉ'
                    : unlocked
                    ? 'ÉQUIPER'
                    : 'VERROUILLÉ',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DuelPortraitPainter extends _DuelPainter {
  _DuelPortraitPainter(this.image, this.preview) : super(_portraitField);

  // The preview shares the match costume painter but never advances its clock.
  static final _portraitField = _DuelField((_) {}, () {}, (_) {});
  final ui.Image image;
  final _DuelKit preview;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 132, size.height / 127);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    final h = 116.0;
    final w = h * image.width / image.height;
    final sprite = Rect.fromLTWH(-w / 2, -h / 2, w, h);
    const head = Offset(.50, .28);
    _oval(canvas, const Offset(0, 55), 90, 13, const Color(0x7C060609));
    _kitSilhouette(canvas, sprite, head, rear: false, preview: preview);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      sprite,
      Paint()..filterQuality = FilterQuality.medium,
    );
    _kitDetails(canvas, sprite, head, rear: false, preview: preview);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DuelPortraitPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.preview != preview;
}

enum _DuelBadge {
  first(
    'Premier ZIN',
    'Marque ton premier but',
    1,
    Icons.sports_soccer_rounded,
    Color(0xFFC87A47),
  ),
  hatTrick(
    'Triplé',
    'Marque 3 buts de suite',
    3,
    Icons.bolt_rounded,
    Color(0xFFB9D5EB),
  ),
  wall(
    'Mur fissuré',
    'Marque 6 buts de suite',
    6,
    Icons.shield_outlined,
    Color(0xFFFFC761),
  ),
  legend(
    'Légende du Duel',
    'Marque 10 buts de suite',
    10,
    Icons.emoji_events_rounded,
    Color(0xFFF6AFFE),
  ),
  cool(
    'Sang-froid',
    'Marque 20 buts au total',
    20,
    Icons.track_changes_rounded,
    Color(0xFF69F3E4),
  );

  const _DuelBadge(
    this.label,
    this.challenge,
    this.goal,
    this.icon,
    this.light,
  );
  final String label;
  final String challenge;
  final int goal;
  final IconData icon;
  final Color light;
}

class _DuelBadgesPage extends StatelessWidget {
  const _DuelBadgesPage({required this.bestStreak, required this.goals});
  final int bestStreak;
  final int goals;

  @override
  Widget build(BuildContext context) {
    int progress(_DuelBadge badge) =>
        badge == _DuelBadge.cool ? goals : bestStreak;
    final unlocked = _DuelBadge.values
        .where((badge) => progress(badge) >= badge.goal)
        .length;
    return Scaffold(
      backgroundColor: _collectionBackground,
      appBar: AppBar(
        title: const Text('Badges du Duel'),
        backgroundColor: const Color(0xFF1A0912),
      ),
      body: SafeArea(
        top: false,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 25),
          itemCount: _DuelBadge.values.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(0, 2, 0, 14),
                child: Center(
                  child: Text(
                    '$unlocked / ${_DuelBadge.values.length} badges débloqués',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              );
            }
            final badge = _DuelBadge.values[index - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _DuelBadgeCard(badge: badge, progress: progress(badge)),
            );
          },
        ),
      ),
    );
  }
}

class _DuelBadgeCard extends StatelessWidget {
  const _DuelBadgeCard({required this.badge, required this.progress});
  final _DuelBadge badge;
  final int progress;

  @override
  Widget build(BuildContext context) {
    final unlocked = progress >= badge.goal;
    final current = progress.clamp(0, badge.goal).toInt();
    final accent = unlocked ? _collectionPink : badge.light;
    final radius = BorderRadius.circular(21);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(
          color: unlocked
              ? _collectionPink.withValues(alpha: .60)
              : Colors.white24,
          width: 1.5,
        ),
        borderRadius: radius,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: _collectionCard,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                alignment: Alignment.topRight,
                children: [
                  _DuelMedal(badge: badge),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: unlocked
                            ? _collectionPink
                            : const Color(0xEB1D1B28),
                        border: unlocked
                            ? null
                            : Border.all(color: Colors.white24),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              unlocked
                                  ? Icons.check_rounded
                                  : Icons.lock_rounded,
                              size: 12,
                              color: unlocked ? Colors.white : Colors.white70,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              unlocked ? 'DÉBLOQUÉ' : 'VERROUILLÉ',
                              style: TextStyle(
                                color: unlocked ? Colors.white : Colors.white70,
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 13, 15, 17),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(badge.label, style: _display(22)),
                    const SizedBox(height: 7),
                    Text(
                      badge.challenge,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 11),
                    LinearProgressIndicator(
                      value: current / badge.goal,
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(10),
                      backgroundColor: Colors.white12,
                      color: accent,
                      semanticsLabel: 'Progression : ${badge.label}',
                      semanticsValue: '$current sur ${badge.goal}',
                    ),
                    const SizedBox(height: 8),
                    Text(
                      unlocked
                          ? 'Objectif atteint'
                          : '$current / ${badge.goal} ${badge.goal == 1 ? 'but' : 'buts'}',
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.w900,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DuelMedal extends StatelessWidget {
  const _DuelMedal({required this.badge});
  final _DuelBadge badge;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1.09,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 32, 10, 2),
        child: Image.asset(
          'assets/images/duel_collection/badge_${badge.name.toLowerCase()}.webp',
          fit: BoxFit.contain,
          cacheWidth: 680,
          excludeFromSemantics: true,
          errorBuilder: (_, error, stackTrace) =>
              Icon(badge.icon, color: badge.light, size: 72),
        ),
      ),
    );
  }
}
