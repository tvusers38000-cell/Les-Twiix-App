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
    required this.rear,
    required this.onEquip,
  });

  final _DuelKit selected;
  final int bestStreak;
  final Map<_DuelKit, int> progress;
  final ui.Image? gauche;
  final ui.Image? droit;
  final ui.Image? rear;
  final Future<void> Function(_DuelKit) onEquip;

  @override
  State<_DuelWardrobePage> createState() => _DuelWardrobePageState();
}

class _DuelWardrobePageState extends State<_DuelWardrobePage> {
  final _sprites = <String, ui.Image>{};
  late _DuelKit _selected;
  _Camp _camp = _Camp.marseille;
  bool _equipping = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.selected;
    for (final (key, image) in [
      ('gauche', widget.gauche),
      ('droit', widget.droit),
      ('rear', widget.rear),
    ]) {
      if (image != null) _sprites[key] = image.clone();
    }
    unawaited(_loadSprites());
  }

  Future<void> _loadSprites() async {
    for (final kit in _DuelKit.values.skip(1)) {
      if (!mounted) return;
      try {
        if (kit.hasMatchAtlas) {
          final atlas = await _decodeMatchAtlas(kit);
          if (!mounted) {
            atlas.dispose();
            return;
          }
          setState(() => _sprites['match-${kit.name}'] = atlas);
          continue;
        }

        for (final key in ['gauche', 'droit', 'rear']) {
          if (!mounted) return;
          final source = _sprites[key]?.clone();
          if (source == null) continue;
          try {
            final atlas = await _makeKit(source, kit, rear: key == 'rear');
            if (atlas == null) continue;
            if (!mounted) {
              atlas.dispose();
              return;
            }
            setState(() => _sprites['$key-${kit.name}'] = atlas);
          } finally {
            source.dispose();
          }
        }
      } catch (error) {
        debugPrint('Vestiaire du Duel : sprites indisponibles : $error');
      }
    }
  }

  Map<String, ui.Image> _artFor(_DuelKit kit) {
    final entries = <String, ui.Image>{};
    void include(String key) {
      final image = _sprites[key];
      if (image != null) entries[key] = image;
    }

    if (kit.hasMatchAtlas) {
      include('match-${kit.name}');
    } else if (kit == _DuelKit.original) {
      include(_camp.atlas);
      include('rear');
    } else {
      include('${_camp.atlas}-${kit.name}');
      include('rear-${kit.name}');
    }
    return entries;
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
    for (final image in _sprites.values) {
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
            const SizedBox(height: 15),
            Center(
              child: SegmentedButton<_Camp>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: _Camp.marseille,
                    label: Text('Twiix Gauche'),
                  ),
                  ButtonSegment(value: _Camp.paris, label: Text('Twiix Droit')),
                ],
                selected: {_camp},
                onSelectionChanged: (selection) {
                  if (selection.first != _camp)
                    setState(() => _camp = selection.first);
                },
              ),
            ),
            const SizedBox(height: 7),
            const Text(
              'Touche un personnage pour l’animer.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 11),
            ),
            const SizedBox(height: 15),
            LayoutBuilder(
              builder: (context, bounds) {
                const gap = 10.0;
                final twoColumns =
                    bounds.maxWidth >= 304 &&
                    MediaQuery.textScalerOf(context).scale(16) <= 21;
                Widget card(_DuelKit kit) => _DuelWardrobeCard(
                  kit: kit,
                  art: _artFor(kit),
                  camp: _camp,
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
    required this.art,
    required this.camp,
    required this.progress,
    required this.equipped,
    required this.busy,
    required this.onEquip,
  });
  final _DuelKit kit;
  final Map<String, ui.Image> art;
  final _Camp camp;
  final int progress;
  final bool equipped;
  final bool busy;
  final VoidCallback onEquip;

  @override
  Widget build(BuildContext context) {
    final unlocked = progress >= kit.requirement;
    final radius = BorderRadius.circular(20);
    final accent = equipped ? _collectionPink : kit.tint;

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
                  child: art.isEmpty
                      ? Icon(kit.icon, color: kit.tint, size: 44)
                      : _DuelCostumePreview(
                          key: ValueKey(camp),
                          kit: kit,
                          camp: camp,
                          art: art,
                        ),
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

class _DuelCostumePreview extends StatefulWidget {
  const _DuelCostumePreview({
    super.key,
    required this.kit,
    required this.camp,
    required this.art,
  });
  final _DuelKit kit;
  final _Camp camp;
  final Map<String, ui.Image> art;

  @override
  State<_DuelCostumePreview> createState() => _DuelCostumePreviewState();
}

class _DuelCostumePreviewState extends State<_DuelCostumePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _preview = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 790),
    value: 1,
  );

  @override
  void dispose() {
    _preview.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: '${widget.camp.twiix} en tenue ${widget.kit.label}',
      button: !reduceMotion,
      child: InkWell(
        onTap: reduceMotion ? null : () => _preview.forward(from: 0),
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _DuelCostumePainter(
              widget.kit,
              widget.camp,
              widget.art,
              _preview,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

class _DuelCostumePainter extends CustomPainter {
  _DuelCostumePainter(this.kit, this.camp, this.art, this.progress)
    : super(repaint: progress);

  final _DuelKit kit;
  final _Camp camp;
  final Map<String, ui.Image> art;
  final Animation<double> progress;
  final _DuelField _previewField = _DuelField((_) {}, () {}, (_) {});

  @override
  void paint(Canvas canvas, Size size) {
    _previewField
      ..kit = kit
      ..camp = camp
      ..active = true
      ..time = 0.79 * progress.value;
    _previewField.art
      ..clear()
      ..addAll(art);
    final scale = math.min(size.width / 144, size.height / 137);
    // Track the striker through the approach to keep the actual match pose
    // large enough to inspect on narrow portrait screens.
    final step = _unit(_previewField.time / _previewField.kickAt);
    final recovery = _smooth(
      _unit((_previewField.time - _previewField.kickAt - .14) / .47),
    );
    final focus = Offset(
      _mix(118, 163, _ease(step)) + recovery * 8,
      _mix(307, 276, step) + 24,
    );
    canvas.save();
    canvas.translate(size.width * .49, size.height * .90);
    canvas.scale(scale);
    canvas.translate(-focus.dx, -focus.dy);
    _DuelPainter(_previewField)._shooter(canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DuelCostumePainter previous) =>
      previous.kit != kit || previous.camp != camp || previous.art != art;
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
