import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

// Keep compatibility with Flutter versions that bundle Material.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'twiix_duel_leaderboard.dart';
import 'twiix_duel_minigames.dart';
import 'twiix_duel_strikes.dart';

part 'twiix_duel_collection.dart';
part 'twiix_duel_shot_controls.dart';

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
  String get recordKey => 'twiix_duel_sudden_streak_$name';
  String get pointsKey => 'twiix_duel_sudden_points_$name';
  String get twiix => this == marseille ? 'Twiix Gauche' : 'Twiix Droit';
  String get atlas => this == marseille ? 'gauche' : 'droit';
  _Camp get rival => this == marseille ? paris : marseille;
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  late final _DuelField _field;
  Duration? _previous;
  SharedPreferences? _prefs;
  final _records = <_Camp, int>{};
  _Result? _lastResult;
  final _audio = _DuelAudio();
  final _career = _DuelCareer();
  final _leaderboard = TwiixDuelLeaderboard();
  String? _runPlayerUid;
  bool _showSelection = false;
  bool _careerReady = false;
  bool _muted = false;
  bool _foreground = true;
  bool _soundPreferenceChanged = false;
  bool get _done => _lastResult != null && _lastResult != _Result.goal;
  final _pointRecords = <_Camp, int>{};
  int _points = 0;
  int _streak = 0;
  int _lastPoints = 0;
  bool _intro = false;
  bool _loadingArt = true;
  _Camp? _camp;
  bool _shooting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _field = _DuelField(
      _finishShot,
      () => _playEffect('kick'),
      (result) => _playEffect(result.name),
    );
    _ticker = createTicker((elapsed) {
      final previous = _previous;
      _previous = elapsed;
      if (previous != null) {
        if (!_foreground) return;
        final dt = (elapsed - previous).inMicroseconds / 1000000;
        _field.step(math.min(dt, 0.05));
        if (_intro && _field.clock >= 3.25) _skipIntro();
      }
    });
    unawaited(_loadDuel());
    unawaited(_syncLeaderboard());
  }

  Future<void> _loadDuel() async {
    await _loadRecords();
    if (mounted) await _loadArt();
  }

  Future<void> _loadArt() async {
    Future<void> load(String key, String asset) async {
      try {
        final data = await rootBundle.load('assets/images/$asset');
        final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        try {
          final frame = await codec.getNextFrame();
          if (mounted) {
            _field.art[key] = frame.image;
            _field.refresh();
          } else {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } catch (error) {
        debugPrint('Duel: impossible de lire $asset : $error');
      }
    }

    await Future.wait([
      load('stadium', 'duel_stadium.webp'),
      load('rear', 'duel_shooter_rear.webp'),
      for (final camp in _Camp.values)
        load(camp.atlas, 'duel_${camp.atlas}.webp'),
    ]);
    await _prepareEquippedKits();
    if (mounted) setState(() => _loadingArt = false);
  }

  Future<void> _prepareEquippedKits() async {
    if (!mounted) return;
    final wanted = _Camp.values.map(_career.kitFor).toSet();
    final names = wanted.map((kit) => kit.name).toSet();
    for (final key in _field.art.keys.where((key) => key.contains('-')).toList()) {
      if (!names.contains(key.split('-').last)) _field.art.remove(key)?.dispose();
    }
    for (final kit in wanted) {
      if (!mounted) return;
      await _prepareKit(kit);
    }
  }

  Future<void> _prepareKit(_DuelKit kit) async {
    if (!mounted) return;
    if (kit == _DuelKit.original) return;
    if (kit.hasMatchAtlas &&
        (_field.art.containsKey('match-${kit.name}') || await _loadMatchAtlas(kit))) return;
    for (final key in ['rear', 'gauche', 'droit']) {
      if (!mounted) return;
      if (_field.art.containsKey('$key-${kit.name}')) continue;
      final source = _field.art[key];
      if (source == null) continue;
      try {
        final image = await _makeKit(source, kit, rear: key == 'rear');
        if (image == null) continue;
        if (mounted) {
          _field.art['$key-${kit.name}'] = image;
        } else {
          image.dispose();
        }
      } catch (error) {
        debugPrint('Duel: tenue indisponible : $error');
      }
    }
  }

  Future<bool> _loadMatchAtlas(_DuelKit kit) async {
    try {
      final image = await _decodeMatchAtlas(kit);
      if (!mounted) {
        image.dispose();
        return false;
      }
      _field.art['match-${kit.name}'] = image;
      return true;
    } catch (error) {
      debugPrint('Duel : sprites du costume indisponibles : $error');
      return false;
    }
  }

  Future<void> _equipKit(_Camp camp, _DuelKit kit) async {
    if (_loadingArt || !kit.allows(camp) || kit == _career.kitFor(camp)
        || !_kitUnlocked(kit)) return;
    setState(() {
      _career.equipped[camp] = kit;
      _loadingArt = true;
    });
    unawaited(_saveCareer());
    await _prepareEquippedKits();
    if (mounted) setState(() => _loadingArt = false);
  }

  void _skipIntro() {
    if (!mounted || !_intro) return;
    setState(() => _intro = false);
    _field.clock = 0;
  }

  Future<void> _loadRecords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _prefs = prefs;
      var migrated = false;
      setState(() {
        _career.restore(prefs.getString(_DuelCareer.key));
        if (!_soundPreferenceChanged) {
          _muted = prefs.getBool('twiix_duel_muted') ?? false;
        }
        for (final camp in _Camp.values) {
          _pointRecords[camp] = math.max(
            _pointRecords[camp] ?? 0, prefs.getInt(camp.pointsKey) ?? 0,
          );
          _records[camp] = math.max(
            _records[camp] ?? 0,
            prefs.getInt(camp.recordKey) ?? 0,
          );
        }
        migrated = _career.retainEarnedRewards(
          kitProgress: _kitProgress,
          bestStreak: _bestStreak,
        );
      });
      if (migrated) await _saveCareer();
      _syncMusic();
    } catch (_) {
      // A local storage failure should not interrupt the match.
    } finally {
      if (mounted) setState(() => _careerReady = true);
    }
  }

  Future<void> _syncLeaderboard({String? playerUid, int? streak}) async {
    final uid = playerUid ?? TwiixDuelLeaderboard.playerUid;
    if (uid == null) return;
    try {
      if (streak == null) {
        await _leaderboard.sync(uid);
      } else {
        await _leaderboard.submit(uid, streak);
      }
    } catch (_) {
      // The personal result stays available even if Firestore is offline.
    }
  }

  void _start(_Camp camp, {bool showIntro = true}) {
    _runPlayerUid = TwiixDuelLeaderboard.playerUid;
    setState(() {
      _camp = camp;
      _lastResult = null;
      _shooting = false;
      _points = 0;
      _streak = 0;
      _lastPoints = 0;
      _intro = showIntro;
      _field.reset(camp);
      _field.kit = _career.kitFor(camp);
    });
    if (!_ticker.isActive) {
      _previous = null;
      _ticker.start();
    }
    _syncMusic();
  }

  void _finishShot(_Result result) {
    if (!mounted) return;
    final camp = _camp!;
    final goal = result == _Result.goal;
    final nextStreak = _streak + (goal ? 1 : 0);
    final nextPoints = goal
        ? _field.shotPoints + math.min(nextStreak - 1, 12) * 25
        : 0;
    final score = _points + nextPoints;
    final newStreakRecord = goal && nextStreak > (_records[camp] ?? 0);
    final newPointsRecord = goal && score > (_pointRecords[camp] ?? 0);
    setState(() {
      _lastResult = result;
      _career.track(camp, result, nextStreak, score);
      if (goal) _career.strikes.score(_field.lastStrike);
      _streak = nextStreak;
      _lastPoints = nextPoints;
      _points = score;
      _shooting = false;
      if (newStreakRecord) _records[camp] = nextStreak;
      if (newPointsRecord) _pointRecords[camp] = score;
    });
    unawaited(_saveCareer());
    if (newStreakRecord) unawaited(_saveRecord(camp.recordKey, nextStreak));
    if (newPointsRecord) unawaited(_saveRecord(camp.pointsKey, score));
    if (!goal) {
      final uid = _runPlayerUid;
      if (uid != null && nextStreak > 0) {
        unawaited(_syncLeaderboard(playerUid: uid, streak: nextStreak));
      }
      _ticker.stop();
      _syncMusic();
    }
  }

  void _syncMusic() {
    _audio.setMusic(_foreground && !_muted);
  }

  void _playEffect(String event) {
    if (!_muted && _foreground) _audio.playEffect(event);
  }

  void _toggleAudio() {
    setState(() {
      _muted = !_muted;
      _soundPreferenceChanged = true;
    });
    if (_muted) _audio.stopEffect();
    _syncMusic();
    unawaited(_storeAudioPreference(_muted));
  }

  Future<void> _storeAudioPreference(bool muted) async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      if (mounted && _muted == muted) {
        await prefs.setBool('twiix_duel_muted', muted);
      }
    } catch (_) {
      // Keep the current session's preference.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _previous = null;
    if (!_foreground) {
      _audio.stopEffect();
      _field.cancelChallenge();
    } else {
      unawaited(_syncLeaderboard());
    }
    _syncMusic();
  }

  Future<void> _saveRecord(String key, int score) async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      if (score > (prefs.getInt(key) ?? 0)) {
        await prefs.setInt(key, score);
      }
    } catch (_) {
      // Keep the current session's score if storage is unavailable.
    }
  }

  Future<void> _saveCareer() async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      await prefs.setString(_DuelCareer.key, _career.encode());
    } catch (_) {
      // The session remains playable without local storage.
    }
  }

  void _backToHub() {
    _ticker.stop();
    _audio.stopEffect();
    setState(() {
      _camp = null;
      _intro = false;
      _showSelection = false;
    });
  }

  int get _bestStreak =>
      math.max(_records[_Camp.marseille] ?? 0, _records[_Camp.paris] ?? 0);

  Future<void> _openHubPanel(_HubPanel panel) async {
    if (panel == _HubPanel.wardrobe) {
      if (!_careerReady || _loadingArt) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _DuelWardrobePage(
          selected: {for (final camp in _Camp.values) camp: _career.kitFor(camp)},
          bestStreak: _bestStreak,
          progress: {for (final kit in _DuelKit.values) kit: _kitProgress(kit)},
          unlocked: _DuelKit.values.where(_kitUnlocked).toSet(),
          onEquip: _equipKit,
        )),
      );
      return;
    }
    if (panel == _HubPanel.badges) {
      if (!_careerReady) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _DuelBadgesPage(
          progress: {for (final badge in _DuelBadge.values) badge: _badgeProgress(badge)},
          unlocked: _DuelBadge.values.where(_badgeUnlocked).toSet(),
        )),
      );
      return;
    }

    final isRanking = panel == _HubPanel.ranking;
    final scores = isRanking ? _leaderboard.watchTop() : null;
    if (isRanking) unawaited(_syncLeaderboard());
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: _navy,
      builder: (_) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: 0.78,
          child: scores == null
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 25),
                  children: [
                    Text(panel.label, style: _display(27)),
                    const SizedBox(height: 16),
                    ..._panelContent(panel),
                  ],
                )
              : DefaultTabController(
                  length: 2,
                  child: Column(
                    children: [
                      Text(panel.label, style: _display(27)),
                      const TabBar(
                        tabs: [
                          Tab(text: 'Communauté'),
                          Tab(text: 'Mes séries'),
                        ],
                      ),
                      Expanded(
                        child: TabBarView(
                          children: [
                            ListView(
                              padding: const EdgeInsets.all(18),
                              children: [
                                _DuelCommunityTop(
                                  scores: scores,
                                  playerUid: TwiixDuelLeaderboard.playerUid,
                                ),
                              ],
                            ),
                            ListView(
                              padding: const EdgeInsets.all(18),
                              children: _panelContent(panel),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  List<Widget> _panelContent(_HubPanel panel) {
    switch (panel) {
      case _HubPanel.ranking:
        return [
          const Text('Tes 10 meilleures séries sur ce téléphone',
              style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 10),
          if (_career.runs.isEmpty)
            const Text('Marque au moins un but et termine une série pour entrer au classement.'),
          for (final (i, run) in _career.runs.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: run.camp.color.withValues(alpha: 0.17),
                foregroundColor: run.camp.color,
                child: Text('${i + 1}'),
              ),
              title: Text(run.camp.label),
              subtitle: Text('${run.points} points'),
              trailing: Text('${run.streak} ${run.streak == 1 ? 'but' : 'buts'}',
                  style: _display(18)),
            ),
        ];
      case _HubPanel.badges:
      case _HubPanel.wardrobe:
        return const [];
      case _HubPanel.guide:
        const tips = [
          ('Vise', 'Touche la cage pour choisir ta cible. Regarde où se place le gardien.'),
          ('Tir normal', 'Appuie sur Frapper quand le curseur traverse le jaune. '
              'Trop bas : à côté. Trop haut : au-dessus.'),
          ('Panenka', 'Vise haut, appuie sur Feinter puis tire dès que le signal passe au vert.'),
          ('Tir puissant', 'Maintiens le bouton pour remplir la jauge. Relâche dans le jaune.'),
          ('Frappe enroulée', 'Vise un côté, puis fais glisser ton doigt de l’anneau 1 au 4, '
              'dans l’ordre et sans le lever. Relâche pour tirer.'),
          ('Charge la super frappe', 'Marque 5 buts avec les frappes spéciales, même sur plusieurs '
              'parties. La super frappe garantit un but et vide la jauge.'),
          ('Enchaîne', 'Chaque but prolonge la série. Un arrêt ou un hors-cadre la termine. '
              'La difficulté monte progressivement au fil de la série.'),
        ];
        return [
          for (final (i, tip) in tips.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Text('${i + 1}')),
              title: Text(tip.$1),
              subtitle: Text(tip.$2),
            ),
        ];
      case _HubPanel.stats:
        final attempts = _career.attempts;
        final accuracy = attempts == 0 ? 0 : (_career.goals * 100 / attempts).round();
        return [
          _DuelStat(icon: Icons.sports_soccer, label: 'BUTS MARQUÉS', value: '${_career.goals}'),
          const SizedBox(height: 8),
          _DuelStat(icon: Icons.gps_fixed, label: 'TAUX DE BUTS',
              value: '$accuracy % · $attempts tirs'),
          const SizedBox(height: 8),
          _DuelStat(icon: Icons.bolt, label: 'SÉRIES TERMINÉES', value: '${_career.series}'),
          const SizedBox(height: 8),
          for (final team in _Camp.values) ...[
            _DuelStat(icon: Icons.emoji_events_rounded, label: team.label.toUpperCase(),
              value: '${_records[team] ?? 0} buts · ${_pointRecords[team] ?? 0} pts'),
            const SizedBox(height: 8),
          ],
        ];
    }
  }

  int _kitProgress(_DuelKit kit) => switch (kit) {
    _DuelKit.original => 0,
    _DuelKit.electric || _DuelKit.gold => _bestStreak,
    _DuelKit.mistral => _records[_Camp.marseille] ?? 0,
    _DuelKit.minuit => _records[_Camp.paris] ?? 0,
    _DuelKit.gala => _career.strikes.goals(DuelStrike.panenka),
    _DuelKit.gnomi => _career.strikes.goals(DuelStrike.curl),
    _DuelKit.cyber => _career.strikes.goals(DuelStrike.power),
    _DuelKit.captain => _career.strikes.goals(DuelStrike.superShot),
  };

  bool _kitUnlocked(_DuelKit kit) =>
      _career.retainedKits.contains(kit) || _kitProgress(kit) >= kit.requirement;

  int _badgeProgress(_DuelBadge badge) => switch (badge) {
    _DuelBadge.first || _DuelBadge.cool => _career.goals,
    _DuelBadge.hatTrick => math.min(_records[_Camp.marseille] ?? 0, _records[_Camp.paris] ?? 0),
    _ => _bestStreak,
  };

  bool _badgeUnlocked(_DuelBadge badge) =>
      _career.retainedBadges.contains(badge) || _badgeProgress(badge) >= badge.goal;

  void _shoot({bool superShot = false}) {
    if (_shooting || _done || _intro || (!superShot && !_field.hasAim)) return;
    if (superShot && !_career.strikes.consume()) return;
    setState(() => _shooting = true);
    if (superShot) unawaited(_saveCareer());
    _field.shoot(superShot ? DuelStrike.superShot : _field.selectedStrike);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _field.dispose();
    _audio.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camp = _camp;
    final last = _lastResult;
    final done = _done;
    return Scaffold(
      backgroundColor: _navy,
      appBar: AppBar(
        backgroundColor: _navy,
        title: const Text('Le Duel des Twiix'),
        leading: _camp != null || _showSelection
            ? BackButton(onPressed: _backToHub)
            : null,
        actions: [
          IconButton(
            onPressed: _toggleAudio,
            tooltip: _muted ? 'Activer le son' : 'Couper le son',
            icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (camp == null && !_showSelection) ...[
              _DuelHub(
                record: _bestStreak,
                onPlay: _careerReady ? () => setState(() => _showSelection = true) : null,
                onOpen: _openHubPanel,
              ),
            ] else if (camp == null) ...[
              const _DuelTag('RIVALITÉ • MORT SUBITE'),
              const SizedBox(height: 14),
              Text('Choisis ton camp', style: _display(34)),
              const SizedBox(height: 8),
              const Text('Enchaîne les buts : un arrêt ou un tir hors cadre met fin à la série.',
                  style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 16),
              TwiixPosterCarousel(
                height: 390,
                children: [
                  for (final team in _Camp.values)
                    TwiixPosterCard(
                      title: team.twiix,
                      eyebrow: team.label.toUpperCase(),
                      subtitle: 'Série record : ${_records[team] ?? 0}  •  ${_pointRecords[team] ?? 0} pts',
                      accent: team.color,
                      visual: _CampPortrait(camp: team),
                      onTap: _loadingArt ? null : () => _start(team),
                    ),
                ],
              ),
              if (_loadingArt)
                const Center(child: Text('Préparation du stade…')),
            ] else if (_intro) ...[
              AnimatedBuilder(
                animation: _field,
                builder: (context, _) => _RivalIntro(camp: camp, time: _field.clock),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _skipIntro,
                icon: const Icon(Icons.skip_next_rounded),
                label: const Text('Passer l’intro'),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(child: _DuelTag(camp.label.toUpperCase(), color: camp.color)),
                  const SizedBox(width: 8),
                  Text('Record · ${_records[camp] ?? 0} buts', style: _display(15)),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text('$_streak ${_streak == 1 ? 'but' : 'buts'}', style: _display(25))),
                  if (last != null) ...[
                    Icon(last.icon, size: 18, color: last.color),
                    const SizedBox(width: 6),
                  ],
                  Text('$_points pts', style: _display(16, color: Colors.white70)),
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
              if (!_shooting && _lastPoints > 0 && !_field.hasAim)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '+$_lastPoints pts${_field.lastStrike == DuelStrike.superShot ? '  ·  SUPER FRAPPE' : _field.cleanStrike ? '  ·  TIR PARFAIT' : ''}'
                  '${_streak > 1 ? '  ·  Série ×$_streak' : ''}',
                    style: _display(17, color: const Color(0xFFFFD27E)),
                  ),
                ),
              if (done) ...[
                if (_field.timingMiss)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Text(switch (_field.lastStrike) {
                      DuelStrike.panenka => 'Signal manqué : la Panenka sort du cadre.',
                      DuelStrike.power => 'Charge hors zone : le ballon sort du cadre.',
                      DuelStrike.curl => 'Courbe incomplète : le ballon sort du cadre.',
                      _ => 'Timing raté : le ballon sort du cadre.',
                    }, style: const TextStyle(color: Color(0xFFFFD27E))),
                  ),
                Text(
                  'FIN DE SÉRIE · $_streak ${_streak == 1 ? 'BUT' : 'BUTS'}',
                  style: _display(25, color: camp.color),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => _start(camp, showIntro: false),
                  icon: const Icon(Icons.replay),
                  label: const Text('Rejouer'),
                ),
                TextButton(
                  onPressed: () {
                    _ticker.stop();
                    setState(() {
                      _camp = null;
                      _showSelection = true;
                    });
                    _syncMusic();
                  },
                  child: const Text('Changer de camp'),
                ),
              ] else ...[
                _DuelStrikeControls(
                  field: _field,
                  camp: camp,
                  progress: _career.strikes,
                  shooting: _shooting,
                  last: last,
                  shotNumber: _streak + 1,
                  onSelect: (strike) => setState(() => _field.selectStrike(strike)),
                  onShoot: () => _shoot(),
                  onSuper: () => _shoot(superShot: true),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

enum _HubPanel {
  ranking('Classement', Icons.leaderboard_rounded),
  badges('Badges', Icons.workspace_premium_outlined),
  wardrobe('Vestiaire', Icons.checkroom_rounded),
  guide('Tuto', Icons.sports_esports_outlined),
  stats('Stats', Icons.query_stats_rounded);
  const _HubPanel(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _DuelKit {
  original('Maillot original', Color(0xFF7A879C), 'Le noir signature Twiix.', '', 0, 0, Icons.checkroom_rounded),
  electric('Nuit électrique', Color(0xFF22A6FD), 'Maillot cyan, éclair violet et short cobalt.', 'Série de 5 buts', 5, 3, Icons.bolt_rounded),
  gold('Or du ZIN', Color(0xFFFFC95D), 'Maillot doré, manches ivoire et short bordeaux.', 'Série de 12 buts', 12, 6, Icons.emoji_events_rounded),
  mistral('Mistral', Color(0xFF9CE6FF), 'Blanc, bleu ciel et vagues du Vieux-Port.', 'Série de 9 buts avec Marseille', 9, 5, Icons.waves_rounded),
  minuit('Minuit Rouge', Color(0xFFFF5075), 'Bleu nuit et géométrie rouge.', 'Série de 9 buts avec Paris', 9, 5, Icons.nightlight_round),
  gala('Gala des Twiix', Color(0xFFE8C5A1), 'Smoking noir et cravate satinée.', 'Buts sur Panenka', 15, 5, Icons.star_outline_rounded),
  gnomi('Gnomi FC', Color(0xFFEABB83), 'Combinaison à oreilles et petite queue.', 'Buts enroulés', 25, 10, Icons.pets_rounded),
  cyber('ZIN-2093', Color(0xFF53FFE2), 'Armure graphite et circuits lumineux.', 'Buts sur tir puissant', 20, 8, Icons.memory_rounded),
  captain('Captain ZIN', Color(0xFFFFC64F), 'Cape rouge et emblème doré.', 'Buts sur super frappe', 10, 3, Icons.shield_rounded);

  const _DuelKit(this.label, this.tint, this.description, this.challenge, this.requirement, this.legacyRequirement, this.icon);
  final String label;
  final Color tint;
  final String description;
  final String challenge;
  final int requirement;
  final int legacyRequirement;
  final IconData icon;
  bool allows(_Camp camp) => switch (this) {
    mistral => camp == _Camp.marseille,
    minuit => camp == _Camp.paris,
    _ => true,
  };

  bool get hasMatchAtlas => switch (this) {
    electric || gold || gala || gnomi || cyber || captain => true,
    _ => false,
  };
}

class _DuelCommunityTop extends StatelessWidget {
  const _DuelCommunityTop({required this.scores, required this.playerUid});

  final Stream<QuerySnapshot<Map<String, dynamic>>> scores;
  final String? playerUid;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Classement communautaire', style: _display(21)),
        const SizedBox(height: 6),
        Text(
          playerUid == null
              ? 'Connecte-toi à ton compte Twiix pour publier tes prochaines séries.'
              : 'Top 50 · Une meilleure série par joueur, tous camps confondus.',
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 12),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: scores,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Text('Classement en ligne indisponible pour le moment.');
            }
            final data = snapshot.data;
            if (data == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (data.docs.isEmpty) {
              return Text(
                data.metadata.isFromCache
                    ? 'Classement en attente de connexion.'
                    : 'Personne au classement pour l’instant. À toi d’ouvrir le score !',
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (data.metadata.isFromCache)
                  const Text('Dernier classement chargé'),
                for (final (index, record) in data.docs.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: index < 3 ? _blue : null,
                      foregroundColor: index < 3 ? _navy : null,
                      child: Text('${index + 1}'),
                    ),
                    title: Text(
                      record.data()['pseudo'] as String? ?? 'Membre Twiix',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: record.id == playerUid ? const Text('Toi') : null,
                    trailing: Text(
                      record.data()['bestStreak'] == 1
                          ? '1 but'
                          : '${record.data()['bestStreak']} buts',
                      style: _display(18),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _DuelRun {
  const _DuelRun(this.camp, this.streak, this.points);
  final _Camp camp;
  final int streak;
  final int points;
  List<Object> toJson() => [camp.name, streak, points];
}

class _DuelCareer {
  static const key = 'twiix_duel_career_v1';
  final runs = <_DuelRun>[];
  final strikes = DuelStrikeProgress();
  int attempts = 0;
  int goals = 0;
  int series = 0;
  final equipped = <_Camp, _DuelKit>{};

  final retainedKits = <_DuelKit>{};
  final retainedBadges = <_DuelBadge>{};
  bool _rewardProgressionMigrated = false;

  bool retainEarnedRewards({
    required int Function(_DuelKit) kitProgress,
    required int bestStreak,
  }) {
    if (_rewardProgressionMigrated) return false;
    // Any existing outfit remains selectable, including ones earned but
    // never equipped. Apply the new thresholds only to remaining rewards.
    retainedKits.addAll(equipped.values);
    retainedKits.addAll(_DuelKit.values.where(
      (kit) => kit != _DuelKit.original && kitProgress(kit) >= kit.legacyRequirement,
    ));
    retainedBadges.addAll(_DuelBadge.values.where(
      (badge) => (badge == _DuelBadge.cool ? goals : bestStreak) >= badge.legacyGoal,
    ));
    _rewardProgressionMigrated = true;
    return true;
  }

  _DuelKit kitFor(_Camp camp) {
    final selected = equipped[camp] ?? _DuelKit.original;
    return selected.allows(camp) ? selected : _DuelKit.original;
  }

  void track(_Camp camp, _Result result, int streak, int points) {
    attempts++;
    if (result == _Result.goal) {
      goals++;
    } else {
      series++;
      if (streak == 0) return;
      runs.add(_DuelRun(camp, streak, points));
      runs.sort((a, b) {
        final byGoals = b.streak.compareTo(a.streak);
        return byGoals != 0 ? byGoals : b.points.compareTo(a.points);
      });
      if (runs.length > 10) runs.removeLast();
    }
  }

  void restore(String? stored) {
    if (stored == null) return;
    try {
      final raw = jsonDecode(stored) as Map<String, dynamic>;
      attempts = raw['attempts'] as int? ?? 0;
      goals = raw['goals'] as int? ?? 0;
      series = raw['series'] as int? ?? 0;
      strikes.restore(raw['specialCharge'], raw['styleGoals']);
      final earnedKits = raw['retainedKits'];
      final earnedBadges = raw['retainedBadges'];
      retainedKits.clear();
      retainedBadges.clear();
      if (earnedKits is List) {
        retainedKits.addAll(_DuelKit.values.where((kit) => earnedKits.contains(kit.name)));
      }
      if (earnedBadges is List) {
        retainedBadges.addAll(_DuelBadge.values.where((badge) => earnedBadges.contains(badge.name)));
      }
      _rewardProgressionMigrated = raw['rewardProgressionMigrated'] == true;
      final saved = raw['kits'];
      equipped.clear();
      for (final camp in _Camp.values) {
        final name = saved is Map ? saved[camp.name] : raw['kit'];
        final kit = _DuelKit.values.firstWhere((item) => item.name == name,
          orElse: () => _DuelKit.original);
        if (kit.allows(camp)) equipped[camp] = kit;
      }
      runs.clear();
      for (final row in (raw['runs'] as List? ?? const [])) {
        if (row is! List || row.length != 3 || row[1] is! int || row[2] is! int) continue;
        for (final camp in _Camp.values) {
          if (camp.name == row[0]) {
            runs.add(_DuelRun(camp, row[1] as int, row[2] as int));
          }
        }
        if (runs.length == 10) break;
      }
    } catch (_) {
      // Ignore malformed local data.
    }
  }

  String encode() => jsonEncode({
    'attempts': attempts, 'goals': goals, 'series': series,
    'rewardProgressionMigrated': _rewardProgressionMigrated,
    'retainedKits': retainedKits.map((kit) => kit.name).toList(),
    'retainedBadges': retainedBadges.map((badge) => badge.name).toList(),
    'specialCharge': strikes.charge, 'styleGoals': strikes.encodeGoals(),
    'kits': {for (final camp in _Camp.values) camp.name: kitFor(camp).name},
    'runs': runs.map((run) => run.toJson()).toList(),
  });
}

class _DuelHub extends StatelessWidget {
  const _DuelHub({required this.record, required this.onPlay, required this.onOpen});
  final int record;
  final VoidCallback? onPlay;
  final ValueChanged<_HubPanel> onOpen;

  @override
  Widget build(BuildContext context) {
    final artHeight = (MediaQuery.sizeOf(context).height * 0.42).clamp(245.0, 440.0).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: artHeight,
        child: TwiixPosterCard(
          title: 'Le Duel des Twiix',
          eyebrow: 'ARCADE  /  MORT SUBITE',
          subtitle: 'Marseille × Paris',
          accent: _blue,
          visual: Image.asset('assets/images/duel_cover.webp', fit: BoxFit.cover,
              alignment: Alignment.topCenter, excludeFromSemantics: true),
          onTap: onPlay,
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: _DuelStat(icon: Icons.emoji_events_rounded, label: 'RECORD',
            value: '$record buts')),
        const SizedBox(width: 10),
        Expanded(child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: _blue, foregroundColor: _navy,
              minimumSize: const Size.fromHeight(55)),
          onPressed: onPlay, icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('JOUER'),
        )),
      ]),
      const SizedBox(height: 12),
      for (final columns in [_HubPanel.values.take(3), _HubPanel.values.skip(3)]) ...[
        Row(children: [
          for (final panel in columns)
            Expanded(child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: OutlinedButton(
                onPressed: () => onOpen(panel),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
                  foregroundColor: _blue,
                  side: BorderSide(color: _blue.withValues(alpha: 0.36)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(panel.icon, size: 21),
                  const SizedBox(height: 4),
                  Text(panel.label, textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                ]),
              ),
            )),
        ]),
        const SizedBox(height: 7),
      ],
    ]);
  }
}

class _DuelStat extends StatelessWidget {
  const _DuelStat({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: const Color(0xFF18243A), borderRadius: BorderRadius.circular(15)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(children: [
        Icon(icon, color: _blue, size: 21),
        const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 10, letterSpacing: 1.1, color: Colors.white60)),
          Text(value, style: _display(19)),
        ])),
      ]),
    ),
  );
}

Future<ui.Image> _decodeMatchAtlas(_DuelKit kit) async {
  final data = await rootBundle.load(
    'assets/images/duel_collection/match_${kit.name}.webp',
  );
  final codec = await ui.instantiateImageCodec(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

// Prepare kit textures once. Preserve skin tones, whites and alpha.
Future<ui.Image?> _makeKit(
  ui.Image source, _DuelKit kit, {required bool rear}
) async {
  final data = await source.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return null;
  final pixels = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes).sublist(0);
  final cellHeight = source.height ~/ 2;
  final cellWidth = source.width ~/ (rear ? 2 : 3);
  for (var y = 0; y < source.height; y++) {
    final localY = (y % cellHeight) / cellHeight;
    if (localY < 0.25 || localY > 0.87) continue;
    for (var x = 0; x < source.width; x++) {
      final localX = (x % cellWidth) / cellWidth;
      if (localX < 0.13 || localX > 0.87) continue;
      final i = (y * source.width + x) * 4;
      if (pixels[i + 3] < 245) continue;
      final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
      final hi = math.max(r, math.max(g, b));
      final lo = math.min(r, math.min(g, b));
      final cloth = hi - lo < 27 && hi >= 23 && hi < 100;
      final accent = (b > 120 && b > r * 1.65) || (r > 140 && g < r * 0.32 && b < r * 0.43);
      if (!cloth && !accent) continue;
      final weight = accent ? 0.77 : kit == _DuelKit.gold ? 0.42 : 0.48;
      final shade = (accent ? 0.86 : hi / 130) * pixels[i + 3];
      final tint = kit.tint;
      if (kit == _DuelKit.electric || kit == _DuelKit.gold) {
        pixels[i] = _mix(r.toDouble(), tint.r * shade, weight).round();
        pixels[i + 1] = _mix(g.toDouble(), tint.g * shade, weight).round();
        pixels[i + 2] = _mix(b.toDouble(), tint.b * shade, weight).round();
        continue;
      }
      final frame = x ~/ cellWidth;
      final localRow = y ~/ cellHeight;
      final jersey = rear ? localY < 0.59
          : localY > 0.33 && localY < (localRow == 1 && frame == 0 ? 0.67 : 0.62);
      final base = switch (kit) {
        _DuelKit.mistral => accent ? const Color(0xFF53BCF5)
            : jersey ? const Color(0xFFECF7FF) : const Color(0xFF24415D),
        _DuelKit.minuit => accent ? const Color(0xFFFF4369)
            : jersey ? const Color(0xFF294482) : const Color(0xFF141E43),
        _DuelKit.gala => accent ? const Color(0xFF7A695B)
            : jersey ? const Color(0xFF303039) : const Color(0xFF1B1C27),
        _DuelKit.gnomi => jersey ? const Color(0xFF936043) : const Color(0xFF503C3A),
        _DuelKit.cyber => accent ? const Color(0xFF53FFE2)
            : jersey ? const Color(0xFF31485D) : const Color(0xFF21263B),
        _DuelKit.captain => accent ? const Color(0xFFFFC64F)
            : jersey ? const Color(0xFF4167C4) : const Color(0xFF233B83),
        _ => tint,
      };
      final fabricLight = accent ? 0.88 : _unit(0.35 + (hi - 23) / 103);
      pixels[i] = (base.r * 255 * fabricLight).round();
      pixels[i + 1] = (base.g * 255 * fabricLight).round();
      pixels[i + 2] = (base.b * 255 * fabricLight).round();
    }
  }
  final complete = Completer<ui.Image>();
  ui.decodeImageFromPixels(pixels, source.width, source.height,
      ui.PixelFormat.rgba8888, complete.complete);
  return complete.future;
}

TextStyle _display(double size, {Color? color}) => TextStyle(
  fontSize: size,
  color: color,
  letterSpacing: -0.35,
  fontWeight: FontWeight.w900,
  height: 1.06,
);

/// A single swipeable shelf, with arrow controls for accessibility.
class TwiixPosterCarousel extends StatefulWidget {
  const TwiixPosterCarousel({super.key, required this.height, required this.children});
  final double height;
  final List<Widget> children;

  @override
  State<TwiixPosterCarousel> createState() => _TwiixPosterCarouselState();
}

class _TwiixPosterCarouselState extends State<TwiixPosterCarousel> {
  final _controller = PageController(viewportFraction: 0.89);
  int _page = 0;

  void _move(int target) {
    if (!_controller.hasClients) return;
    unawaited(_controller.animateToPage(target,
      duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SizedBox(
        height: widget.height,
        child: PageView(
          controller: _controller,
          onPageChanged: (value) => setState(() => _page = value),
          children: [
            for (final poster in widget.children)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 5), child: poster),
          ],
        ),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Précédent',
            onPressed: _page == 0 ? null : () => _move(_page - 1),
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          for (var i = 0; i < widget.children.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: i == _page ? 23 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == _page ? Colors.white : Colors.white30,
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
          IconButton(
            tooltip: 'Suivant',
            onPressed: _page + 1 == widget.children.length ? null : () => _move(_page + 1),
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    ],
  );
}

class TwiixPosterCard extends StatelessWidget {
  const TwiixPosterCard({
    super.key, required this.title, required this.eyebrow, required this.subtitle,
    required this.accent, required this.visual, required this.onTap,
  });
  final String title;
  final String eyebrow;
  final String subtitle;
  final Color accent;
  final Widget visual;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFF13182A),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(21),
      side: BorderSide(color: accent.withValues(alpha: 0.6)),
    ),
    child: Stack(
      fit: StackFit.expand,
      children: [
        visual,
        const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0x22070A12), Color(0xFA070A12)],
          stops: [0.29, 0.56, 0.94],
        ))),
        Positioned(
          left: 17, right: 15, bottom: 18,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(eyebrow, style: TextStyle(color: accent, letterSpacing: 1.5,
                      fontWeight: FontWeight.w900, fontSize: 12)),
                  const SizedBox(height: 4),
                  Text(title, style: _display(27, color: Colors.white)),
                  const SizedBox(height: 6),
                  Text(subtitle, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                ],
              )),
              const SizedBox(width: 6),
              CircleAvatar(
                backgroundColor: accent, foregroundColor: _navy, radius: 18,
                child: const Icon(Icons.play_arrow_rounded),
              ),
            ],
          ),
        ),
        Positioned.fill(child: Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: onTap, child: Semantics(label: 'Choisir $title')),
        )),
      ],
    ),
  );
}

Rect _atlasCell(ui.Image image, int index) {
  final w = image.width / 3;
  final h = image.height / 2;
  return Rect.fromLTWH((index % 3) * w, (index ~/ 3) * h, w, h);
}

class _PortraitSprite extends StatelessWidget {
  const _PortraitSprite({required this.camp, required this.height});
  final _Camp camp;
  final double height;
  @override
  Widget build(BuildContext context) {
    final width = height * 0.85;
    return SizedBox(width: width, height: height, child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: width * 3, maxWidth: width * 3,
        minHeight: height * 2, maxHeight: height * 2,
        child: Image.asset('assets/images/duel_${camp.atlas}.webp',
          fit: BoxFit.fill, excludeFromSemantics: true),
      ),
    ));
  }
}

class _CampPortrait extends StatelessWidget {
  const _CampPortrait({required this.camp});
  final _Camp camp;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(gradient: RadialGradient(
      center: const Alignment(0, -0.28), radius: 0.9,
      colors: [camp.color.withValues(alpha: 0.44), _navy],
    )),
    child: Stack(
      alignment: const Alignment(0, -0.42),
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 620),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Transform.translate(
            offset: Offset((1 - t) * (camp == _Camp.paris ? 42 : -42), (1 - t) * 13),
            child: Opacity(opacity: t, child: child),
          ),
          child: _PortraitSprite(camp: camp, height: 273),
        ),
      ],
    ),
  );
}

class _RivalIntro extends StatelessWidget {
  const _RivalIntro({required this.camp, required this.time});
  final _Camp camp;
  final double time;

  @override
  Widget build(BuildContext context) {
    final t = _ease(_unit(time / 0.75));
    final reply = time > 1.65;
    final speaking = reply ? camp.rival : camp;
    final dialogue = time < 0.35 ? 'FACE À FACE'
        : reply ? 'On verra ça au tableau d’affichage.'
        : 'Ce soir, la cage est à moi !';
    return ClipRRect(
      borderRadius: BorderRadius.circular(21),
      child: SizedBox(
        height: 350,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset('assets/images/duel_stadium.webp', fit: BoxFit.cover),
            const ColoredBox(color: Color(0x99070B17)),
            Align(
              alignment: const Alignment(-0.88, -0.35),
              child: Transform.translate(
                offset: Offset(-95 * (1 - t), math.sin(time * 4) * 2),
                child: const _PortraitSprite(camp: _Camp.marseille, height: 213),
              ),
            ),
            Align(
              alignment: const Alignment(0.88, -0.35),
              child: Transform.translate(
                offset: Offset(95 * (1 - t), -math.sin(time * 4) * 2),
                child: const _PortraitSprite(camp: _Camp.paris, height: 213),
              ),
            ),
            Positioned(
              top: 20, left: 0, right: 0,
              child: Center(child: Text('MARSEILLE  ×  PARIS',
                style: _display(20, color: Colors.white))),
            ),
            Positioned(
              left: 14, right: 14, bottom: 14,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: speaking.color.withValues(alpha: 0.65)),
                  color: _navy.withValues(alpha: 0.96),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(speaking.twiix.toUpperCase(), style: _display(12, color: speaking.color)),
                    const SizedBox(height: 4),
                    Text(dialogue, style: _display(17, color: Colors.white)),
                  ]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

extension on DuelStrike {
  IconData get icon => switch (this) {
    DuelStrike.normal => Icons.sports_soccer_rounded,
    DuelStrike.panenka => Icons.north_rounded,
    DuelStrike.power => Icons.bolt_rounded,
    DuelStrike.curl => Icons.rotate_right_rounded,
    DuelStrike.superShot => Icons.auto_awesome_rounded,
  };

  Color get trail => switch (this) {
    DuelStrike.normal => const Color(0xFFFFDEA4),
    DuelStrike.panenka => const Color(0xFF95ECFF),
    DuelStrike.power => const Color(0xFFFF8A48),
    DuelStrike.curl => const Color(0xFF80FFA2),
    DuelStrike.superShot => const Color(0xFFFFCF62),
  };
}

class _DuelStrikeControls extends StatelessWidget {
  const _DuelStrikeControls({
    required this.field, required this.camp,
    required this.progress, required this.shooting, required this.last,
    required this.shotNumber, required this.onSelect,
    required this.onShoot, required this.onSuper,
  });
  final _DuelField field;
  final _Camp camp;
  final DuelStrikeProgress progress;
  final bool shooting;
  final _Result? last;
  final int shotNumber;
  final ValueChanged<DuelStrike> onSelect;
  final VoidCallback onShoot;
  final VoidCallback onSuper;

  @override
  Widget build(BuildContext context) {
    final strike = field.selectedStrike;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(shooting ? '${field.lastStrike.label}…'
            : field.hasAim ? strike.hint
            : last == null ? 'Touche la cage pour viser.' : '${last!.label} · Vise pour le prochain tir.',
            style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final style in DuelStrike.values.where((s) => s != DuelStrike.superShot))
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Semantics(
                    selected: strike == style,
                    child: OutlinedButton(
                      onPressed: shooting ? null : () => onSelect(style),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        minimumSize: const Size(0, 47),
                        side: BorderSide(color: strike == style ? style.trail : Colors.white24),
                        backgroundColor: strike == style ? style.trail.withValues(alpha: 0.14) : null,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(style.icon, size: 16, color: style.trail),
                        const SizedBox(height: 3),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1),
                          child: Text(style.label, textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11, height: 1.1)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (field.hasAim && !shooting)
          _DuelShotControl(
            key: ValueKey(strike),
            field: field,
            strike: strike,
            color: camp.color,
            shotNumber: shotNumber,
            onShoot: onShoot,
          )
        else
          FilledButton.icon(
            onPressed: null,
            icon: Icon(strike.icon),
            label: Text('Frapper · Tir $shotNumber'),
          ),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: Row(children: [
                for (var i = 0; i < DuelStrikeProgress.requiredCharge; i++)
                  Expanded(
                    child: Container(
                      height: 6,
                      margin: const EdgeInsets.only(right: 3),
                      decoration: BoxDecoration(
                        color: i < progress.charge ? DuelStrike.superShot.trail : Colors.white24,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ]),
            ),
            const SizedBox(width: 5),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: DuelStrike.superShot.trail),
              onPressed: progress.ready && !shooting ? onSuper : null,
              icon: Icon(DuelStrike.superShot.icon, size: 18),
              label: Text(progress.ready ? 'Super frappe !' : 'Super frappe · ${progress.charge}/5'),
            ),
          ],
        ),
      ],
    );
  }
}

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
                  : 'Hors cadre !',
              style: _display(16, color: result.color),
            ),
          ),
        ],
      ),
    );
  }
}

class _DuelAudio {
  final _music = AudioPlayer();
  final _effects = AudioPlayer();
  Future<void> _musicQueue = Future<void>.value();
  Future<void> _effectsQueue = Future<void>.value();
  bool _wantsMusic = false;
  bool _closed = false;
  Future<void>? _mixReady;

  Future<void> _prepareMix() => _mixReady ??= _configureMix();

  Future<void> _configureMix() async {
    final audioContext = AudioContextConfig(
      focus: AudioContextConfigFocus.mixWithOthers,
    ).build();
    await Future.wait([
      _music.setAudioContext(audioContext),
      _effects.setAudioContext(audioContext),
    ]);
  }

  Future<void> _safely(Future<void> Function() task) async {
    try {
      await task();
    } catch (error) {
      debugPrint('Son du Duel : $error');
    }
  }

  void setMusic(bool active) {
    if (_closed || active == _wantsMusic) return;
    _wantsMusic = active;
    _musicQueue = _musicQueue.then((_) => _safely(() async {
      if (_closed || active != _wantsMusic) return;
      if (active) {
        await _prepareMix();
        await _music.setReleaseMode(ReleaseMode.loop);
        if (!_closed && _wantsMusic) {
          await _music.play(AssetSource('audio/duel/ambiance.m4a'), volume: 0.23);
        }
      } else {
        await _music.stop();
      }
    }));
  }

  void playEffect(String event) {
    if (_closed) return;
    _effectsQueue = _effectsQueue.then((_) => _safely(() async {
      if (_closed) return;
      await _prepareMix();
      await _effects.stop();
      if (!_closed) {
        await _effects.play(
          AssetSource('audio/duel/$event.wav'),
          volume: event == 'goal' ? 0.59 : 0.50,
        );
      }
    }));
  }

  void stopEffect() {
    if (_closed) return;
    _effectsQueue = _effectsQueue.then((_) => _safely(_effects.stop));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_musicQueue.then((_) => _safely(_music.dispose)));
    unawaited(_effectsQueue.then((_) => _safely(_effects.dispose)));
  }
}

class _DuelField extends ChangeNotifier {
  _DuelField(this.onShot, this.onKick, this.onArrival);
  final ValueChanged<_Result> onShot;
  final VoidCallback onKick;
  final ValueChanged<_Result> onArrival;

  DuelStrike selectedStrike = DuelStrike.normal;
  DuelStrike lastStrike = DuelStrike.normal;
  double get kickAt => lastStrike.kickAt;
  double get arrival => lastStrike.arrival;
  double get finish => arrival + (lastStrike == DuelStrike.superShot ? 1.09 : 0.80);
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
  final art = <String, ui.Image>{};
  int shotPoints = 0;
  bool cleanStrike = false;
  bool timingMiss = false;
  _DuelKit kit = _DuelKit.original;

  int stage = 0;
  double timingClock = 0;
  double curlDirection = 1;
  double get charge => DuelStrike.normal.chargeAt(timingClock, stage);
  final lob = DuelLobChallenge();
  final power = DuelPowerChallenge();
  final curl = DuelCurlChallenge();
  final _random = math.Random();
  double variation = 0.5;
  DuelLobSignal get lobSignal => lob.signal(stage, variation);
  double get curlRouteDirection => (aim?.dx ?? _goal.center.dx) < _goal.center.dx ? 1 : -1;
  List<math.Point<double>> get curlGates => curl.gates(curlRouteDirection, variation);

  void cancelChallenge() {
    lob.reset();
    power.reset();
    curl.reset();
    notifyListeners();
  }

  void feint() {
    lob.start();
    notifyListeners();
  }

  void beginPower() {
    power.start();
    notifyListeners();
  }

  void beginCurl(math.Point<double> point) {
    curl.start(point, curlGates, stage);
    notifyListeners();
  }

  void moveCurl(math.Point<double> point) {
    curl.move(point, curlGates, stage);
    notifyListeners();
  }

  void selectStrike(DuelStrike strike) {
    if (active || strike == selectedStrike || strike == DuelStrike.superShot) return;
    selectedStrike = strike;
    timingClock = 0;
    cancelChallenge();
  }
  void refresh() => notifyListeners();

  @override
  void dispose() {
    for (final image in art.values) {
      image.dispose();
    }
    super.dispose();
  }

  bool get hasAim => aim != null;
  double get roamingX =>
      180 + 65 * math.sin(clock * 2.55) + 11 * math.sin(clock * 5.6)
      + lob.feintShift * curlRouteDirection * 16;
  double get flight => _unit((time - kickAt) / (arrival - kickAt));
  double get dive {
    final start = kickAt + (lastStrike == DuelStrike.panenka ? 0.04 : 0.09);
    return _smooth(_unit((time - start) / math.max(0.23, (arrival - start) * 0.91)));
  }

  void reset(_Camp selection) {
    camp = selection;
    selectedStrike = lastStrike = DuelStrike.normal;
    timingClock = 0;
    stage = 0;
    clock = 0;
    time = 0;
    aim = null;
    feedback = null;
    timingMiss = false;
    active = false;
    variation = _random.nextDouble();
    cancelChallenge();
  }

  void aimAt(Offset point) {
    if (active) return;
    aim = point;
    feedback = null;
    cancelChallenge();
  }

  void shoot(DuelStrike strike) {
    final special = strike == DuelStrike.superShot;
    if (active || (!special && aim == null)) return;
    final mouth = _goal.deflate(6);
    lastStrike = strike;
    final difficulty = duelDifficulty(stage);
    cleanStrike = switch (strike) {
      DuelStrike.normal => strike.hitsWindow(charge, stage),
      DuelStrike.panenka => lob.armed && lobSignal == DuelLobSignal.open,
      DuelStrike.power => power.charging && power.hitsWindow(stage),
      DuelStrike.curl => curl.completed,
      DuelStrike.superShot => false,
    };
    timingMiss = !special && !cleanStrike;
    final error = switch (strike) {
      DuelStrike.normal => charge - DuelStrike.timingCenter,
      DuelStrike.panenka => lobSignal == DuelLobSignal.late ? 0.25 : -0.25,
      DuelStrike.power => power.value - DuelPowerChallenge.center,
      _ => -0.25,
    };
    fromX = roamingX;
    final point = aim ?? Offset(fromX < _goal.center.dx ? mouth.right - 13 : mouth.left + 13,
        mouth.top + 15);
    final missSide = point.dx < _goal.center.dx ? -1.0 : 1.0;
    curlDirection = -missSide;
    if (special) {
      target = Offset(
        point.dx.clamp(mouth.left + 10, mouth.right - 10).toDouble(),
        point.dy.clamp(mouth.top + 9, mouth.bottom - 10).toDouble(),
      );
    } else if (timingMiss && error > 0) {
      target = Offset(point.dx.clamp(_goal.left, _goal.right).toDouble(),
          _goal.top - 18 - error * 45);
    } else if (timingMiss) {
      target = Offset(missSide < 0 ? _goal.left - 20 : _goal.right + 20,
          point.dy.clamp(_goal.top + 14, _goal.bottom - 10).toDouble());
    } else {
      target = point;
    }

    // Early reactions to chips and bending shots give each style a different
    // way around the goalkeeper. A mistimed shot still goes out every time.
    final keeperGuess = switch (strike) {
      DuelStrike.panenka => target.dx < _goal.center.dx ? target.dx - 22 : target.dx + 22,
      DuelStrike.curl => target.dx + curlDirection * 32,
      DuelStrike.superShot => target.dx < _goal.center.dx ? _goal.right : _goal.left,
      _ => target.dx,
    };
    final dx = keeperGuess - fromX;
    diveSide = dx >= 0 ? 1 : -1;
    final reach = 49 + difficulty * 35 + (strike == DuelStrike.power ? -18 : 0);
    diveX = (fromX + dx.clamp(-reach, reach) * 0.81)
        .clamp(_goal.left + 19, _goal.right - 19).toDouble();
    final band = Rect.fromCenter(
      center: Offset(diveX + diveSide * 18, strike == DuelStrike.panenka ? 149 : 127 - difficulty * 12),
      width: 55.0 + difficulty * 23 + (strike == DuelStrike.power ? -12 : 0),
      height: strike == DuelStrike.panenka ? 42.0 + difficulty * 18 : 75.0 + difficulty * 25,
    );
    outcome = switch (strike.resolve(
      clean: cleanStrike,
      onTarget: mouth.contains(target),
      covered: band.contains(target),
    )) {
      DuelStrikeResult.goal => _Result.goal,
      DuelStrikeResult.save => _Result.save,
      DuelStrikeResult.miss => _Result.miss,
    };
    final edge = math.min(
      math.min(target.dx - mouth.left, mouth.right - target.dx),
      math.min(target.dy - mouth.top, mouth.bottom - target.dy),
    );
    final corner = (target.dx - 180).abs() >= 78 && target.dy < 102;
    shotPoints = special ? 250 : 100 + (cleanStrike ? 50 : 0)
        + (strike.isOptional ? 25 : 0)
        + (corner ? 40 : 0) + (_unit(1 - edge / 36) * 30).round();
    feedback = null;
    aim = null;
    time = 0;
    active = true;
    cancelChallenge();
  }

  void step(double dt) {
    if (!active) {
      clock += dt;
      timingClock += dt;
      lob.advance(dt);
      power.advance(dt);
    } else {
      final before = time;
      time += dt;
      if (before < kickAt && time >= kickAt) onKick();
      if (before < arrival && time >= arrival) {
        feedback = outcome;
        onArrival(outcome!);
      }
      if (time >= finish) {
        active = false;
        if (outcome == _Result.goal) {
          stage = math.min(duelMaxStage, stage + 1);
          variation = _random.nextDouble();
          timingClock = 0;
        }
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
    final stadium = field.art['stadium'];
    if (stadium != null) {
      c.drawImageRect(
        stadium,
        Rect.fromLTWH(0, 0, stadium.width.toDouble(), stadium.height.toDouble()),
        Offset.zero & _pitchSize,
        Paint()..filterQuality = FilterQuality.medium,
      );
      for (var i = 0; i < 13; i++) {
        final twinkle = math.sin(field.clock * 3.4 + i * 3.13);
        if (twinkle > 0.85) {
          final at = Offset(10 + (i * 43.7) % 340, 74 + (i * 17.3) % 56);
          final alpha = _unit((twinkle - 0.85) * 5);
          _oval(c, at, 2.7, 2.1, _white.withValues(alpha: alpha));
        }
      }
      const lines = Color(0xBFE5FFD1);
      _line(c, const Offset(5, 237), const Offset(355, 237), lines, 1.6);
      _line(c, const Offset(5, 237), const Offset(42, 180), lines, 1.6);
      _line(c, const Offset(355, 237), const Offset(318, 180), lines, 1.6);
      c.drawArc(const Rect.fromLTWH(117, 218, 126, 42), 0, math.pi, false,
          Paint()..color = lines..style = PaintingStyle.stroke..strokeWidth = 1.6);
      _oval(c, _ballSpot + const Offset(0, 5), 10, 4, lines);
      return;
    }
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
        ? math.sin((field.time - field.arrival) * 24) *
            (1 - _unit((field.time - field.arrival) / 0.5)) * 6
        : 0.0;
    final depth = _goal.deflate(11).translate(0, 7);
    for (final pair in [(_goal.topLeft, depth.topLeft), (_goal.topRight, depth.topRight),
      (_goal.bottomLeft, depth.bottomLeft), (_goal.bottomRight, depth.bottomRight)]) {
      _line(c, pair.$1, pair.$2, const Color(0x91DCEDFF), 1.6);
    }
    c.drawRect(depth, _paint..color = const Color(0x35202A36));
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

  bool _drawPlayer(
    Canvas canvas, _Camp player, int frame, Offset foot, double height, {
    double lean = 0,
    bool flipped = false,
  }) {
    final image = player == field.camp
        ? field.art['${player.atlas}-${field.kit.name}'] ?? field.art[player.atlas]
        : field.art[player.atlas];
    if (image == null) return false;
    final cell = _atlasCell(image, frame);
    final width = height * cell.width / cell.height;
    canvas.save();
    canvas.translate(foot.dx, foot.dy);
    canvas.rotate(lean);
    if (flipped) canvas.scale(-1, 1);
    final body = Rect.fromLTWH(-width / 2, -height, width, height);
    final dressed = player == field.camp && frame < 4;
    final head = switch (frame) {
      1 => const Offset(0.57, 0.28),
      2 => const Offset(0.45, 0.28),
      3 => const Offset(0.43, 0.27),
      _ => const Offset(0.5, 0.28),
    };
    if (dressed) _kitSilhouette(canvas, body, head, rear: false);
    canvas.drawImageRect(image, cell, body, Paint()..filterQuality = FilterQuality.medium);
    if (dressed) _kitDetails(canvas, body, head, rear: false);
    canvas.restore();
    return true;
  }

  void _emblem(Canvas c, Offset center, Color color, {double scale = 1}) {
    c.save();
    c.translate(center.dx, center.dy);
    c.scale(scale);
    final shield = Path()
      ..moveTo(0, -9)..lineTo(8, -5)..lineTo(7, 4)
      ..lineTo(0, 10)..lineTo(-7, 4)..lineTo(-8, -5)..close();
    c.drawPath(shield, Paint()..color = color);
    final flash = Path()
      ..moveTo(2, -6)..lineTo(-4, 1)..lineTo(0, 1)
      ..lineTo(-2, 6)..lineTo(4, -1)..lineTo(0, -1)..close();
    c.drawPath(flash, Paint()..color = _navy.withValues(alpha: color.a));
    c.restore();
  }

  void _kitSilhouette(Canvas c, Rect sprite, Offset head, {required bool rear}) {
    final kit = field.kit;
    if (kit != _DuelKit.captain && kit != _DuelKit.gala && kit != _DuelKit.gnomi) return;
    final motion = math.sin(field.time * 22) * (field.active ? 1.0 : 0.20);
    final stretch = field.active ? _unit(field.time / field.kickAt) : 0.0;
    final shoulder = Offset(
      sprite.left + sprite.width * (head.dx - (rear ? 0.02 : 0.05)),
      sprite.top + sprite.height * (rear ? 0.34 : 0.43),
    );
    if (kit == _DuelKit.gnomi) {
      final base = shoulder.translate(-5, sprite.height * 0.25);
      final end = base.translate(-19 - stretch * 3, -9 - motion * 5);
      final tail = Path()..moveTo(base.dx, base.dy)
        ..quadraticBezierTo(end.dx - 4, base.dy + 1, end.dx, end.dy);
      c.drawPath(tail, Paint()..color = const Color(0xFF9B623D)
        ..style = PaintingStyle.stroke..strokeWidth = 7.0..strokeCap = StrokeCap.round);
      c.drawCircle(end, 3.7, Paint()..color = const Color(0xFFF8DBAE));
      return;
    }
    final cape = kit == _DuelKit.captain;
    final drop = sprite.height * (cape ? 0.48 : 0.30);
    final flare = stretch * (cape ? 27 : 13);
    final cut = Path()
      ..moveTo(shoulder.dx - 10, shoulder.dy)
      ..quadraticBezierTo(shoulder.dx - 19 - flare, shoulder.dy + drop * 0.44,
          shoulder.dx - 23 - flare, shoulder.dy + drop - motion * 6)
      ..quadraticBezierTo(shoulder.dx - 9 - flare, shoulder.dy + drop + 4 + motion * 6,
          shoulder.dx + (cape ? 14 : 5) - flare, shoulder.dy + drop - 3)
      ..lineTo(shoulder.dx + 10, shoulder.dy - 2)..close();
    final bounds = cut.getBounds();
    c.drawPath(cut, Paint()..shader = LinearGradient(
      colors: cape ? const [Color(0xFFFF5D68), Color(0xFF831534)]
          : const [Color(0xFF535268), Color(0xFF121424)],
    ).createShader(bounds));
    if (cape) {
      c.drawPath(cut, Paint()..style = PaintingStyle.stroke
        ..strokeWidth = 1.3..color = const Color(0xFFD75458));
    }
  }

  void _kitDetails(Canvas c, Rect sprite, Offset head, {required bool rear}) {
    final kit = field.kit;
    if (kit.index < _DuelKit.mistral.index) return;
    final h = Offset(sprite.left + sprite.width * head.dx, sprite.top + sprite.height * head.dy);
    final chest = h.translate(rear ? -1 : -6, sprite.height * (rear ? 0.27 : 0.20));
    switch (kit) {
      case _DuelKit.mistral:
        for (var i = 0; i < 2; i++) {
          final off = chest.translate(0, i * 2.7);
          final wave = Path()..moveTo(off.dx - 9, off.dy)
            ..quadraticBezierTo(off.dx - 5, off.dy - 4, off.dx, off.dy)
            ..quadraticBezierTo(off.dx + 5, off.dy + 3, off.dx + 9, off.dy - 1);
          c.drawPath(wave, Paint()..color = const Color(0xFF429BE1)
            ..style = PaintingStyle.stroke..strokeWidth = 1.3..strokeCap = StrokeCap.round);
        }
        break;
      case _DuelKit.minuit:
        c.drawPath(Path()..moveTo(chest.dx - 9, chest.dy - 4)
          ..lineTo(chest.dx + 6, chest.dy - 7)..lineTo(chest.dx + 10, chest.dy - 4)
          ..lineTo(chest.dx - 5, chest.dy - 1)..close(), Paint()..color = kit.tint);
        _line(c, chest.translate(-5, 2), chest.translate(9, -1), const Color(0xFFFFA7B5), 0.9);
        break;
      case _DuelKit.gala:
        if (!rear) {
          final lapel = Path()..moveTo(chest.dx + 3, chest.dy - 9)
            ..lineTo(chest.dx + 12, chest.dy - 9)
            ..lineTo(chest.dx + 8, chest.dy + 3)..close();
          c.drawPath(lapel, Paint()..color = const Color(0xFFF7F0E5));
          _line(c, chest.translate(8, -9),
            chest.translate(8 + math.sin(field.time * 18) * (field.active ? 4 : 0), 1),
            const Color(0xFF281F40), 1.8);
        } else {
          _line(c, chest.translate(0, -4), chest.translate(0, 9), const Color(0xFF625F71), 1.0);
          _line(c, chest.translate(-8, -6), chest.translate(8, -6), const Color(0xFFC5A98F), 1.1);
        }
        break;
      case _DuelKit.gnomi:
        final wobble = field.active ? math.sin(field.time * 26) * 4 : 0.0;
        for (final side in [-1, 1]) {
          c.save();
          c.translate(h.dx + side * 8, h.dy - 8);
          c.rotate(side * 0.36 + wobble * 0.065);
          final ear = Path()..moveTo(-5, 2)..quadraticBezierTo(-8, -16, -2, -17)
            ..quadraticBezierTo(5, -15, 5, 3)..close();
          c.drawPath(ear, Paint()..color = const Color(0xFF443034));
          c.drawOval(const Rect.fromLTWH(-4, -14, 6, 12), Paint()..color = const Color(0xFFF1AF9B));
          c.restore();
        }
        c.drawArc(Rect.fromCenter(center: h, width: 28, height: 24), math.pi, math.pi, false,
          Paint()..color = const Color(0xFFC18C60)..style = PaintingStyle.stroke..strokeWidth = 2.5);
        _oval(c, chest, 8, 6, const Color(0xFFFFE0AD));
        for (var i = -1; i <= 1; i++) {
          _oval(c, chest.translate(i * 3.2, -5.0 + i.abs()), 2.8, 3.1, const Color(0xFFFFE0AD));
        }
        break;
      case _DuelKit.cyber:
        final perfect = field.active && (field.cleanStrike || field.lastStrike == DuelStrike.superShot);
        final glow = kit.tint.withValues(alpha: perfect ? 1 : 0.73);
        final visor = Rect.fromCenter(center: h.translate(rear ? 0 : 5, rear ? -3 : 2), width: 25, height: 6);
        c.drawRRect(RRect.fromRectAndRadius(visor, const Radius.circular(3)),
          Paint()..color = const Color(0xFF15253D));
        _line(c, visor.centerLeft.translate(2, 0), visor.centerRight.translate(-2, 0), glow, perfect ? 3 : 1.4);
        for (final side in [-1, 1]) {
          _line(c, chest.translate(side * 10.0, -6), chest.translate(side * 5.0, -2), glow, 1.5);
          _line(c, chest.translate(side * 5.0, -2), chest.translate(side * 5.0, 6), glow, 1.5);
        }
        c.drawCircle(chest, perfect ? 3.2 : 2.1, Paint()..color = glow);
        break;
      case _DuelKit.captain:
        if (!rear) {
          _line(c, h.translate(-2, 3), h.translate(12, 4), const Color(0xFF253D7E), 4);
          _line(c, h.translate(5, 3), h.translate(10, 3), const Color(0xFFFFD766), 1.0);
        }
        _emblem(c, chest, kit.tint, scale: 0.77);
        break;
      default:
        break;
    }
  }

  void _keeper(Canvas c) {
    final recovery = field.active
        ? _smooth(_unit((field.time - field.arrival - 0.21) / 0.48))
        : 0.0;
    final d = field.active ? field.dive * (1 - recovery) : 0.0;
    final side = field.diveSide;
    final run = math.sin(field.clock * 15);
    final x = field.active ? _mix(field.fromX, field.diveX, d) : field.roamingX;
    final landing = field.active
        ? _unit((field.time - field.arrival) / 0.28) * (1 - recovery)
        : 0.0;
    final y = 151 - math.sin(d * math.pi * 0.80) * 14 + landing * 11;
    _oval(c, Offset(x, 175), 37 + d * 18, 6, const Color(0x550C1F2E));
    final diving = d > 0.24;
    final foot = Offset(x + (diving ? side * 16 * d : 0),
        diving ? 168 - math.sin(d * math.pi) * 22 + 7 * landing
            : 176 + run.abs() * 2);
    if (_drawPlayer(c, field.camp.rival, diving ? 5 : 4, foot, 67,
        lean: diving ? -side * (1 - d) * 0.42 : run * 0.045,
        flipped: side < 0 && diving)) {
      return;
    }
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
    final style = field.lastStrike;
    final step = _unit(t / field.kickAt);
    final follow = _unit((t - field.kickAt) / 0.22);
    final force = _unit(1 - (t - field.kickAt).abs() / 0.21);
    final recovery = _smooth(_unit((t - field.kickAt - 0.14) / 0.47));
    final stride = math.sin(step * (style == DuelStrike.panenka ? 2 : 3) * math.pi);
    final pump = 1 - force;
    final x = switch (style) {
      DuelStrike.curl => _mix(118, 165, _ease(step)) - math.sin(step * math.pi) * 23,
      DuelStrike.power => _mix(118, 165, step * step) + follow * (1 - recovery) * 11,
      DuelStrike.superShot => _mix(118, 163, _smooth(_unit((step - 0.23) / 0.77))),
      _ => _mix(118, 163, _ease(step)),
    } + recovery * 8;
    final y = _mix(307, 276, step)
        - math.sin(step * math.pi) * stride.abs() * 7
        - (style == DuelStrike.superShot ? math.sin(follow * math.pi) * 16 : 0);
    final lean = switch (style) {
      DuelStrike.panenka => -force * 0.13,
      DuelStrike.power => force * 0.23,
      DuelStrike.curl => -force * field.curlDirection * 0.23,
      DuelStrike.superShot => force * 0.25,
      _ => 0.0,
    };
    _oval(c, Offset(x, y + 24), 42, 9, const Color(0x55091D1B));
    final match = field.art['match-${field.kit.name}'];
    if (match != null) {
      final row = field.camp == _Camp.marseille ? 0 : 1;
      final pose = !field.active || step < 0.20 ? 0
          : t < field.kickAt - 0.065 ? 1
          : t < field.kickAt + 0.12 ? 2 : 3;
      final cellW = match.width / 4;
      final cellH = match.height / 2;
      // The atlas exporter places the ground line at 94% of every cell.
      final h = (103 - step * 12) / 0.94;
      final w = h * cellW / cellH;
      final xOffset = pose == 2 ? 8.0 : 0.0;
      final yOffset = pose == 2 ? -8.0 : -stride.abs() * 3;
      c.save();
      c.translate(x + xOffset, y + 24 + yOffset);
      c.rotate(lean + (pose == 1 ? stride * 0.075 : 0));
      c.drawImageRect(
        match, Rect.fromLTWH(pose * cellW, row * cellH, cellW, cellH),
        Rect.fromLTWH(-w / 2, -h * 0.94, w, h),
        Paint()..filterQuality = FilterQuality.medium,
      );
      c.restore();
      return;
    }
    final rear = field.art['rear-${field.kit.name}'] ?? field.art['rear'];
    if (rear != null && (!field.active || step < 0.70)) {
      final w = rear.width / 2;
      final h = rear.height / 2;
      final row = field.camp == _Camp.marseille ? 0 : 1;
      final strideFrame = field.active && step >= 0.20 ? 1 : 0;
      final visualHeight = 103 - step * 12;
      final visualWidth = visualHeight * w / h;
      c.save();
      c.translate(x, y + 24 - (field.active ? stride.abs() * 3 : 0));
      c.rotate(field.active ? stride * 0.055 + lean * 0.65 : 0);
      final body = Rect.fromLTWH(-visualWidth / 2, -visualHeight, visualWidth, visualHeight);
      final head = Offset(strideFrame == 0 ? 0.50 : 0.57, 0.17);
      _kitSilhouette(c, body, head, rear: true);
      c.drawImageRect(
        rear, Rect.fromLTWH(strideFrame * w, row * h, w, h),
        body, Paint()..filterQuality = FilterQuality.medium,
      );
      _kitDetails(c, body, head, rear: true);
      c.restore();
      return;
    }
    final frame = !field.active || t < field.kickAt - 0.065 ? 1
        : t < field.kickAt + 0.12 ? 2 : 3;
    final foot = Offset(x + (frame == 2 ? 8 : 0), y + 24 - (frame == 2 ? 8 : 0));
    if (_drawPlayer(c, field.camp, frame, foot, 103 - step * 12,
        lean: frame == 1 ? stride * 0.10 + lean : lean)) {
      return;
    }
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
    final flight = field.lastStrike.trajectory(t, curlDirection: field.curlDirection);
    return Offset.lerp(_ballSpot, field.target, flight.travel)!
        .translate(flight.bend, -flight.lift);
  }

  void _ball(Canvas c) {
    final f = field.active ? field.flight : 0.0;
    final style = field.lastStrike;
    var at = _ballAt(f);
    var radius = _mix(7, 4.1, f);
    if (field.active && f >= 1) {
      final after = _unit((field.time - field.arrival) / 0.48);
      if (field.outcome == _Result.save) {
        at += Offset(field.diveSide * after * 35, after * 36 - math.sin(after * math.pi) * 13);
      } else if (field.outcome == _Result.miss) {
        at += Offset((field.target.dx - 180) * after * 0.32, -after * 24);
        radius *= 1 - after * 0.58;
      } else {
        at += Offset(0, after * 23);
      }
    }
    if (f > 0 && f < 0.20 && field.cleanStrike) {
      final spark = Paint()..color = const Color(0xFFFFD27E)
          .withValues(alpha: 0.88 * (1 - f / 0.20));
      for (var i = 0; i < 7; i++) {
        final angle = i * math.pi * 2 / 7;
        final end = _ballSpot + Offset(math.cos(angle), math.sin(angle)) * (10 + f * 95);
        c.drawCircle(end, 1.6, spark);
      }
    }
    if (f > 0 && f < 1) {
      final burst = style == DuelStrike.power || style == DuelStrike.superShot;
      final length = burst ? 9 : style.isOptional ? 6 : 3;
      for (var i = length; i >= 1; i--) {
        final from = _ballAt(_unit(f - i * 0.035));
        final to = _ballAt(_unit(f - (i - 1) * 0.035));
        final glow = style.trail.withValues(alpha: (1 - i / (length + 1)) * 0.58);
        if (burst || style == DuelStrike.curl) {
          _line(c, from, to, glow, (radius * (1.7 - i / (length + 1))));
        } else {
          _oval(c, from, radius * 1.2, radius * 1.2, glow);
        }
        if (style == DuelStrike.superShot) {
          final wave = math.sin(field.time * 24 - i * 0.9) * 12;
          _line(c, from.translate(wave, 0), to.translate(-wave, 0),
              field.camp.color.withValues(alpha: 0.56), 1.8);
        }
      }
      if (burst) {
        c.drawCircle(at, radius * 2.4, Paint()
          ..shader = RadialGradient(colors: [style.trail, style.trail.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: at, radius: radius * 2.4)));
      }
    }
    c.save();
    c.translate(at.dx, at.dy);
    final spin = style == DuelStrike.panenka ? 7.0 : style == DuelStrike.curl ? 37.0 : 22.0;
    c.rotate(f * spin + (field.active && f >= 1 ? field.time * 8 : 0));
    c.drawCircle(Offset.zero, radius, _paint..color = _white);
    for (var i = 0; i < 5; i++) {
      final angle = i * math.pi * 2 / 5;
      _oval(c, Offset(math.cos(angle), math.sin(angle)) * (radius * 0.66),
          radius * 0.42, radius * 0.42, _boots);
    }
    _oval(c, Offset.zero, radius * 0.52, radius * 0.52, _boots);
    c.restore();
  }

  void _strikeFx(Canvas c) {
    if (!field.active) return;
    final style = field.lastStrike;
    if (!style.isOptional && style != DuelStrike.superShot
        && field.kit != _DuelKit.captain) return;
    final time = field.time;
    final offset = time - field.kickAt;
    final color = field.kit == _DuelKit.captain && style == DuelStrike.normal
        ? _DuelKit.captain.tint : style.trail;
    final special = style == DuelStrike.superShot;
    if (special) {
      final charge = _unit(time / field.kickAt);
      final fade = 1 - _unit((time - field.arrival) / 0.78);
      c.drawRect(Offset.zero & _pitchSize, Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, 0.55),
          radius: 0.83,
          colors: [const Color(0x00071029), const Color(0xD1071029)],
        ).createShader(Offset.zero & _pitchSize)
        ..color = Colors.white.withValues(alpha: fade));
      if (offset < 0) {
        final radius = 29 + 16 * charge;
        final ring = Rect.fromCenter(center: _ballSpot, width: radius * 2, height: radius * 0.74);
        for (var i = 0; i < 8; i++) {
          final phi = i * math.pi / 4 + time * 5;
          final near = _ballSpot + Offset(math.cos(phi) * radius, math.sin(phi) * radius * 0.37);
          final far = _ballSpot + Offset(math.cos(phi) * (radius + 29), math.sin(phi) * 40);
          final end = Offset.lerp(far, near, charge)!;
          _line(c, end, near, color.withValues(alpha: 0.68 * charge), 1.8);
          c.drawCircle(near, 2.4, Paint()..color = i.isEven ? color : field.camp.color);
        }
        c.drawOval(ring, Paint()..color = color.withValues(alpha: charge)
          ..style = PaintingStyle.stroke..strokeWidth = 1.7);
        final label = TextPainter(
          text: TextSpan(text: 'SUPER FRAPPE', style: _display(27, color: color)),
          textDirection: TextDirection.ltr,
        )..layout();
        label.paint(c, Offset(180 - label.width / 2, 29 - charge * 4));
        label.dispose();
      }
    }
    if (offset >= 0 && offset < 0.31) {
      final p = _unit(offset / 0.31);
      final radius = (special ? 70 : style == DuelStrike.power ? 45 : 28) * _ease(p) + 7;
      c.drawOval(Rect.fromCenter(center: _ballSpot, width: radius * 2, height: radius * 0.67),
        Paint()..color = color.withValues(alpha: (1 - p) * 0.88)
          ..strokeWidth = (special ? 4.0 : 2.0) * (1 - p)
          ..style = PaintingStyle.stroke);
    }
    if (field.feedback == _Result.goal && (special || field.kit == _DuelKit.captain)) {
      final p = _unit((time - field.arrival) / 0.78);
      if (p >= 1) return;
      final hit = field.target;
      final ring = Paint()..color = color.withValues(alpha: (1 - p) * 0.74)
        ..style = PaintingStyle.stroke..strokeWidth = (1 - p) * 4;
      c.drawCircle(hit, 12 + 62 * _ease(p), ring);
      for (var i = 0; i < 20; i++) {
        final a = i * 2.399963;
        final v = 36 + (i % 5) * 9;
        final direction = Offset(math.cos(a), math.sin(a));
        final end = hit + direction * (8 + v * _ease(p)) + Offset(0, p * p * 42);
        _line(c, end, end - direction * (3 + 8 * (1 - p)),
            (i.isEven ? color : field.camp.color).withValues(alpha: (1 - p) * 0.91), i.isEven ? 2.8 : 1.8);
      }
      if (field.kit == _DuelKit.captain) {
        c.save();
        c.translate(hit.dx, hit.dy + 12);
        c.scale(1.3 * _ease(_unit(p * 4)));
        _emblem(c, Offset.zero, color.withValues(alpha: (1 - p) * 0.90));
        c.restore();
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / _pitchSize.width, size.height / _pitchSize.height);
    _drawPitch(canvas);
    _drawNet(canvas);
    _keeper(canvas);
    _line(canvas, _goal.topLeft.translate(2, 2), _goal.topRight.translate(2, 2),
        const Color(0xFF71889B), 7);
    _line(canvas, _goal.topLeft, _goal.topRight, _white, 5);
    _line(canvas, _goal.topLeft, _goal.bottomLeft, _white, 5);
    _line(canvas, _goal.topRight, _goal.bottomRight, _white, 5);
    _strikeFx(canvas);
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
        text: TextSpan(
          text: field.lastStrike == DuelStrike.superShot ? 'SUPER ZIN !' : feedback.label,
          style: _display(24, color: field.lastStrike == DuelStrike.superShot
              ? DuelStrike.superShot.trail : feedback.color),
        ),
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
