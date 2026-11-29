import 'dart:async';
import 'dart:convert';
// Keep compatibility with Flutter versions that bundle Material.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'firebase_options.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'notification_service.dart';
import 'web_live_calendar_stub.dart'
    if (dart.library.js_interop) 'web_live_calendar.dart';
import 'live_reminder_reward.dart';
import 'live_presence_reward.dart';
import 'loyal_qg_reward.dart';
import 'polls_10_reward.dart';
import 'challenge_badge_service.dart';
import 'package:flame/game.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:url_launcher/url_launcher.dart';
import 'mascotte_run_game.dart';
import 'twiix_duel_game.dart';
import 'twiix_duel_leaderboard.dart';


Future<void> activateLiveReminder(
  BuildContext context,
  LiveItem live,
) async {
  final liveAt = live.scheduledAt;

  if (liveAt == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Ce live n’a pas encore de date précise.'),
      ),
    );
    return;
  }

  if (!liveAt.isAfter(DateTime.now())) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Ce live est déjà passé.'),
      ),
    );
    return;
  }

  if (liveAt.difference(DateTime.now()) <= const Duration(minutes: 15)) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Le live commence dans moins de 15 minutes.'),
      ),
    );
    return;
  }

  if (kIsWeb) {
    final messenger = ScaffoldMessenger.of(context);
    try {
      downloadLiveCalendar(liveAt: liveAt, title: live.title);
      messenger.showSnackBar(const SnackBar(
        content: Text('Ouvre le fichier téléchargé et ajoute l’événement à ton calendrier.'),
      ));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Impossible d’exporter le rappel calendrier.'),
      ));
    }
    return;
  }

  try {
    await NotificationService.scheduleLiveReminder(
      liveAt: liveAt,
      liveTitle: live.title,
    );

    final awardedPoints =
        await claimLiveReminderReward(live.id);

    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          awardedPoints > 0
              ? 'Rappel activé ✓  +$awardedPoints Twiix Points !'
              : 'Rappel activé ✓',
        ),
      ),
    );
  } catch (_) {
    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Impossible d’activer le rappel.'),
      ),
    );
  }
}
const pink = Color(0xFFFF2C7D);
const blue = Color(0xFF3C7CFF);

Future<void> syncAutomaticSecretBadges() async {
  final user = FirebaseAuth.instance.currentUser;

  if (user == null || user.isAnonymous) {
    return;
  }

  try {
    final firestore = FirebaseFirestore.instance;
    final userRef =
        firestore.collection('users').doc(user.uid);

    final userSnapshot = await userRef.get();

    if (!userSnapshot.exists) {
      return;
    }

    final data = userSnapshot.data();
    final createdAtRaw = data?['createdAt'];

    if (createdAtRaw is Timestamp) {
      final createdAt = createdAtRaw.toDate();
      final launchCutoff = DateTime(2027, 1, 1);

      if (createdAt.isBefore(launchCutoff)) {
        final badgeRef =
            userRef.collection('badges').doc('secret_beginning');

        final badgeSnapshot = await badgeRef.get();

        if (!badgeSnapshot.exists) {
          await badgeRef.set({
            'badgeId': 'secret_beginning',
            'unlockedAt': FieldValue.serverTimestamp(),
          });
        }
      }
    }

    final hour = DateTime.now().hour;

    if (hour >= 0 && hour < 5) {
      final badgeRef =
          userRef.collection('badges').doc('secret_night');

      final badgeSnapshot = await badgeRef.get();

      if (!badgeSnapshot.exists) {
        await badgeRef.set({
          'badgeId': 'secret_night',
          'unlockedAt': FieldValue.serverTimestamp(),
        });
      }
    }
  } catch (_) {
    // Un problème de badge ne doit jamais bloquer
    // le démarrage de l'application.
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TwiixStartup());
}

Future<FirebaseApp>? _startupFirebase;

Future<FirebaseApp> _ensureStartupFirebase() {
  if (Firebase.apps.isNotEmpty) {
    return Future.value(Firebase.app());
  }
  return _startupFirebase ??= _initializeStartupFirebase();
}

Future<FirebaseApp> _initializeStartupFirebase() async {
  try {
    final options = kIsWeb
        ? DefaultFirebaseOptions.webFromConfig(
            jsonDecode(await rootBundle.loadString('assets/config/firebase_web.json', cache: false))
                as Map<String, Object?>,
          )
        : DefaultFirebaseOptions.currentPlatform;
    return await Firebase.initializeApp(options: options);
  } catch (_) {
    _startupFirebase = null;
    rethrow;
  }
}

Future<void> _runStartupTask(
  String name,
  Future<void> Function() task,
) async {
  try {
    await task().timeout(const Duration(seconds: 12));
  } catch (error) {
    debugPrint('Twiix démarrage : $name : $error');
  }
}

Future<void> _finishStartup(TwiixState state) async {
  if (!kIsWeb) {
    await _runStartupTask('notifications', NotificationService.initialize);
  }
  await _runStartupTask('visite QG', () async {
    await recordQGVisit();
  });
  if (state.isLive) {
    await _runStartupTask('présence LIVE', () async {
      await claimLivePresenceReward();
    });
  }
  await _runStartupTask('badges défis', syncChallengeBadges);
  await _runStartupTask('badges secrets', syncAutomaticSecretBadges);
}

class TwiixStartup extends StatefulWidget {
  const TwiixStartup({super.key});

  @override
  State<TwiixStartup> createState() => _TwiixStartupState();
}

class _TwiixStartupState extends State<TwiixStartup> {
  TwiixState? _state;
  bool _loading = true;
  String? _error;
  Future<void>? _anonymousSignIn;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _signInIfNeeded() async {
    if (FirebaseAuth.instance.currentUser != null) return;
    try {
      await FirebaseAuth.instance.signInAnonymously();
    } finally {
      _anonymousSignIn = null;
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      await _ensureStartupFirebase()
          .timeout(const Duration(seconds: 15));

      if (kIsWeb) {
        // Wait until Firebase has restored the browser session before creating a guest.
        await FirebaseAuth.instance.authStateChanges().first
            .timeout(const Duration(seconds: 15));
      }
      if (FirebaseAuth.instance.currentUser == null) {
        _anonymousSignIn ??= _signInIfNeeded();
        await _anonymousSignIn!
            .timeout(const Duration(seconds: 15));
      }

      final state = await TwiixState.load();
      if (!mounted) return;

      setState(() {
        _state = state;
        _loading = false;
      });

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_finishStartup(state));
        }
      });
    } catch (error, stack) {
      debugPrint('Twiix ouverture : $error');
      debugPrintStack(stackTrace: stack);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = kIsWeb && error is FormatException
            ? 'Cette bêta n’est pas encore connectée à Les Twiix.'
            : 'Ouverture impossible pour le moment. Vérifie ta connexion puis réessaie.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state != null) return TwiixApp(state: state);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: Scaffold(
        backgroundColor: const Color(0xFF07070B),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Les Twiix',
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFFF2C7D),
                  ),
                ),
                const SizedBox(height: 24),
                if (_loading) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 18),
                  const Text('Ouverture du QG…'),
                ] else ...[
                  Text(
                    _error ?? 'Ouverture impossible.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => unawaited(_load()),
                    child: const Text('Réessayer'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TwiixApp extends StatelessWidget {
  final TwiixState state;
  const TwiixApp({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Les Twiix',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF07070B),
        colorScheme: const ColorScheme.dark(primary: pink, secondary: blue, surface: Color(0xFF111117)),
        useMaterial3: true,
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF111117),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        ),
      ),
      home: TwiixIntro(state: state),
    );
  }
}

class NewsItem {
  String title;
  String body;
  NewsItem(this.title, this.body);
  Map<String, dynamic> toJson() => {'title': title, 'body': body};
  factory NewsItem.fromJson(Map<String, dynamic> j) => NewsItem(j['title'] ?? '', j['content'] ?? j['body'] ?? '');
}

class LiveItem {
  String id;
  String day;
  String time;
  String title;
  bool active;
  DateTime? scheduledAt;

  LiveItem(
    this.day,
    this.time,
    this.title, {
    this.id = '',
    this.active = true,
    this.scheduledAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'day': day,
        'time': time,
        'title': title,
        'active': active,
        'scheduledAt': scheduledAt?.toIso8601String(),
      };

  factory LiveItem.fromJson(Map<String, dynamic> j) => LiveItem(
        j['day'] ?? '',
        j['time'] ?? '',
        j['title'] ?? '',
        id: j['id'] ?? '',
        active: j['active'] ?? true,
        scheduledAt: j['scheduledAt'] != null
            ? DateTime.tryParse(j['scheduledAt'])
            : null,
      );
}

class Donor {
  String name;
  int points;
  Donor(this.name, this.points);
  Map<String, dynamic> toJson() => {'name': name, 'points': points};
  factory Donor.fromJson(Map<String, dynamic> j) => Donor(j['name'] ?? '', j['points'] ?? 0);
}

class Challenge {
  String id;
  String title;
  String subtitle;
  int points;
  String type;
  bool active;
  DateTime? endAt;

  Challenge(
    this.title,
    this.subtitle,
    this.points, {
    this.id = '',
    this.type = 'custom',
    this.active = true,
    this.endAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'points': points,
        'type': type,
        'active': active,
        'endAt': endAt?.toIso8601String(),
      };

  factory Challenge.fromJson(Map<String, dynamic> j) {
    DateTime? parsedEndAt;

    final rawEndAt = j['endAt'];

    if (rawEndAt is Timestamp) {
      parsedEndAt = rawEndAt.toDate();
    } else if (rawEndAt is String) {
      parsedEndAt = DateTime.tryParse(rawEndAt);
    }

    return Challenge(
      j['title'] ?? '',
      j['subtitle'] ?? '',
      (j['points'] as num?)?.toInt() ?? 0,
      id: j['id'] ?? '',
      type: j['type'] ?? 'custom',
      active: j['active'] ?? true,
      endAt: parsedEndAt,
    );
  }
}

class PollItem {
  String id;
  String question;
  List<String> options;
  List<int> votes;
  DateTime endAt;

  PollItem({
    required this.id,
    required this.question,
    required this.options,
    required this.votes,
    required this.endAt,
  });

  bool get isFinished => DateTime.now().isAfter(endAt);

  int get totalVotes => votes.fold(0, (total, value) => total + value);
}


class TwiixState extends ChangeNotifier {
  final SharedPreferences prefs;
  bool isLive;
  List<NewsItem> news;
  List<LiveItem> lives;
  List<Donor> donors;
  List<Challenge> challenges;
  List<PollItem> polls;

  TwiixState(this.prefs, {required this.isLive, required this.news, required this.lives, required this.donors, required this.challenges, required this.polls});

  static Future<TwiixState> load() async {
    final p = await SharedPreferences.getInstance().timeout(const Duration(seconds: 5));
    List<T> decodeList<T>(String key, T Function(Map<String, dynamic>) build, List<T> fallback) {
      final raw = p.getString(key);
      if (raw == null) return fallback;
      try {
        return (jsonDecode(raw) as List).map((e) => build(Map<String, dynamic>.from(e))).toList();
      } catch (_) {
        return fallback;
      }
    }
    List<NewsItem>? firestoreNews;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('news')
          .get().timeout(const Duration(seconds: 6));
      firestoreNews = snap.docs
          .map((doc) => NewsItem.fromJson(doc.data()))
          .toList();
    } catch (_) {}

    List<LiveItem>? firestoreLives;
    try {
      final snap = await FirebaseFirestore.instance.collection('lives').get().timeout(const Duration(seconds: 6));
      final now = DateTime.now();
      firestoreLives = snap.docs.map((doc) {
        final data = doc.data();
        final timestamp = data['scheduledAt'];
        final scheduledAt = timestamp is Timestamp ? timestamp.toDate() : null;
        return LiveItem(
          data['day'] ?? '',
          data['time'] ?? '',
          data['title'] ?? '',
            id: doc.id,
          active: data['active'] ?? true,
          scheduledAt: scheduledAt,
        );
      }).where((live) => live.scheduledAt == null || live.scheduledAt!.isAfter(now)).toList();
      firestoreLives.sort((a, b) {
        if (a.scheduledAt == null) return 1;
        if (b.scheduledAt == null) return -1;
        return a.scheduledAt!.compareTo(b.scheduledAt!);
      });
    } catch (_) {}

    List<PollItem> firestorePolls = [];
    try {
      final snap = await FirebaseFirestore.instance.collection('polls').get().timeout(const Duration(seconds: 6));
      firestorePolls = snap.docs.map((doc) {
        final data = doc.data();
        final endTimestamp = data['endAt'];
        final options = List<String>.from(data['options'] ?? []);
        final votesRaw = List<dynamic>.from(data['votes'] ?? []);
        final votes = votesRaw.map((e) => (e as num).toInt()).toList();

        return PollItem(
          id: doc.id,
          question: data['question'] ?? '',
          options: options,
          votes: votes,
          endAt: endTimestamp is Timestamp
              ? endTimestamp.toDate()
              : DateTime.now(),
        );
      }).toList();

      firestorePolls.sort((a, b) => a.endAt.compareTo(b.endAt));
    } catch (_) {}


    List<Challenge>? firestoreChallenges;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('challenges')
          .get().timeout(const Duration(seconds: 6));

      final now = DateTime.now();

      firestoreChallenges = snap.docs.map((doc) {
        final data = doc.data();
        final endTimestamp = data['endAt'];

        return Challenge(
          data['title'] ?? '',
          data['subtitle'] ?? '',
          (data['points'] as num?)?.toInt() ?? 0,
          id: doc.id,
          type: data['type'] ?? 'custom',
          active: data['active'] ?? true,
          endAt: endTimestamp is Timestamp
              ? endTimestamp.toDate()
              : null,
        );
      }).where((challenge) {
        if (!challenge.active) return false;

        if (challenge.endAt != null &&
            !challenge.endAt!.isAfter(now)) {
          return false;
        }

        return true;
      }).toList();

      firestoreChallenges.sort((a, b) {
        if (a.endAt == null && b.endAt == null) return 0;
        if (a.endAt == null) return 1;
        if (b.endAt == null) return -1;
        return a.endAt!.compareTo(b.endAt!);
      });
    } catch (_) {}

    final mascotteRunChallenges = <Challenge>[
      Challenge(
        'Premier Sprint',
        'Atteins 1 000 m dans La Mascotte Run',
        20,
        id: 'mascotte_run_1000',
        type: 'mascotte_run_1000',
        active: true,
      ),
      Challenge(
        'Chasseur de Ballons',
        'Ramasse 15 ballons dans une seule partie',
        25,
        id: 'mascotte_run_15_balls',
        type: 'mascotte_run_15_balls',
        active: true,
      ),
      Challenge(
        'Mode Zin',
        'Déclenche le MODE TWIIX pendant une partie',
        30,
        id: 'mascotte_run_mode_twiix',
        type: 'mascotte_run_mode_twiix',
        active: true,
      ),
      Challenge(
        'La Meute',
        'Joue avec Wendy, Swan et Dean',
        40,
        id: 'mascotte_run_pack',
        type: 'mascotte_run_pack',
        active: true,
      ),
      Challenge(
        'Marathon Gnomi',
        'Atteins 5 000 m dans La Mascotte Run',
        100,
        id: 'mascotte_run_5000',
        type: 'mascotte_run_5000',
        active: true,
      ),
    ];

    bool? firestoreIsLive;

    try {
      final liveStateSnapshot = await FirebaseFirestore.instance
          .collection('app_state')
          .doc('live')
          .get().timeout(const Duration(seconds: 6));

      if (liveStateSnapshot.exists) {
        firestoreIsLive =
            liveStateSnapshot.data()?['isLive'] == true;
      }
    } catch (_) {}

    return TwiixState(
      p,
      isLive: firestoreIsLive ?? p.getBool('isLive') ?? false,
      news: firestoreNews ?? decodeList('news', NewsItem.fromJson, [
        NewsItem('Bienvenue dans le QG Les Twiix', 'La première vraie version de l’application communautaire démarre ici.'),
        NewsItem('Défi communautaire', 'Participe aux défis et cumule des Twiix Points.'),
      ]),
      lives: firestoreLives ?? decodeList('lives', LiveItem.fromJson, [
        LiveItem('Lundi', '17h00', 'Live TikTok'),
        LiveItem('Mercredi', '17h00', 'Live TikTok'),
        LiveItem('Vendredi', '20h30', 'MR Club Pro'),
      ]),
      donors: decodeList('donors', Donor.fromJson, [
        Donor('TwiixMaster', 3250), Donor('MaxTwiix', 2450), Donor('LaTeamTwiix', 2100), Donor('Fan2Twiix', 1870),
      ]),
      challenges: [
        ...(firestoreChallenges ??
            decodeList(
              'challenges',
              Challenge.fromJson,
              [
                Challenge(
                  'Défi de la semaine',
                  'Twiix Dance',
                  150,
                ),
                Challenge(
                  'Clip du mois',
                  'Envoie ton meilleur clip',
                  100,
                ),
                Challenge(
                  'Quiz Twiix',
                  '10 questions sur les lives',
                  80,
                ),
              ],
            )),
        ...mascotteRunChallenges.where(
          (mascotteChallenge) =>
              !(firestoreChallenges ?? const <Challenge>[])
                  .any(
            (existing) =>
                existing.id == mascotteChallenge.id,
          ),
        ),
      ],
      polls: firestorePolls,
    );
  }

  Future<void> _save() async {
    await prefs.setBool('isLive', isLive);
    await prefs.setString('news', jsonEncode(news.map((e) => e.toJson()).toList()));
    await prefs.setString('lives', jsonEncode(lives.map((e) => e.toJson()).toList()));
    await prefs.setString('donors', jsonEncode(donors.map((e) => e.toJson()).toList()));
    await prefs.setString('challenges', jsonEncode(challenges.map((e) => e.toJson()).toList()));
  }

  Future<void> addPoll(String question, List<String> options, DateTime endAt) async {
    final cleanOptions = options.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (question.trim().isEmpty || cleanOptions.length < 2) return;

    final ref = await FirebaseFirestore.instance.collection('polls').add({
      'question': question.trim(),
      'options': cleanOptions,
      'votes': List<int>.filled(cleanOptions.length, 0),
      'endAt': Timestamp.fromDate(endAt),
      'createdAt': FieldValue.serverTimestamp(),
      'active': true,
    });

    polls.add(PollItem(
      id: ref.id,
      question: question.trim(),
      options: cleanOptions,
      votes: List<int>.filled(cleanOptions.length, 0),
      endAt: endAt,
    ));
    polls.sort((a, b) => a.endAt.compareTo(b.endAt));
    notifyListeners();
  }

  Future<void> setLive(bool value) async { await FirebaseFirestore.instance.collection('app_state').doc('live').set({'isLive': value, 'updatedAt': FieldValue.serverTimestamp()}); isLive = value; notifyListeners(); await _save(); }
  Future<void> addNews(String title, String body) async {
    await FirebaseFirestore.instance.collection('news').add({
      'title': title,
      'content': body,
      'createdAt': FieldValue.serverTimestamp(),
    });
    news.insert(0, NewsItem(title, body));
    notifyListeners();
  }
  Future<void> deleteNewsByTitle(String title) async {
    final snap = await FirebaseFirestore.instance.collection('news').where('title', isEqualTo: title).limit(1).get();
    if (snap.docs.isNotEmpty) {
      await snap.docs.first.reference.delete();
      news.removeWhere((e) => e.title == title);
      notifyListeners();
    }
  }
  Future<void> addLive(String day, String time, String title, {DateTime? scheduledAt}) async { final ref = await FirebaseFirestore.instance.collection('lives').add({'day': day, 'time': time, 'title': title, 'active': true, 'scheduledAt': scheduledAt != null ? Timestamp.fromDate(scheduledAt) : null}); lives.add(LiveItem(day, time, title, id: ref.id, scheduledAt: scheduledAt)); notifyListeners(); }
Future<void> deleteLive(String title, DateTime? scheduledAt) async {    Query query = FirebaseFirestore.instance.collection('lives').where('title', isEqualTo: title);    final snap = await query.get();    for (final doc in snap.docs) {      final data = doc.data() as Map<String, dynamic>;      final ts = data['scheduledAt'];      final dt = ts is Timestamp ? ts.toDate() : null;      if (scheduledAt == null || dt?.millisecondsSinceEpoch == scheduledAt.millisecondsSinceEpoch) {        await doc.reference.delete();        break;      }    }    lives.removeWhere((l) => l.title == title && (scheduledAt == null || l.scheduledAt?.millisecondsSinceEpoch == scheduledAt.millisecondsSinceEpoch));    notifyListeners();  }
  Future<void> deletePoll(String pollId) async {
    final pollRef = FirebaseFirestore.instance.collection('polls').doc(pollId);

    final votesSnapshot = await pollRef.collection('votes').get();
    final batch = FirebaseFirestore.instance.batch();

    for (final voteDoc in votesSnapshot.docs) {
      batch.delete(voteDoc.reference);
    }

    batch.delete(pollRef);
    await batch.commit();

    polls.removeWhere((poll) => poll.id == pollId);
    notifyListeners();
  }

  Future<void> addDonor(String name, int points) async {
    donors.add(Donor(name, points));
    donors.sort((a, b) => b.points.compareTo(a.points));
    notifyListeners();
    await _save();
  }

  Future<void> updateDonor(
    Donor donor,
    String name,
    int points,
  ) async {
    donor.name = name.trim();
    donor.points = points;

    donors.sort((a, b) => b.points.compareTo(a.points));

    notifyListeners();
    await _save();
  }

  Future<void> deleteDonor(Donor donor) async {
    donors.remove(donor);
    donors.sort((a, b) => b.points.compareTo(a.points));

    notifyListeners();
    await _save();
  }
  Future<void> addChallenge(
    String title,
    String subtitle,
    int points, {
    String type = 'custom',
    DateTime? endAt,
  }) async {
    final ref = await FirebaseFirestore.instance.collection('challenges').add({
      'title': title.trim(),
      'subtitle': subtitle.trim(),
      'points': points,
      'type': type,
      'active': true,
      'endAt': endAt != null ? Timestamp.fromDate(endAt) : null,
      'createdAt': FieldValue.serverTimestamp(),
    });

    challenges.add(Challenge(
      title.trim(),
      subtitle.trim(),
      points,
      id: ref.id,
      type: type,
      active: true,
      endAt: endAt,
    ));

    notifyListeners();
  }
  Future<void> resetDemo() async { await prefs.clear(); notifyListeners(); }
}

class TwiixIntro extends StatefulWidget {
  final TwiixState state;

  const TwiixIntro({super.key, required this.state});

  @override
  State<TwiixIntro> createState() => _TwiixIntroState();
}

class _TwiixIntroState extends State<TwiixIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  int _step = 0;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
    );

    _playIntro();
  }

  Future<void> _playIntro() async {
    await Future.delayed(const Duration(milliseconds: 250));

    for (int step = 0; step < 3; step++) {
      if (!mounted) return;

      setState(() => _step = step);
      _controller
        ..reset()
        ..forward();

      await Future.delayed(
        Duration(milliseconds: step == 2 ? 850 : 650),
      );
    }

    if (!mounted) return;

    setState(() => _step = 3);
    _controller
      ..reset()
      ..forward();

    await Future.delayed(const Duration(milliseconds: 1100));

    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 500),
        pageBuilder: (_, animation, secondaryAnimation) =>
            Shell(state: widget.state),
        transitionsBuilder: (_, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: animation,
            child: child,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _counterText(String text) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final progress = Curves.elasticOut.transform(_controller.value);

        return Opacity(
          opacity: _controller.value.clamp(0.0, 1.0),
          child: Transform.scale(
            scale: 0.35 + (0.65 * progress),
            child: child,
          ),
        );
      },
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: text == 'ZIN !' ? 78 : 110,
          height: 1,
          fontWeight: FontWeight.w900,
          fontStyle: FontStyle.italic,
          letterSpacing: text == 'ZIN !' ? 3 : 0,
          color: _step == 0 ? blue : pink,
          shadows: [
            Shadow(
              color: (_step == 0 ? blue : pink).withValues(alpha: 0.9),
              blurRadius: 25,
            ),
            Shadow(
              color: (_step == 0 ? blue : pink).withValues(alpha: 0.5),
              blurRadius: 55,
            ),
          ],
        ),
      ),
    );
  }

  Widget _logoReveal() {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final progress = Curves.easeOutBack.transform(_controller.value);

        return Opacity(
          opacity: _controller.value.clamp(0.0, 1.0),
          child: Transform.scale(
            scale: 0.55 + (0.45 * progress),
            child: child,
          ),
        );
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 190,
            height: 190,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: pink.withValues(alpha: 0.35),
                  blurRadius: 55,
                  spreadRadius: 8,
                ),
                BoxShadow(
                  color: blue.withValues(alpha: 0.25),
                  blurRadius: 80,
                  spreadRadius: 10,
                ),
              ],
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/images/twiix_profile_logo.png',
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(height: 28),
          const Text(
            'Trois, deux, Zin !',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              letterSpacing: 1,
              shadows: [
                Shadow(
                  color: pink,
                  blurRadius: 20,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    String counter = '3';

    if (_step == 1) {
      counter = '2';
    } else if (_step == 2) {
      counter = 'ZIN !';
    }

    return Scaffold(
      backgroundColor: const Color(0xFF050508),
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.center,
                  radius: 0.9,
                  colors: [
                    (_step == 0 ? blue : pink).withValues(alpha: 0.16),
                    const Color(0xFF050508),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: -100,
            left: -100,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: blue.withValues(alpha: 0.20),
                    blurRadius: 100,
                    spreadRadius: 35,
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: -100,
            right: -100,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: pink.withValues(alpha: 0.20),
                    blurRadius: 100,
                    spreadRadius: 35,
                  ),
                ],
              ),
            ),
          ),
          Center(
            child: _step < 3
                ? _counterText(counter)
                : _logoReveal(),
          ),
        ],
      ),
    );
  }
}
class Shell extends StatefulWidget {
  final TwiixState state;
  const Shell({super.key, required this.state});
  @override State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
          final pages = [HomePage(state: widget.state, onNavigate: (i) => setState(() => index = i)), LivesPage(state: widget.state), ChallengesPage(state: widget.state), DonorsPage(state: widget.state), const TwiixArcadePage(), ProfilePage(state: widget.state)];
        return Scaffold(
          body: SafeArea(child: IndexedStack(index: index, children: pages)),
          bottomNavigationBar: NavigationBar(
            selectedIndex: index,
            onDestinationSelected: (i) => setState(() => index = i),
            backgroundColor: const Color(0xFF0D0D12),
            indicatorColor: const Color(0x33FF2C7D),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Accueil'),
              NavigationDestination(icon: Icon(Icons.live_tv_outlined), selectedIcon: Icon(Icons.live_tv), label: 'Lives'),
              NavigationDestination(icon: Icon(Icons.emoji_events_outlined), selectedIcon: Icon(Icons.emoji_events), label: 'Défis'),
              NavigationDestination(icon: Icon(Icons.workspace_premium_outlined), selectedIcon: Icon(Icons.workspace_premium), label: 'Donateurs'),
                NavigationDestination(icon: Icon(Icons.sports_esports_outlined), selectedIcon: Icon(Icons.sports_esports), label: 'Jeu'),
              NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profil'),
            ],
          ),
        );
      },
    );
  }
}

class PageFrame extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const PageFrame({super.key, required this.title, required this.children});
  @override
  Widget build(BuildContext context) => CustomScrollView(slivers: [
    SliverAppBar(pinned: true, backgroundColor: const Color(0xFF07070B), title: Row(children: [
      const CircleAvatar(radius: 17, backgroundImage: AssetImage('assets/images/twiix_profile_logo.png')),
      const SizedBox(width: 10), Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
    ])),
    SliverPadding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 28), sliver: SliverList(delegate: SliverChildListDelegate(children))),
  ]);
}

class HomePage extends StatelessWidget {
  final TwiixState state;
  final ValueChanged<int> onNavigate;

  const HomePage({
    super.key,
    required this.state,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final activePolls =
        state.polls.where((poll) => !poll.isFinished).toList();

    final latestPoll =
        activePolls.isEmpty ? null : activePolls.first;

    void openCommunity() {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: const Color(0xFF07070B),
            body: CommunityPage(state: state),
          ),
        ),
      );
    }

    return PageFrame(
      title: 'LES TWIIX',
      children: [
        HeroCard(isLive: state.isLive),
        const SizedBox(height: 16),

        const SectionTitle('Prochain live'),
        if (state.lives.isNotEmpty)
          InfoCard(
            icon: Icons.schedule,
            title:
                '${state.lives.first.day} • ${state.lives.first.time}',
            subtitle: state.lives.first.title,
            trailing: 'Me rappeler',
            onTrailingTap: () => activateLiveReminder(context, state.lives.first),
          ),

        if (latestPoll != null) ...[
          const SizedBox(height: 18),
          const SectionTitle('Sondage en cours'),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: openCommunity,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: cardDecoration(),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: pink.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.poll_rounded,
                      color: pink,
                      size: 27,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'NOUVEAU SONDAGE',
                          style: TextStyle(
                            color: pink,
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          latestPoll.question,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          '${latestPoll.options.length} choix • Appuie pour participer',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: pink,
                  ),
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 18),
        const SectionTitle('Le QG de la communauté'),

        Row(
          children: [
            Expanded(
              child: MiniAction(
                icon: Icons.forum_outlined,
                title: 'Communauté',
                subtitle: 'Actus & sondages',
                onTap: openCommunity,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MiniAction(
                icon: Icons.share_outlined,
                title: 'Nos Réseaux',
                subtitle: 'Suivez Les Twiix',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SocialNetworksPage(),
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        Row(
          children: [
            Expanded(
              child: MiniAction(
                icon: Icons.shopping_bag_outlined,
                title: 'Boutique',
                subtitle: 'Merch Les Twiix',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const BoutiquePage(),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MiniAction(
                icon: Icons.card_giftcard_outlined,
                title: 'Badges',
                subtitle: 'Récompenses',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const Scaffold(
                      backgroundColor: Color(0xFF07070B),
                      body: BadgesPage(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 18),
        const SectionTitle('Partenaires'),
        const _SorarePartnerCard(),
        const SizedBox(height: 18),
        const SectionTitle('Dernières actus'),

        ...state.news.take(5).map(
          (news) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: FeedCard(
              title: news.title,
              body: news.body,
            ),
          ),
        ),
      ],
    );
  }
}
class _SorarePartnerCard extends StatelessWidget {
  const _SorarePartnerCard();

  static const _code = 'TWIIX';
  static const _gold = Color(0xFFFFD47A);
  static final _sorareUrl = Uri.https('sorare.com', '/fr');

  Future<void> _copyCode(BuildContext context) async {
    var message = 'Code TWIIX copié !';
    try {
      await Clipboard.setData(const ClipboardData(text: _code));
    } catch (_) {
      message = 'Copie impossible. Le code est TWIIX.';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openSorare(BuildContext context) async {
    try {
      if (await launchUrl(_sorareUrl, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {
      // Show the same message if Android cannot open the link.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Impossible d’ouvrir Sorare.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF2B2016), Color(0xFF17131A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: _gold.withValues(alpha: 0.38)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.style_outlined, color: _gold, size: 30),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Sorare × Les Twiix',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            '50 Gems offertes pour ouvrir un pack Gold',
            style: TextStyle(
              color: _gold,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Avec le code TWIIX, selon les conditions de l’offre Sorare.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => unawaited(_copyCode(context)),
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: const Text('Copier TWIIX'),
              ),
              TextButton.icon(
                onPressed: () => unawaited(_openSorare(context)),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Ouvrir Sorare'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class HeroCard extends StatefulWidget {
  final bool isLive;

  const HeroCard({
    super.key,
    required this.isLive,
  });

  @override
  State<HeroCard> createState() => _HeroCardState();
}

class _HeroCardState extends State<HeroCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _pulse = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _sleepZ({
    required String text,
    required double right,
    required double bottom,
    required double delay,
    required double fontSize,
  }) {
    final raw = (_controller.value + delay) % 1.0;
    final rise = raw * 24.0;

    final opacity = raw < 0.20
        ? raw / 0.20
        : raw > 0.75
            ? (1.0 - raw) / 0.25
            : 1.0;

    return Positioned(
      right: right,
      bottom: bottom + rise,
      child: Opacity(
        opacity: opacity.clamp(0.0, 1.0),
        child: Text(
          text,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            fontFamily: 'monospace',
            color: const Color(0xFFB8D7FF),
            shadows: const [
              Shadow(
                color: Color(0xFF3C7CFF),
                blurRadius: 8,
              ),
              Shadow(
                color: Color(0xAA000000),
                offset: Offset(2, 2),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final imagePath = widget.isLive
        ? 'assets/images/twiix_live_pixel.webp'
        : 'assets/images/twiix_offline_pixel.webp';

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final imageScale = widget.isLive
            ? 1.0 + (_pulse.value * 0.035)
            : 1.0 + (_pulse.value * 0.025);

        final glowOpacity = widget.isLive
            ? 0.25 + (_pulse.value * 0.45)
            : 0.18 + (_pulse.value * 0.30);

        final glowColor = widget.isLive
            ? const Color(0xFFFF235D)
            : const Color(0xFF3C7CFF);

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 500),
          child: Container(
            key: ValueKey(widget.isLive),
            height: 220,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: glowColor.withValues(
                  alpha: 0.55 + (_pulse.value * 0.25),
                ),
                width: widget.isLive ? 1.6 : 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: glowColor.withValues(alpha: glowOpacity),
                  blurRadius: 12 + (_pulse.value * 28),
                  spreadRadius: _pulse.value * 5,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(23),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Transform.scale(
                    scale: imageScale,
                    child: FittedBox(
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      child: SizedBox(
                        width: 1700,
                        height: 760,
                        child: Image.asset(
                          imagePath,
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                        ),
                      ),
                    ),
                  ),

                  if (!widget.isLive) ...[
                    _sleepZ(
                      text: 'Z',
                      right: 42,
                      bottom: 88,
                      delay: 0.00,
                      fontSize: 18,
                    ),
                    _sleepZ(
                      text: 'Z',
                      right: 27,
                      bottom: 108,
                      delay: 0.33,
                      fontSize: 23,
                    ),
                    _sleepZ(
                      text: 'Z',
                      right: 10,
                      bottom: 130,
                      delay: 0.66,
                      fontSize: 29,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
class LivesPage extends StatelessWidget {
  final TwiixState state;
  const LivesPage({super.key, required this.state});
  @override Widget build(BuildContext context) => PageFrame(title: 'Planning des lives', children: [
    ...state.lives.where((l) => l.scheduledAt == null || l.scheduledAt!.isAfter(DateTime.now())).map((l) => Padding(padding: const EdgeInsets.only(bottom: 10), child: InfoCard(icon: Icons.live_tv, title: '${l.day} • ${l.time}', subtitle: l.title, trailing: kIsWeb ? 'Calendrier' : 'Rappel', onTrailingTap: () => activateLiveReminder(context, l)))),
  ]);
}



class BoutiquePage extends StatelessWidget {
  const BoutiquePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07070B),
      appBar: AppBar(
        backgroundColor: const Color(0xFF07070B),
        elevation: 0,
        title: const Text(
          'Boutique',
          style: TextStyle(
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset(
                'assets/images/boutique_twiix.webp',
                width: double.infinity,
                fit: BoxFit.cover,
              ),
            ),

            const SizedBox(height: 24),

            const Text(
              'BOUTIQUE LES TWIIX',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.8,
              ),
            ),

            const SizedBox(height: 10),

            const Text(
              'Le merch officiel Les Twiix arrive bientôt.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 16,
                height: 1.4,
              ),
            ),

            const SizedBox(height: 6),

            const Text(
              'Maillots, vêtements et bien plus encore.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white54,
                fontSize: 14,
              ),
            ),

            const SizedBox(height: 26),

            Container(
              height: 58,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(
                  colors: [
                    Color(0xFF8E123E),
                    Color(0xFFFF2C7D),
                  ],
                ),
              ),
              alignment: Alignment.center,
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.shopping_bag_outlined,
                    color: Colors.white,
                  ),
                  SizedBox(width: 10),
                  Text(
                    'BIENTÔT DISPONIBLE',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SocialNetworksPage extends StatelessWidget {
  const SocialNetworksPage({super.key});

  static final Uri _instagramUri = Uri.parse(
    'https://www.instagram.com/les_twiix?stkn=MWxybmNwaHNsamNvbA==',
  );

  // Vérifie juste que ce lien correspond bien à votre compte réel.
  static final Uri _tiktokUri = Uri.parse(
    'https://www.tiktok.com/@les_twiix',
  );

  static final Uri _youtubeUri = Uri.parse(
    'https://www.youtube.com/@lestwiix',
  );

  Future<void> _openUrl(BuildContext context, Uri uri) async {
    final ok = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );

    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible d’ouvrir ce réseau pour le moment.'),
        ),
      );
    }
  }

  Widget _socialCard({
    required BuildContext context,
    required String imagePath,
    required String title,
    required String subtitle,
    required Uri uri,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () => _openUrl(context, uri),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF111116),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Image.asset(
                imagePath,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: const Color(0xFF17171D),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.image_outlined,
                    size: 52,
                    color: Colors.white38,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.open_in_new_rounded,
                    color: Color(0xFFFF2C7D),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07070B),
      appBar: AppBar(
        backgroundColor: const Color(0xFF07070B),
        elevation: 0,
        title: const Text(
          'Nos Réseaux',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            const Text(
              'Rejoignez la communauté Les Twiix',
              style: TextStyle(
                fontSize: 18,
                color: Colors.white70,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 22),

            _socialCard(
              context: context,
              imagePath: 'assets/images/social_instagram.webp',
              title: 'Instagram',
              subtitle: 'Coulisses, moments et actualités',
              uri: _instagramUri,
            ),

            const SizedBox(height: 18),

            _socialCard(
              context: context,
              imagePath: 'assets/images/social_tiktok.webp',
              title: 'TikTok',
              subtitle: 'Lives, extraits et délires',
              uri: _tiktokUri,
            ),

            const SizedBox(height: 18),

            _socialCard(
              context: context,
              imagePath: 'assets/images/social_youtube.webp',
              title: 'YouTube',
              subtitle: 'Vidéos, best of et moments forts',
              uri: _youtubeUri,
            ),
          ],
        ),
      ),
    );
  }
}

class ChallengesPage extends StatelessWidget {
  final TwiixState state;

  const ChallengesPage({
    super.key,
    required this.state,
  });

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null || user.isAnonymous) {
      return PageFrame(
        title: 'Défis & Twiix Points',
        children: state.challenges
            .map((c) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ChallengeCard(
                    title: c.title,
                    subtitle: c.subtitle,
                    points: c.points,
                  ),
                ))
            .toList(),
      );
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('challengeRewards')
          .snapshots(),
      builder: (context, snapshot) {
        final completedIds =
            snapshot.data?.docs.map((doc) => doc.id).toSet() ??
                <String>{};

        return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          future: FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .collection('progress')
              .doc('polls')
              .get(),
          builder: (context, progressSnapshot) {
            final pollCount =
                (progressSnapshot.data?.data()?['count'] as num?)
                        ?.toInt() ??
                    0;

            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(user.uid)
                  .snapshots(),
              builder: (context, userSnapshot) {
                final userData = userSnapshot.data?.data();
                final career = userData?['mascotteRunCareer'];

                final playedSkins = <String>{};
                final skinsRaw = userData?['mascotteRunSkinsPlayed'];

                if (skinsRaw is List) {
                  for (final skin in skinsRaw) {
                    if (skin is String) {
                      playedSkins.add(skin);
                    }
                  }
                }

                final packProgress = [
                  'wendy',
                  'swan',
                  'dean',
                ].where(playedSkins.contains).length;

                var bestDistance = 0;
                var bestBalls = 0;

                if (career is Map) {
                  final distanceValue = career['bestDistance'];
                  if (distanceValue is num) {
                    bestDistance = distanceValue.toInt();
                  }

                  final ballsValue = career['bestBalls'];
                  if (ballsValue is num) {
                    bestBalls = ballsValue.toInt();
                  }
                }

                return PageFrame(
          title: 'Défis & Twiix Points',
          children: state.challenges
              .map((c) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: ChallengeCard(
                      title: c.title,
                      subtitle: c.subtitle,
                      points: c.points,
                      completed: completedIds.contains(c.id),
                      progress: c.type == 'polls_10'
                          ? pollCount
                          : c.id == 'mascotte_run_1000'
                              ? bestDistance
                              : c.id == 'mascotte_run_15_balls'
                                  ? bestBalls
                                  : c.id == 'mascotte_run_pack'
                                      ? packProgress
                                      : c.id == 'mascotte_run_5000'
                                          ? bestDistance
                                          : null,
                      target: c.type == 'polls_10'
                          ? 10
                          : c.id == 'mascotte_run_1000'
                              ? 1000
                              : c.id == 'mascotte_run_15_balls'
                                  ? 15
                                  : c.id == 'mascotte_run_pack'
                                      ? 3
                                      : c.id == 'mascotte_run_5000'
                                          ? 5000
                                          : null,
                      progressLabel: c.type == 'polls_10'
                          ? '${pollCount.clamp(0, 10)} / 10 votes'
                          : c.id == 'mascotte_run_1000'
                              ? '${bestDistance.clamp(0, 1000)} / 1000 m'
                              : c.id == 'mascotte_run_15_balls'
                                  ? '${bestBalls.clamp(0, 15)} / 15 ballons'
                                  : c.id == 'mascotte_run_pack'
                                      ? '$packProgress / 3 personnages'
                                      : c.id == 'mascotte_run_5000'
                                          ? '${bestDistance.clamp(0, 5000)} / 5000 m'
                                          : null,
                    ),
                  ))
              .toList(),
                );
              },
            );
          },
        );
      },
    );
  }
}

class DonorsPage extends StatelessWidget {
  final TwiixState state;
  const DonorsPage({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final sorted = [...state.donors]
      ..sort((a, b) => b.points.compareTo(a.points));

    return PageFrame(
      title: 'Donateurs',
      children: [
        const Text(
          'TOP DONATEURS',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Hall of Fame',
          style: TextStyle(color: Colors.white60),
        ),
        const SizedBox(height: 16),

        ...List.generate(
          sorted.length,
          (i) => DonorTile(
            rank: i + 1,
            donor: sorted[i],
          ),
        ),

        const SizedBox(height: 18),

        const InfoCard(
          icon: Icons.privacy_tip_outlined,
          title: 'Respect de la vie privée',
          subtitle:
              'Un donateur pourra masquer son montant ou choisir de ne pas apparaître publiquement.',
        ),

        const SizedBox(height: 28),

        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF111117),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: const Color(0x33FF2C7D),
            ),
          ),
          child: Column(
            children: [
              Container(
                width: 62,
                height: 62,
                decoration: const BoxDecoration(
                  color: Color(0x22FF2C7D),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.favorite_rounded,
                  color: Color(0xFFFF2C7D),
                  size: 32,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'SOUTENIR LES TWIIX',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Vous aimez l’aventure Les Twiix ? Vous pouvez nous soutenir avec un don libre.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Aucune récompense, aucun Twiix Point et aucun avantage n’est accordé en échange.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFF2C7D),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Le lien de don sera bientôt disponible',
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.volunteer_activism_rounded),
                  label: const Text(
                    'FAIRE UN DON',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),


      ],
    );
  }
}

class CommunityPage extends StatelessWidget {
  final TwiixState state;

  const CommunityPage({
    super.key,
    required this.state,
  });

  @override
  Widget build(BuildContext context) {
    final activePolls =
        state.polls.where((poll) => !poll.isFinished).toList();

    final finishedPolls =
        state.polls.where((poll) => poll.isFinished).toList();

    Widget sectionHeader(IconData icon, String text) {
      return Row(
        children: [
          Icon(icon, color: pink, size: 20),
          const SizedBox(width: 8),
          Text(
            text,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      );
    }


    return PageFrame(
      title: 'Communauté',
      children: [
        sectionHeader(Icons.poll_outlined, 'Sondages en cours'),
        const SizedBox(height: 10),

        if (activePolls.isEmpty)
          const InfoCard(
            icon: Icons.poll_outlined,
            title: 'Aucun sondage en cours',
            subtitle: 'Les prochains sondages apparaîtront ici.',
          )
        else
          ...activePolls.map(
            (poll) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: PollCard(poll: poll, state: state),
            ),
          ),

        const SizedBox(height: 22),

        sectionHeader(Icons.campaign_outlined, 'Actualités'),
        const SizedBox(height: 10),

        if (state.news.isEmpty)
          const Text(
            'Aucune actualité pour le moment.',
            style: TextStyle(color: Colors.white60),
          )
        else
          ...state.news.map(
            (news) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: FeedCard(
                title: news.title,
                body: news.body,
              ),
            ),
          ),

        if (finishedPolls.isNotEmpty) ...[
          const SizedBox(height: 22),
          sectionHeader(Icons.history_rounded, 'Sondages terminés'),
          const SizedBox(height: 10),

          ...finishedPolls.map(
            (poll) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: PollCard(poll: poll, state: state),
            ),
          ),
        ],
      ],
    );
  }
}
class PollCard extends StatefulWidget {
  final PollItem poll;
  final TwiixState state;
  const PollCard({super.key, required this.poll, required this.state});

  @override
  State<PollCard> createState() => _PollCardState();
}

class _PollCardState extends State<PollCard> {
  late final Future<bool> _canManageFuture;

  @override
  void initState() {
    super.initState();
    _canManageFuture = canManagePoll();
  }

  Future<void> vote(int optionIndex) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || widget.poll.isFinished) return;

    bool unlockedFirstVote = false;
    final unlockedProgressBadges = <String>[];

    final firestore = FirebaseFirestore.instance;

    final voteRef = firestore
        .collection('polls')
        .doc(widget.poll.id)
        .collection('votes')
        .doc(user.uid);

    final progressRef = firestore
        .collection('users')
        .doc(user.uid)
        .collection('progress')
        .doc('polls');

    DocumentReference<Map<String, dynamic>>? activePollChallengeRef;
    int activePollChallengePoints = 0;

    if (!user.isAnonymous) {
      try {
        final challengeSnapshot = await firestore
            .collection('challenges')
            .where('type', isEqualTo: 'poll_vote')
            .get();

        final now = DateTime.now();

        for (final doc in challengeSnapshot.docs) {
          final data = doc.data();
          final active = data['active'] == true;
          final endAtRaw = data['endAt'];
          final endAt =
              endAtRaw is Timestamp ? endAtRaw.toDate() : null;

          if (active &&
              (endAt == null || endAt.isAfter(now))) {
            activePollChallengeRef = doc.reference;
            activePollChallengePoints =
                (data['points'] as num?)?.toInt() ?? 0;
            break;
          }
        }
      } catch (_) {
        // Le vote reste disponible même si les défis sont indisponibles.
      }
    }

    try {
      final existingVote = await voteRef.get();

      if (existingVote.exists) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tu as déjà voté à ce sondage.'),
          ),
        );
        return;
      }

      final activePollChallengeId = activePollChallengeRef?.id;

      final transactionResult =
          await firestore.runTransaction<List<int>>(
        (transaction) async {
          final progressSnapshot =
              await transaction.get(progressRef);

          final progressData = progressSnapshot.data();
          final currentCount =
              (progressData?['count'] as num?)?.toInt() ?? 0;

          final nextCount = currentCount + 1;
          int awardedPoints = 0;

          DocumentReference<Map<String, dynamic>>? rewardRef;
          DocumentSnapshot<Map<String, dynamic>>? rewardSnapshot;
          DocumentSnapshot<Map<String, dynamic>>? userSnapshot;

          final userRef =
              firestore.collection('users').doc(user.uid);

          if (activePollChallengeId != null &&
              activePollChallengePoints > 0 &&
              !user.isAnonymous) {
            rewardRef = userRef
                .collection('challengeRewards')
                .doc(activePollChallengeId);

            rewardSnapshot = await transaction.get(rewardRef);
            userSnapshot = await transaction.get(userRef);
          }

          transaction.set(voteRef, {
            'optionIndex': optionIndex,
            'votedAt': FieldValue.serverTimestamp(),
          });

          transaction.set(progressRef, {
            'count': nextCount,
            'lastPollId': widget.poll.id,
            'updatedAt': FieldValue.serverTimestamp(),
          });

          if (rewardRef != null &&
              rewardSnapshot != null &&
              !rewardSnapshot.exists &&
              userSnapshot != null &&
              userSnapshot.exists &&
                activePollChallengeId != null) {
            final userData = userSnapshot.data();
            final currentPoints =
                (userData?['twiixPoints'] as num?)?.toInt() ?? 0;

            transaction.set(rewardRef, {
              'challengeId': activePollChallengeId,
              'type': 'poll_vote',
              'points': activePollChallengePoints,
              'sourcePollId': widget.poll.id,
              'awardedAt': FieldValue.serverTimestamp(),
            });

            transaction.update(userRef, {
              'twiixPoints':
                  currentPoints + activePollChallengePoints,
              'lastChallengeRewardId':
                  activePollChallengeId,
            });

            awardedPoints = activePollChallengePoints;
          }

          return [nextCount, awardedPoints];
        },
      );

      final newVoteCount = transactionResult[0];

      debugPrint(
        'POLL DEBUG >>> uid=${user.uid} '
        'poll=${widget.poll.id} '
        'newVoteCount=$newVoteCount '
        'anonymous=${user.isAnonymous}',
      );

      final awardedPolls10Points =
          await claimPolls10Reward(newVoteCount);

      if (awardedPolls10Points > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '+$awardedPolls10Points Twiix Points Marathon du vote !',
            ),
          ),
        );
      }

      final awardedChallengePoints = transactionResult[1];
      if (awardedChallengePoints > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '+$awardedChallengePoints Twiix Points gagnés !',
            ),
          ),
        );
      }

      if (!user.isAnonymous) {
        Future<bool> unlockBadge(String badgeId) async {
          final badgeRef = firestore
              .collection('users')
              .doc(user.uid)
              .collection('badges')
              .doc(badgeId);

          final badgeSnapshot = await badgeRef.get();

          if (badgeSnapshot.exists) {
            return false;
          }

          await badgeRef.set({
            'badgeId': badgeId,
            'unlockedAt': FieldValue.serverTimestamp(),
          });

          return true;
        }

        try {
          unlockedFirstVote = await unlockBadge('first_vote');

          if (newVoteCount >= 10 &&
              await unlockBadge('polls_10')) {
            unlockedProgressBadges.add('Habitué des sondages');
          }

          if (newVoteCount >= 50 &&
              await unlockBadge('polls_50')) {
            unlockedProgressBadges.add('Expert des sondages');
          }

          if (newVoteCount >= 100 &&
              await unlockBadge('polls_100')) {
            unlockedProgressBadges.add('Légende des sondages');
          }
        } catch (e, st) {
          debugPrint('BADGE ERROR >>> $e');
          debugPrintStack(
            label: 'BADGE STACK',
            stackTrace: st,
          );

          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 12),
                content: Text(
                  'BADGE ERROR : $e',
                ),
              ),
            );
          }
        }
      }

      if (!mounted) return;

      if (unlockedFirstVote) {
        await showBadgeUnlockAnimation();
      }

      if (!mounted) return;

      if (unlockedProgressBadges.isNotEmpty) {
        for (final badgeName in unlockedProgressBadges) {
          if (!mounted) return;

          switch (badgeName) {
            case 'Habitué des sondages':
              await showBadgeUnlockAnimation(
                title: 'Habitué des sondages',
                imagePath: 'assets/images/badges/habitue_sondages_10.png',
                message: '10 sondages Twiix à ton actif !',
              );
              break;
            case 'Expert des sondages':
              await showBadgeUnlockAnimation(
                title: 'Expert des sondages',
                imagePath: 'assets/images/badges/expert_sondages_50.png',
                message: '50 sondages Twiix à ton actif !',
              );
              break;
            case 'Légende des sondages':
              await showBadgeUnlockAnimation(
                title: 'Légende des sondages',
                imagePath: 'assets/images/badges/legende_sondages_100.png',
                message: '100 sondages Twiix à ton actif. Légendaire !',
              );
              break;
          }
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Vote enregistré !'),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible d’enregistrer le vote.'),
        ),
      );
    }
  }

  Future<void> showBadgeUnlockAnimation({
    String title = 'Premier vote',
    String imagePath = 'assets/images/badges/premier_vote.png',
    String message = 'Tu viens de débloquer ton premier badge Twiix !',
  }) async {
    if (!mounted) return;

    final navigator = Navigator.of(context, rootNavigator: true);

    final dialogFuture = showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Badge débloqué',
      barrierColor: Colors.black.withValues(alpha: 0.82),
      transitionDuration: const Duration(milliseconds: 650),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Material(
          color: Colors.transparent,
          child: Center(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 32),
              padding: const EdgeInsets.fromLTRB(26, 30, 26, 26),
              decoration: BoxDecoration(
                color: const Color(0xFF121218),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: pink.withValues(alpha: 0.8),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: pink.withValues(alpha: 0.30),
                    blurRadius: 40,
                    spreadRadius: 8,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'BADGE DÉBLOQUÉ',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: pink,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2,
                    ),
                  ),
                  SizedBox(height: 22),
                    Image.asset(
                      imagePath,
                      width: 140,
                      height: 140,
                      fit: BoxFit.contain,
                    ),
                  SizedBox(height: 18),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: Curves.elasticOut,
          reverseCurve: Curves.easeIn,
        );

        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(
              begin: 0.45,
              end: 1,
            ).animate(curvedAnimation),
            child: child,
          ),
        );
      },
    );

    await Future.delayed(const Duration(milliseconds: 2600));

    if (mounted && navigator.canPop()) {
      navigator.pop();
    }

    await dialogFuture;
  }

  Future<bool> canManagePoll() async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null || user.isAnonymous) {
      return false;
    }

    try {
      final adminDoc = await FirebaseFirestore.instance
          .collection('admins')
          .doc(user.uid)
          .get();

      final data = adminDoc.data();
      final active = data?['active'] == true;
      final role = data?['role'];

      return active && (role == 'owner' || role == 'twiix');
    } catch (_) {
      return false;
    }
  }

  Future<void> confirmDeletePoll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer ce sondage ?'),
        content: Text(
          '${widget.poll.question}\n\nLes votes associés seront également supprimés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await widget.state.deletePoll(widget.poll.id);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sondage supprimé.'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible de supprimer le sondage.'),
        ),
      );
    }
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> get votesStream {
    return FirebaseFirestore.instance
        .collection('polls')
        .doc(widget.poll.id)
        .collection('votes')
        .snapshots();
  }


  @override
  Widget build(BuildContext context) {
    final finished = widget.poll.isFinished;
    final end = widget.poll.endAt;
    final endText =
        '${end.day.toString().padLeft(2, '0')}/${end.month.toString().padLeft(2, '0')}/${end.year} à ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: votesStream,
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? [];
        final currentUid = FirebaseAuth.instance.currentUser?.uid;

        final voteCounts = List<int>.filled(widget.poll.options.length, 0);
        int? myVote;

        for (final doc in docs) {
          final optionIndex = doc.data()['optionIndex'];

          if (optionIndex is int &&
              optionIndex >= 0 &&
              optionIndex < voteCounts.length) {
            voteCounts[optionIndex]++;

            if (doc.id == currentUid) {
              myVote = optionIndex;
            }
          }
        }

        final totalVotes =
            voteCounts.fold<int>(0, (total, value) => total + value);

        final hasVoted = myVote != null;
        final showResults = finished || hasVoted;

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0x22FF2C7D),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.poll_outlined,
                        color: pink,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.poll.question,
                            style: const TextStyle(
                              fontSize: 18,
                              height: 1.2,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            finished
                                ? 'Sondage terminé'
                                : hasVoted
                                    ? 'Vote enregistré • Fin : $endText'
                                    : 'Fin : $endText',
                            style: TextStyle(
                              color: finished
                                  ? Colors.white38
                                  : Colors.white54,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    FutureBuilder<bool>(
                      future: _canManageFuture,
                      builder: (context, adminSnapshot) {
                        if (adminSnapshot.data != true) {
                          return const SizedBox.shrink();
                        }

                        return IconButton(
                          tooltip: 'Supprimer le sondage',
                          visualDensity: VisualDensity.compact,
                          onPressed: confirmDeletePoll,
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.white38,
                            size: 21,
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),

              ...List.generate(widget.poll.options.length, (i) {
                final votes = voteCounts[i];
                final percent = totalVotes == 0
                    ? 0
                    : ((votes / totalVotes) * 100).round();

                  if (showResults) {
                    final isMyVote = myVote == i;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF15151C),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isMyVote
                                  ? pink
                                  : Colors.white.withValues(alpha: 0.08),
                              width: isMyVote ? 1.3 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.poll.options[i],
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (isMyVote) ...[
                                      const SizedBox(height: 5),
                                      const Row(
                                        children: [
                                          Icon(
                                            Icons.check_circle,
                                            size: 14,
                                            color: pink,
                                          ),
                                          SizedBox(width: 5),
                                          Text(
                                            'Ton vote',
                                            style: TextStyle(
                                              color: pink,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '$percent%',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: isMyVote ? pink : Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton(
                      onPressed: () => vote(i),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 48),
                        alignment: Alignment.centerLeft,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.10),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        widget.poll.options[i],
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  );
                }),

                if (showResults)
                  Text(
                    '$totalVotes vote${totalVotes > 1 ? 's' : ''}',
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}


class BadgesPage extends StatelessWidget {
  const BadgesPage({super.key});

  static const badges = [
    {
      'id': 'first_vote',
      'image': 'assets/images/badges/premier_vote.png',
      'title': 'Premier vote',
      'description': 'Tu as participé à ton premier sondage Twiix.',
      'howTo': 'Participe à ton premier sondage de la communauté.',
      'icon': Icons.how_to_vote_rounded,
      'secret': false,
    },
    {
      'id': 'polls_10',
      'image': 'assets/images/badges/habitue_sondages_10.png',
      'title': 'Habitué des sondages',
      'description': '10 sondages Twiix à ton actif.',
      'howTo': 'Participe à 10 sondages différents.',
      'icon': Icons.poll_rounded,
      'secret': false,
    },
    {
      'id': 'polls_50',
      'image': 'assets/images/badges/expert_sondages_50.png',
      'title': 'Expert des sondages',
      'description': 'Tu es devenu un véritable expert des sondages Twiix.',
      'howTo': 'Participe à 50 sondages différents.',
      'icon': Icons.workspace_premium_rounded,
      'secret': false,
    },
    {
      'id': 'polls_100',
      'image': 'assets/images/badges/legende_sondages_100.png',
      'title': 'Légende des sondages',
      'description': '100 sondages : tu entres dans la légende.',
      'howTo': 'Participe à 100 sondages différents.',
      'icon': Icons.diamond_rounded,
      'secret': false,
    },
    {
      'id': 'first_challenge',
      'image': 'assets/images/badges/premier_defi.png',
      'title': 'Premier défi',
      'description': 'Tu as relevé ton premier défi Twiix.',
      'howTo': 'Participe à ton premier défi.',
      'icon': Icons.sports_esports_rounded,
      'secret': false,
    },
    {
      'id': 'challenges_10',
      'image': 'assets/images/badges/competiteur_10.png',
      'title': 'Compétiteur',
      'description': '10 défis Twiix relevés.',
      'howTo': 'Participe à 10 défis différents.',
      'icon': Icons.emoji_events_rounded,
      'secret': false,
    },
    {
      'id': 'challenges_50',
      'image': 'assets/images/badges/maitre_defis_50.png',
      'title': 'Maître des défis',
      'description': 'Tu maîtrises les défis Twiix.',
      'howTo': 'Réalise 50 défis.',
      'icon': Icons.military_tech_rounded,
      'secret': false,
    },
    {
      'id': 'challenges_100',
      'image': 'assets/images/badges/legende_twiix_100.png',
      'title': 'Légende Twiix',
      'description': '100 défis accomplis. Un exploit légendaire.',
      'howTo': 'Réalise 100 défis.',
      'icon': Icons.diamond_rounded,
      'secret': false,
    },
    {
      'id': 'first_event',
      'image': 'assets/images/badges/present_rendez_vous.png',
      'title': 'Présent au rendez-vous',
      'description': 'Tu as participé à ton premier événement Twiix.',
      'howTo': 'Participe à ton premier événement Twiix.',
      'icon': Icons.event_available_rounded,
      'secret': false,
    },
    {
      'id': 'twiix_supporter',
      'image': 'assets/images/badges/supporter_twiix.png',
      'title': 'Supporter Twiix',
      'description': 'Tu fais partie des membres fidèles de la communauté.',
      'howTo': 'Montre ta fidélité à la communauté Twiix.',
      'icon': Icons.shield_rounded,
      'secret': false,
    },

    // BADGES SECRETS
    {
      'id': 'secret_zin',
      'image': 'assets/images/badges/zin.png',
      'title': 'ZIN !',
      'description': 'Trois, deux... ZIN ! Tu as découvert un secret Twiix.',
      'howTo': 'Condition secrète.',
      'icon': Icons.bolt_rounded,
      'secret': true,
    },
    {
      'id': 'secret_beginning',
      'image': 'assets/images/badges/depuis_le_debut.png',
      'title': 'Depuis le début',
      'description': 'Tu fais partie de ceux qui étaient là dès les débuts.',
      'howTo': 'Condition secrète.',
      'icon': Icons.history_rounded,
      'secret': true,
    },
    {
      'id': 'secret_night',
      'image': 'assets/images/badges/oiseau_de_nuit.png',
      'title': 'Oiseau de nuit',
      'description': 'Les meilleurs sont là quand les autres dorment.',
      'howTo': 'Condition secrète.',
      'icon': Icons.nightlight_round,
      'secret': true,
    },
    {
      'id': 'secret_chosen',
      'image': 'assets/images/badges/elu_des_twiix.png',
      'title': 'Élu des Twiix',
      'description': 'Une distinction exceptionnelle accordée personnellement par les Twiix.',
      'howTo': 'Ce badge ne peut être attribué que par les Twiix.',
      'icon': Icons.auto_awesome_rounded,
      'secret': true,
    },
  ];

  void showBadgeDetails(
    BuildContext context,
    Map<String, Object> badge,
    bool unlocked,
  ) {
    final secret = badge['secret'] as bool;

    if (secret && !unlocked) {
      showModalBottomSheet(
        context: context,
        backgroundColor: const Color(0xFF121218),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => const Padding(
          padding: EdgeInsets.fromLTRB(24, 30, 24, 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lock_rounded,
                size: 70,
                color: Colors.white38,
              ),
              SizedBox(height: 18),
              Text(
                '???',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4,
                ),
              ),
              SizedBox(height: 12),
              Text(
                'Badge secret',
                style: TextStyle(
                  color: pink,
                  fontWeight: FontWeight.w900,
                ),
              ),
              SizedBox(height: 8),
              Text(
                'Continue à participer à la communauté Twiix pour découvrir comment le débloquer.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            ],
          ),
        ),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF121218),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              badge['icon'] as IconData,
              size: 72,
              color: unlocked ? pink : Colors.white38,
            ),
            const SizedBox(height: 16),
            Text(
              badge['title'] as String,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              badge['description'] as String,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              unlocked ? 'Débloqué' : 'Comment le débloquer',
              style: TextStyle(
                color: unlocked ? pink : Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              badge['howTo'] as String,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60),
            ),
            if (unlocked) ...[
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () async {
                    final user = FirebaseAuth.instance.currentUser;

                    if (user == null || user.isAnonymous) {
                      return;
                    }

                    await FirebaseFirestore.instance
                        .collection('users')
                        .doc(user.uid)
                        .set(
                      {
                        'featuredBadgeId': badge['id'] as String,
                      },
                      SetOptions(merge: true),
                    );

                    if (!context.mounted) return;

                    Navigator.pop(context);

                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '${badge['title']} est maintenant ton badge favori.',
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.push_pin_rounded),
                  label: const Text('Afficher sur ma Carte du QG'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return PageFrame(
      title: 'Badges & Récompenses',
      children: [
        if (user == null)
          const InfoCard(
            icon: Icons.lock_outline,
            title: 'Connexion requise',
            subtitle: 'Connecte-toi pour voir ta collection de badges.',
          )
        else
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('users')
                .doc(user.uid)
                .collection('badges')
                .snapshots(),
            builder: (context, snapshot) {
              final unlockedIds =
                  snapshot.data?.docs.map((doc) => doc.id).toSet() ??
                      <String>{};

              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: badges.length,
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 0.92,
                ),
                itemBuilder: (context, index) {
                  final badge = badges[index];
                  final unlocked =
                      unlockedIds.contains(badge['id'] as String);
                  final secret = badge['secret'] as bool;
                  final hidden = secret && !unlocked;

                  return InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () =>
                        showBadgeDetails(context, badge, unlocked),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF121218),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: unlocked
                              ? pink.withValues(alpha: 0.5)
                              : Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Opacity(
                        opacity: unlocked ? 1 : 0.42,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                if (hidden)
                                  const Icon(
                                    Icons.help_outline_rounded,
                                    size: 70,
                                    color: Colors.white70,
                                  )
                                else
                                  Image.asset(
                                    badge['image'] as String,
                                    width: 110,
                                    height: 110,
                                    fit: BoxFit.contain,
                                  ),
                                if (!unlocked)
                                  const Positioned(
                                    right: -8,
                                    bottom: -5,
                                    child: Icon(
                                      Icons.lock_rounded,
                                      size: 22,
                                      color: Colors.white,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Text(
                              hidden
                                  ? '???'
                                  : badge['title'] as String,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            if (hidden) ...[
                              const SizedBox(height: 5),
                              const Text(
                                'Badge secret',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
      ],
    );
  }
}


class ProfilePage extends StatelessWidget {
  final TwiixState state;

  Future<void> _showFeaturedBadgeSelector(
    BuildContext context,
    User user,
    String? currentBadgeId,
  ) async {
    final badgesSnapshot = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('badges')
        .get();

    if (!context.mounted) return;

    final unlockedIds = badgesSnapshot.docs.map((doc) => doc.id).toSet();

    final unlockedBadges = BadgesPage.badges
        .where((badge) => unlockedIds.contains(badge['id'] as String))
        .toList();

    if (unlockedBadges.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Tu dois débloquer au moins un badge avant de pouvoir l’afficher.',
          ),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF121218),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(26),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Badge de ma Carte du QG',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Choisis parmi les badges que tu as débloqués.',
                  style: TextStyle(
                    color: Colors.white60,
                  ),
                ),
                const SizedBox(height: 18),

                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: unlockedBadges.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final badge = unlockedBadges[index];
                      final badgeId = badge['id'] as String;
                      final selected = badgeId == currentBadgeId;

                      return Material(
                        color: selected
                            ? pink.withValues(alpha: 0.12)
                            : Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () async {
                            await FirebaseFirestore.instance
                                .collection('users')
                                .doc(user.uid)
                                .set(
                              {
                                'featuredBadgeId': badgeId,
                              },
                              SetOptions(merge: true),
                            );

                            if (!sheetContext.mounted) return;
                            Navigator.pop(sheetContext);
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Container(
                                  width: 56,
                                  height: 56,
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF09090D),
                                    borderRadius:
                                        BorderRadius.circular(14),
                                  ),
                                  child: Image.asset(
                                    badge['image'] as String,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                                const SizedBox(width: 13),
                                Expanded(
                                  child: Text(
                                    badge['title'] as String,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                      color:
                                          selected ? pink : Colors.white,
                                    ),
                                  ),
                                ),
                                if (selected)
                                  const Icon(
                                    Icons.check_circle_rounded,
                                    color: pink,
                                  )
                                else
                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    color: Colors.white38,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),

                if (currentBadgeId != null &&
                    currentBadgeId.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await FirebaseFirestore.instance
                            .collection('users')
                            .doc(user.uid)
                            .set(
                          {
                            'featuredBadgeId': null,
                          },
                          SetOptions(merge: true),
                        );

                        if (!sheetContext.mounted) return;
                        Navigator.pop(sheetContext);
                      },
                      icon: const Icon(Icons.hide_source_rounded),
                      label: const Text(
                        'Ne plus afficher de badge',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
  const ProfilePage({super.key, required this.state});

  Future<void> logout() async {
    await FirebaseAuth.instance.signOut();
    await FirebaseAuth.instance.signInAnonymously();
  }


  Future<void> _deleteCollection(
    CollectionReference<Map<String, dynamic>> collection,
  ) async {
    final snapshot = await collection.get();
    for (final doc in snapshot.docs) {
      await doc.reference.delete();
    }
  }

  Future<void> deleteAccount(
    BuildContext context,
    User user,
    String password,
  ) async {
    final email = user.email;

    if (email == null || email.isEmpty) {
      throw FirebaseAuthException(
        code: 'missing-email',
        message: 'Adresse e-mail introuvable.',
      );
    }

    final credential = EmailAuthProvider.credential(
      email: email,
      password: password,
    );

    await user.reauthenticateWithCredential(credential);

    final firestore = FirebaseFirestore.instance;
    final uid = user.uid;
    final userRef = firestore.collection('users').doc(uid);

    await firestore.collection(TwiixDuelLeaderboard.collection).doc(uid).delete();
    await TwiixDuelLeaderboard.discardPending(uid);

    await _deleteCollection(userRef.collection('badges'));
    await _deleteCollection(userRef.collection('progress'));
    await _deleteCollection(userRef.collection('challengeRewards'));
    await _deleteCollection(userRef.collection('liveReminders'));

    final polls = await firestore.collection('polls').get();
    for (final poll in polls.docs) {
      final voteRef = poll.reference.collection('votes').doc(uid);
      final vote = await voteRef.get();
      if (vote.exists) {
        await voteRef.delete();
      }
    }

    await firestore.collection('mascotte_run_scores').doc(uid).delete();
    await userRef.delete();

    await user.delete();

    await FirebaseAuth.instance.signInAnonymously();

    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Ton compte Twiix et tes données ont été supprimés.',
        ),
      ),
    );
  }

  Future<void> confirmDeleteAccount(
    BuildContext context,
    User user,
  ) async {
    final passwordController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        bool deleting = false;
        String? error;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Supprimer mon compte ?'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Cette action est définitive. Ton profil, tes Twiix Points, '
                    'tes badges, tes participations et ton score Mascotte Run '
                    'seront supprimés.',
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    enabled: !deleting,
                    decoration: const InputDecoration(
                      labelText: 'Mot de passe',
                      hintText: 'Confirme ton mot de passe',
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: deleting
                      ? null
                      : () => Navigator.pop(dialogContext, false),
                  child: const Text('Annuler'),
                ),
                FilledButton(
                  onPressed: deleting
                      ? null
                      : () async {
                          final password =
                              passwordController.text.trim();

                          if (password.isEmpty) {
                            setDialogState(
                              () => error =
                                  'Entre ton mot de passe pour confirmer.',
                            );
                            return;
                          }

                          setDialogState(() {
                            deleting = true;
                            error = null;
                          });

                          try {
                            await deleteAccount(
                              context,
                              user,
                              password,
                            );

                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext, true);
                            }
                          } on FirebaseAuthException catch (e) {
                            String message =
                                'Impossible de supprimer le compte.';

                            if (e.code == 'wrong-password' ||
                                e.code == 'invalid-credential') {
                              message = 'Mot de passe incorrect.';
                            } else if (e.code == 'too-many-requests') {
                              message =
                                  'Trop de tentatives. Réessaie plus tard.';
                            } else if (e.code == 'requires-recent-login') {
                              message =
                                  'Reconnecte-toi puis réessaie.';
                            }

                            if (dialogContext.mounted) {
                              setDialogState(() {
                                deleting = false;
                                error = message;
                              });
                            }
                          } catch (_) {
                            if (dialogContext.mounted) {
                              setDialogState(() {
                                deleting = false;
                                error =
                                    'La suppression a échoué. Réessaie plus tard.';
                              });
                            }
                          }
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.red,
                  ),
                  child: deleting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Supprimer définitivement'),
                ),
              ],
            );
          },
        );
      },
    );

    passwordController.dispose();

    if (confirmed != true) return;
  }

  Future<void> openAdmin(BuildContext context) async {
    final user = FirebaseAuth.instance.currentUser;

    if (user != null && !user.isAnonymous) {
      try {
        final adminDoc = await FirebaseFirestore.instance
            .collection('admins')
            .doc(user.uid)
            .get();

        final data = adminDoc.data();
        final active = data?['active'] == true;
        final role = data?['role'];
        final allowed = active && (role == 'owner' || role == 'twiix');

        if (allowed) {
          if (!context.mounted) return;
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AdminPage(state: state),
            ),
          );
          return;
        }

        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ce compte n’a pas accès à l’espace Admin.'),
          ),
        );
        return;
      } catch (_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Impossible de vérifier les droits Admin.'),
          ),
        );
        return;
      }
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AdminLoginPage(state: state),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, authSnapshot) {
        final user = authSnapshot.data ?? FirebaseAuth.instance.currentUser;
        final isMember = user != null && !user.isAnonymous;

        if (!isMember) {
          return PageFrame(
            title: 'Mon profil',
            children: [
              Center(
                child: Column(
                  children: [
                    Container(
                      width: 108,
                      height: 108,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF0D0D12),
                      ),
                      padding: EdgeInsets.all(6),
                      child: ClipOval(
                        child: Image.asset(
                          'assets/images/twiix_profile_logo.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    SizedBox(height: 12),
                    Text(
                      'Membre Twiix',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
                    ),
                    Text(
                      'Crée ton compte pour débloquer ton profil',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white60),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const MemberSignupPage()),
                ),
                icon: const Icon(Icons.person_add),
                label: const Text('Créer mon compte Twiix'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const MemberLoginPage()),
                ),
                icon: const Icon(Icons.login),
                label: const Text('Se connecter à mon compte Twiix'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                  onPressed: () => openAdmin(context),
                icon: const Icon(Icons.admin_panel_settings),
                label: const Text('Accès Admin / Twiix'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PrivacyPolicyPage(),
                  ),
                ),
                icon: const Icon(Icons.privacy_tip_outlined),
                label: const Text('Politique de confidentialité'),
              ),
            ],
          );
        }

        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .snapshots(),
          builder: (context, profileSnapshot) {
            final data = profileSnapshot.data?.data() ?? <String, dynamic>{};
            final pseudo = (data['pseudo'] as String?)?.trim();
            final displayPseudo = pseudo != null && pseudo.isNotEmpty
                ? pseudo
                : (user.displayName ?? 'Membre Twiix');
            final points = (data['twiixPoints'] as num?)?.toInt() ?? 0;

            final featuredBadgeId =
                (data['featuredBadgeId'] as String?)?.trim();

            debugPrint(
              'QG DEBUG >>> uid=${user.uid} featuredBadgeId=$featuredBadgeId data=$data',
            );

            Map<String, Object>? featuredBadge;

            if (featuredBadgeId != null && featuredBadgeId.isNotEmpty) {
              for (final badge in BadgesPage.badges) {
                if (badge['id'] == featuredBadgeId) {
                  featuredBadge = badge;
                  break;
                }
              }
            }

            return PageFrame(
              title: 'Mon profil',
              children: [
                Center(
                  child: Column(
                    children: [
                      Container(
                        width: 116,
                        height: 116,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF0D0D12),
                        ),
                        padding: EdgeInsets.all(6),
                        child: ClipOval(
                          child: Image.asset(
                            'assets/images/twiix_profile_logo.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        displayPseudo,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        user.email ?? '',
                        style: const TextStyle(color: Colors.white60),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),

                // Carte du QG
                Builder(
                  builder: (context) {
                    String qgLevel;
                    String qgNextText;
                    double qgProgress;

                    if (points >= 5000) {
                      qgLevel = 'Maître Zin';
                      qgNextText = 'Niveau maximum atteint';
                      qgProgress = 1.0;
                    } else if (points >= 3000) {
                      qgLevel = 'Légende du QG';
                      qgNextText = '${5000 - points} TP avant Maître Zin';
                      qgProgress = (points - 3000) / 2000;
                    } else if (points >= 1500) {
                      qgLevel = 'Élite Twiix';
                      qgNextText = '${3000 - points} TP avant Légende du QG';
                      qgProgress = (points - 1500) / 1500;
                    } else if (points >= 750) {
                      qgLevel = 'Twiix Addict';
                      qgNextText = '${1500 - points} TP avant Élite Twiix';
                      qgProgress = (points - 750) / 750;
                    } else if (points >= 250) {
                      qgLevel = 'Membre du QG';
                      qgNextText = '${750 - points} TP avant Twiix Addict';
                      qgProgress = (points - 250) / 500;
                    } else {
                      qgLevel = 'Nouveau Zin';
                      qgNextText = '${250 - points} TP avant Membre du QG';
                      qgProgress = points / 250;
                    }

                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFF21111A),
                            Color(0xFF111117),
                            Color(0xFF0B0B10),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: pink.withValues(alpha: 0.45),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: pink.withValues(alpha: 0.10),
                            blurRadius: 24,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: pink.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: pink.withValues(alpha: 0.30),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.shield_rounded,
                                      color: pink,
                                      size: 16,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'CARTE DU QG',
                                      style: TextStyle(
                                        color: pink,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '$points TP',
                                style: const TextStyle(
                                  color: pink,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          Row(
                            children: [
                              Container(
                                width: 72,
                                height: 72,
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: const Color(0xFF09090D),
                                  border: Border.all(
                                    color: pink.withValues(alpha: 0.55),
                                    width: 2,
                                  ),
                                ),
                                child: ClipOval(
                                  child: Image.asset(
                                    'assets/images/twiix_profile_logo.png',
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      displayPseudo,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 23,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      qgLevel,
                                      style: const TextStyle(
                                        color: pink,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Membre du QG Les Twiix',
                                      style: TextStyle(
                                        color: Colors.white54,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),

                          if (featuredBadge != null) ...[
                            const SizedBox(height: 18),
                            InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => _showFeaturedBadgeSelector(
                                context,
                                user,
                                featuredBadgeId,
                              ),
                              child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.04),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: pink.withValues(alpha: 0.22),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 58,
                                    height: 58,
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF09090D),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Image.asset(
                                      featuredBadge['image'] as String,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                  const SizedBox(width: 13),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'BADGE FAVORI',
                                          style: TextStyle(
                                            color: Colors.white54,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 1.0,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          featuredBadge['title'] as String,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: pink,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.push_pin_rounded,
                                    color: pink,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                            ),
                          ],


                          if (featuredBadge == null) ...[
                            const SizedBox(height: 18),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () =>
                                    _showFeaturedBadgeSelector(
                                  context,
                                  user,
                                  featuredBadgeId,
                                ),
                                icon: const Icon(
                                  Icons.add_circle_outline_rounded,
                                ),
                                label: const Text(
                                  'Choisir un badge à afficher',
                                ),
                              ),
                            ),
                          ],

                          const SizedBox(height: 20),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: LinearProgressIndicator(
                              value: qgProgress.clamp(0.0, 1.0).toDouble(),
                              minHeight: 8,
                              backgroundColor:
                                  Colors.white.withValues(alpha: 0.08),
                              valueColor:
                                  const AlwaysStoppedAnimation<Color>(pink),
                            ),
                          ),
                          const SizedBox(height: 9),
                          Row(
                            children: [
                              const Icon(
                                Icons.trending_up_rounded,
                                size: 16,
                                color: Colors.white54,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  qgNextText,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),

                const SizedBox(height: 18),
                const SectionTitle('Mes badges'),
                const SizedBox(height: 10),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('users')
                        .doc(user.uid)
                        .collection('badges')
                        .snapshots(),
                    builder: (context, badgesSnapshot) {
                      final badgeDocs = badgesSnapshot.data?.docs ?? [];
                      final hasFirstVote = badgeDocs.any(
                        (doc) => doc.id == 'first_vote',
                      );

                      return Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: cardDecoration(),
                        child: hasFirstVote
                            ? Row(
                                children: [
                                  const Icon(
                                    Icons.how_to_vote_rounded,
                                    color: pink,
                                    size: 40,
                                  ),
                                  const SizedBox(width: 14),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Premier vote',
                                          style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        SizedBox(height: 4),
                                        Text(
                                          'Tu as participé à ton premier sondage Twiix.',
                                          style: TextStyle(
                                            color: Colors.white60,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : const Column(
                                children: [
                                  Icon(
                                    Icons.workspace_premium_outlined,
                                    size: 42,
                                    color: pink,
                                  ),
                                  SizedBox(height: 10),
                                  Text(
                                    'Aucun badge débloqué pour le moment',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'Participe aux sondages, défis et événements pour gagner des badges.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white60,
                                    ),
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
                const SizedBox(height: 18),
                OutlinedButton.icon(
                    onPressed: () => openAdmin(context),
                  icon: const Icon(Icons.admin_panel_settings),
                  label: const Text('Accès Admin / Twiix'),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: () async {
                    await logout();
                  },
                  icon: const Icon(Icons.logout),
                  label: const Text('Se déconnecter'),
                ),
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: () => confirmDeleteAccount(context, user),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    side: const BorderSide(color: Colors.redAccent),
                  ),
                  icon: const Icon(Icons.delete_forever_outlined),
                  label: const Text('Supprimer mon compte'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PrivacyPolicyPage(),
                    ),
                  ),
                  icon: const Icon(Icons.privacy_tip_outlined),
                  label: const Text('Politique de confidentialité'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}


class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      appBar: AppBar(
        title: const Text('Politique de confidentialité'),
        backgroundColor: Colors.black,
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: const [
          Text(
            'Politique de confidentialité',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w900,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Dernière mise à jour : septembre 2026',
            style: TextStyle(color: Colors.white60),
          ),
          SizedBox(height: 24),
          _PrivacySection(
            title: '1. Données collectées',
            text:
                'L’application Les Twiix peut enregistrer certaines données '
                'nécessaires à son fonctionnement, notamment ton adresse '
                'e-mail, ton pseudo, ton identifiant utilisateur Firebase, '
                'tes Twiix Points, tes badges, ta progression, tes votes '
                'et ton score dans Mascotte Run.',
          ),
          _PrivacySection(
            title: '2. Utilisation des données',
            text:
                'Ces données sont utilisées pour fournir les fonctionnalités '
                'de l’application : compte, profil, classements, sondages, '
                'défis, badges et progression.',
          ),
          _PrivacySection(
            title: '3. Firebase',
            text:
                'L’application utilise Firebase Authentication et Cloud '
                'Firestore pour gérer les comptes et enregistrer les données '
                'nécessaires à certaines fonctionnalités.',
          ),
          _PrivacySection(
            title: '4. Notifications',
            text:
                'L’application peut proposer des notifications locales, '
                'notamment pour rappeler un live Les Twiix. Leur autorisation '
                'peut être refusée ou désactivée dans les réglages du téléphone.',
          ),
          _PrivacySection(
            title: '5. Informations visibles',
            text:
                'Certaines informations peuvent être visibles par les autres '
                'utilisateurs lorsque la fonctionnalité le prévoit, notamment '
                'un pseudo et un score dans un classement.',
          ),
          _PrivacySection(
            title: '6. Suppression du compte',
            text:
                'Un membre peut supprimer son compte directement depuis '
                'la page Mon profil. Cette action supprime le compte Firebase '
                'et les principales données associées enregistrées par '
                'l’application.',
          ),
          _PrivacySection(
            title: '7. Conservation',
            text:
                'Les données sont conservées tant que le compte reste actif '
                'ou qu’elles sont nécessaires au fonctionnement des '
                'fonctionnalités correspondantes.',
          ),
          _PrivacySection(
            title: '8. Services externes',
            text:
                'L’application peut contenir des liens vers des services '
                'externes tels qu’Instagram et TikTok. Leurs propres politiques '
                'de confidentialité s’appliquent lorsque tu les utilises.',
          ),
          _PrivacySection(
            title: '9. Modifications',
            text:
                'Cette politique peut évoluer si les fonctionnalités de '
                'l’application ou les services utilisés sont modifiés.',
          ),
          SizedBox(height: 24),
          Text(
            'Les Twiix',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white60,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: 30),
        ],
      ),
    );
  }
}

class _PrivacySection extends StatelessWidget {
  final String title;
  final String text;

  const _PrivacySection({
    required this.title,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: pink,
            ),
          ),
          SizedBox(height: 8),
          Text(
            text,
            style: TextStyle(
              height: 1.5,
              color: Colors.white70,
            ),
          ),
        ],
      ),
    );
  }
}

class MemberLoginPage extends StatefulWidget {
  const MemberLoginPage({super.key});

  @override
  State<MemberLoginPage> createState() => _MemberLoginPageState();
}

class _MemberLoginPageState extends State<MemberLoginPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool loading = false;
  String? error;

  Future<void> login() async {
    setState(() {
      loading = true;
      error = null;
    });

    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: emailController.text.trim(),
        password: passwordController.text,
      );

      if (!mounted) return;
      Navigator.pop(context);
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => error = e.message ?? 'Connexion impossible.');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> forgotPassword() async {
    final email = emailController.text.trim();

    if (email.isEmpty) {
      setState(() => error = 'Entre ton adresse e-mail pour réinitialiser ton mot de passe.');
      return;
    }

    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('E-mail de réinitialisation envoyé.')),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.code == 'invalid-email') {
          error = 'Adresse e-mail invalide.';
        } else {
          error = e.message ?? 'Impossible d’envoyer l’e-mail de réinitialisation.';
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Connexion membre')),
    body: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Adresse e-mail'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: passwordController,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Mot de passe'),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: forgotPassword,
              child: const Text('Mot de passe oublié ?'),
            ),
          ),
          const SizedBox(height: 18),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.redAccent)),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: loading ? null : login,
            icon: const Icon(Icons.login),
            label: Text(loading ? 'Connexion...' : 'Se connecter'),
          ),
        ],
      ),
    ),
  );
}

class MemberSignupPage extends StatefulWidget {
  const MemberSignupPage({super.key});

  @override
  State<MemberSignupPage> createState() => _MemberSignupPageState();
}

class _MemberSignupPageState extends State<MemberSignupPage> {
  final pseudoController = TextEditingController();
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool loading = false;
  String? error;

  Future<void> signup() async {
    final pseudo = pseudoController.text.trim();
    final email = emailController.text.trim();
    final password = passwordController.text;

    if (pseudo.isEmpty || email.isEmpty || password.length < 6) {
      setState(() => error = 'Remplis tous les champs. Le mot de passe doit contenir au moins 6 caractères.');
      return;
    }

    setState(() {
      loading = true;
      error = null;
    });

    try {
      final auth = FirebaseAuth.instance;
      final credential = EmailAuthProvider.credential(
        email: email,
        password: password,
      );

      UserCredential result;
      final currentUser = auth.currentUser;

      if (currentUser != null && currentUser.isAnonymous) {
        result = await currentUser.linkWithCredential(credential);
      } else {
        result = await auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
      }

      final user = result.user!;
      await user.updateDisplayName(pseudo);

      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'pseudo': pseudo,
        'email': email,
        'photoUrl': '',
        'twiixPoints': 0,
        'featuredBadgeId': null,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      Navigator.pop(context);
    } on FirebaseAuthException catch (e) {
      setState(() {
        if (e.code == 'email-already-in-use') {
          error = 'Cette adresse e-mail possède déjà un compte.';
        } else if (e.code == 'weak-password') {
          error = 'Le mot de passe est trop faible.';
        } else if (e.code == 'invalid-email') {
          error = 'Adresse e-mail invalide.';
        } else {
          error = e.message ?? 'Inscription impossible.';
        }
      });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Créer mon compte')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          TextField(
            controller: pseudoController,
            decoration: const InputDecoration(labelText: 'Pseudo'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Adresse e-mail'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: passwordController,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Mot de passe'),
          ),
          const SizedBox(height: 18),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
            ),
          FilledButton.icon(
            onPressed: loading ? null : signup,
            icon: const Icon(Icons.person_add),
            label: Text(loading ? 'Création...' : 'Créer mon compte Twiix'),
          ),
        ],
      ),
    ),
  );
}


class AdminLoginPage extends StatefulWidget {
  final TwiixState state;
  const AdminLoginPage({super.key, required this.state});

  @override
  State<AdminLoginPage> createState() => _AdminLoginPageState();
}

class _AdminLoginPageState extends State<AdminLoginPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool loading = false;
  String? error;

  Future<void> login() async {
    setState(() {
      loading = true;
      error = null;
    });

    try {
      final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: emailController.text.trim(),
        password: passwordController.text,
      );

      final uid = credential.user!.uid;
      final adminDoc = await FirebaseFirestore.instance
          .collection('admins')
          .doc(uid)
          .get();

      final data = adminDoc.data();
      final active = data?['active'] == true;
      final role = data?['role'];
      final allowed = active && (role == 'owner' || role == 'twiix');

      if (!allowed) {
        await FirebaseAuth.instance.signOut();
          await FirebaseAuth.instance.signInAnonymously();
        if (!mounted) return;
        setState(() => error = 'Ce compte n’a pas accès à l’espace Admin.');
        return;
      }

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => AdminPage(state: widget.state),
        ),
      );
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => error = e.message ?? 'Connexion impossible.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Impossible de vérifier les droits Admin.');
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Connexion Admin')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Adresse e-mail',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Mot de passe',
              ),
            ),
            const SizedBox(height: 20),
            if (error != null)
              Text(error!, style: const TextStyle(color: Colors.redAccent)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: loading ? null : login,
              child: Text(loading ? 'Connexion...' : 'Se connecter'),
            ),
          ],
        ),
      ),
    );
  }
}
class AdminPage extends StatelessWidget {
  final TwiixState state;
  const AdminPage({super.key, required this.state});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Twiix Admin')),
    body: ListenableBuilder(listenable: state, builder: (context, _) => ListView(padding: const EdgeInsets.all(16), children: [
      Container(padding: const EdgeInsets.all(16), decoration: cardDecoration(), child: SwitchListTile(contentPadding: EdgeInsets.zero, value: state.isLive, onChanged: state.setLive, title: const Text('Statut LIVE', style: TextStyle(fontWeight: FontWeight.w900)), subtitle: Text(state.isLive ? 'La communauté voit “EN LIVE”.' : 'La communauté voit “HORS LIVE”.'))),
      const SizedBox(height: 12),
      if (!kIsWeb)
        AdminAction(
          icon: Icons.copy,
          title: 'Copier mon jeton FCM',
          onTap: () => _copyFcmToken(context),
        ),
      AdminAction(icon: Icons.campaign, title: 'Publier une actualité', onTap: () => _newsDialog(context, state)),
      AdminAction(icon: Icons.delete_outline, title: 'Gérer les actualités', onTap: () => _manageNewsDialog(context, state)),
      AdminAction(icon: Icons.calendar_month, title: 'Ajouter un live', onTap: () => _liveDialog(context, state)),
      AdminAction(icon: Icons.delete_outline, title: 'Gérer les lives', onTap: () => _manageLivesDialog(context, state)),
      AdminAction(icon: Icons.workspace_premium, title: 'Ajouter un donateur', onTap: () => _donorDialog(context, state)),
      AdminAction(
        icon: Icons.manage_accounts_outlined,
        title: 'Gérer les donateurs',
        onTap: () => _manageDonorsDialog(context, state),
      ),
      AdminAction(
        icon: Icons.auto_awesome_rounded,
        title: 'Attribuer Élu des Twiix',
        onTap: () => _chosenBadgeDialog(context),
      ),
      AdminAction(icon: Icons.auto_awesome, title: 'Bibliothèque de défis', onTap: () => _challengeLibraryDialog(context, state)),
      AdminAction(icon: Icons.emoji_events, title: 'Créer un défi', onTap: () => _challengeDialog(context, state)),
      AdminAction(icon: Icons.poll_outlined, title: 'Créer un sondage', onTap: () => _pollDialog(context, state)),
      const SizedBox(height: 18),
      const Text('Les contenus publiés ici sont synchronisés avec la communauté via Firebase.', style: TextStyle(color: Colors.white60)),
    ])),
  );
}



Future<void> _copyFcmToken(BuildContext context) async {
  try {
    final token = await FirebaseMessaging.instance
        .getToken()
        .timeout(const Duration(seconds: 15));

    if (!context.mounted) return;

    if (token == null || token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Jeton FCM indisponible. Réessaie.'),
        ),
      );
      return;
    }

    await Clipboard.setData(ClipboardData(text: token));

    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Jeton FCM copié !'),
      ),
    );
  } catch (_) {
    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Impossible de récupérer le jeton FCM.'),
      ),
    );
  }
}

Future<void> _chosenBadgeDialog(
  BuildContext context,
) async {
  try {
    final admin = FirebaseAuth.instance.currentUser;

    if (admin == null || admin.isAnonymous) {
      return;
    }

    final firestore = FirebaseFirestore.instance;

    final adminSnapshot =
        await firestore.collection('admins').doc(admin.uid).get();

    final adminData = adminSnapshot.data();
    final role = adminData?['role'];

    if (adminData?['active'] != true ||
        (role != 'owner' && role != 'twiix')) {
      return;
    }

    final usersSnapshot =
        await firestore.collection('users').get();

    if (!context.mounted) return;

    final members = usersSnapshot.docs.toList()
      ..sort((a, b) {
        final aPseudo =
            (a.data()['pseudo'] as String? ?? '').toLowerCase();
        final bPseudo =
            (b.data()['pseudo'] as String? ?? '').toLowerCase();

        return aPseudo.compareTo(bPseudo);
      });

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Attribuer Élu des Twiix'),
        content: SizedBox(
          width: double.maxFinite,
          child: members.isEmpty
              ? const Text('Aucun membre enregistré.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: members.length,
                  separatorBuilder: (_, __) =>
                      const Divider(),
                  itemBuilder: (context, index) {
                    final member = members[index];
                    final data = member.data();

                    final pseudo =
                        (data['pseudo'] as String?)?.trim();

                    final email =
                        (data['email'] as String?)?.trim();

                    final displayName =
                        pseudo != null && pseudo.isNotEmpty
                            ? pseudo
                            : 'Membre sans pseudo';

                    return ListTile(
                      leading: const Icon(
                        Icons.person_outline,
                      ),
                      title: Text(displayName),
                      subtitle:
                          email != null && email.isNotEmpty
                              ? Text(email)
                              : null,
                      onTap: () async {
                        final confirmed =
                            await showDialog<bool>(
                          context: dialogContext,
                          builder: (confirmContext) =>
                              AlertDialog(
                            title: const Text(
                              'Confirmer l’attribution',
                            ),
                            content: Text(
                              'Attribuer le badge '
                              '« Élu des Twiix » à '
                              '$displayName ?',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(
                                  confirmContext,
                                  false,
                                ),
                                child:
                                    const Text('ANNULER'),
                              ),
                              FilledButton(
                                onPressed: () =>
                                    Navigator.pop(
                                  confirmContext,
                                  true,
                                ),
                                child:
                                    const Text('ATTRIBUER'),
                              ),
                            ],
                          ),
                        );

                        if (confirmed != true) {
                          return;
                        }

                        final badgeRef = firestore
                            .collection('users')
                            .doc(member.id)
                            .collection('badges')
                            .doc('secret_chosen');

                        final badgeSnapshot =
                            await badgeRef.get();

                        if (badgeSnapshot.exists) {
                          if (!dialogContext.mounted) {
                            return;
                          }

                          ScaffoldMessenger.of(context)
                              .showSnackBar(
                            SnackBar(
                              content: Text(
                                '$displayName possède '
                                'déjà ce badge.',
                              ),
                            ),
                          );
                          return;
                        }

                        await badgeRef.set({
                          'badgeId': 'secret_chosen',
                          'unlockedAt':
                              FieldValue.serverTimestamp(),
                          'awardedBy': admin.uid,
                        });

                        if (!dialogContext.mounted) {
                          return;
                        }

                        Navigator.pop(dialogContext);

                        ScaffoldMessenger.of(context)
                            .showSnackBar(
                          SnackBar(
                            content: Text(
                              'Badge Élu des Twiix '
                              'attribué à $displayName ✓',
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ),
    );
  } catch (_) {
    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Impossible d’attribuer le badge.',
        ),
      ),
    );
  }
}

Future<void> _challengeLibraryDialog(
  BuildContext context,
  TwiixState state,
) async {
  final templates = <Map<String, dynamic>>[
    {
      'title': 'Le Zin du jour',
      'subtitle': 'Participe au sondage actif.',
      'points': 20,
      'type': 'poll_vote',
      'icon': Icons.poll_outlined,
    },
    {
      'title': 'Rendez-vous pris',
      'subtitle': 'Active un rappel pour un prochain live.',
      'points': 15,
      'type': 'live_reminder',
      'icon': Icons.notifications_active_outlined,
    },
    {
      'title': 'Pile à l’heure',
      'subtitle': 'Ouvre le QG pendant que Les Twiix sont en LIVE.',
      'points': 30,
      'type': 'live_presence',
      'icon': Icons.live_tv,
    },
    {
      'title': 'Fidèle au QG',
      'subtitle': 'Ouvre le QG pendant 5 jours distincts.',
      'points': 50,
      'type': 'loyal_qg_5_days',
      'icon': Icons.favorite_outline,
    },
    {
      'title': 'Marathon du vote',
      'subtitle': 'Participe à 10 sondages.',
      'points': 150,
      'type': 'polls_10',
      'icon': Icons.emoji_events_outlined,
    },
  ];

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Bibliothèque de défis'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: templates.length,
          separatorBuilder: (_, __) => const Divider(),
          itemBuilder: (context, index) {
            final template = templates[index];
            final points = template['points'] as int;

            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(template['icon'] as IconData),
              title: Text(
                template['title'] as String,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text(
                '${template['subtitle']}  •  +$points TP',
              ),
              trailing: FilledButton(
                onPressed: () async {
                  try {
                    await state.addChallenge(
                      template['title'] as String,
                      template['subtitle'] as String,
                      points,
                      type: template['type'] as String,
                    );

                    if (!dialogContext.mounted) return;

                    Navigator.pop(dialogContext);

                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '${template['title']} activé ✓',
                        ),
                      ),
                    );
                  } catch (_) {
                    if (!dialogContext.mounted) return;

                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Impossible d’activer le défi.',
                        ),
                      ),
                    );
                  }
                },
                child: const Text('ACTIVER'),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
}

Future<void> _newsDialog(BuildContext context, TwiixState state) async {
  final a = TextEditingController(), b = TextEditingController();
  await _formDialog(context, 'Nouvelle actualité', [('Titre', a), ('Message', b)], () async { if (a.text.trim().isNotEmpty && b.text.trim().isNotEmpty) await state.addNews(a.text.trim(), b.text.trim()); });
}
Future<void> _liveDialog(BuildContext context, TwiixState state) async {
  final titleController = TextEditingController();
  final date = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
  if (date == null) return;
  if (!context.mounted) return;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.now());
  if (time == null) return;
  final scheduledAt = DateTime(date.year, date.month, date.day, time.hour, time.minute);
  final day = "${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}";
  final hour = "${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}";
  await _formDialog(context, 'Ajouter un live', [('Titre', titleController)], () async {
    if (titleController.text.trim().isNotEmpty) await state.addLive(day, hour, titleController.text.trim(), scheduledAt: scheduledAt);
  });
}
Future<void> _donorDialog(BuildContext context, TwiixState state) async {
  final a = TextEditingController(), b = TextEditingController();
  await _formDialog(context, 'Ajouter un donateur', [('Pseudo', a), ('Points', b)], () async { final pts = int.tryParse(b.text.trim()) ?? 0; if (a.text.trim().isNotEmpty) await state.addDonor(a.text.trim(), pts); });
}

Future<void> _editDonorDialog(
  BuildContext context,
  TwiixState state,
  Donor donor,
) async {
  final nameController = TextEditingController(text: donor.name);
  final pointsController =
      TextEditingController(text: donor.points.toString());

  await _formDialog(
    context,
    'Modifier le donateur',
    [
      ('Pseudo', nameController),
      ('Points', pointsController),
    ],
    () async {
      final name = nameController.text.trim();
      final points = int.tryParse(pointsController.text.trim()) ?? 0;

      if (name.isEmpty) return;

      await state.updateDonor(
        donor,
        name,
        points,
      );
    },
  );
}

Future<void> _deleteDonorDialog(
  BuildContext context,
  TwiixState state,
  Donor donor,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Supprimer ce donateur ?'),
      content: Text(
        'Voulez-vous vraiment supprimer ${donor.name} du Hall of Fame ?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Annuler'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(dialogContext, true),
          icon: const Icon(Icons.delete_outline),
          label: const Text('Supprimer'),
        ),
      ],
    ),
  );

  if (confirmed != true) return;

  await state.deleteDonor(donor);

  if (!context.mounted) return;

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text('${donor.name} a été supprimé.'),
    ),
  );
}

Future<void> _manageDonorsDialog(
  BuildContext context,
  TwiixState state,
) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Gérer les donateurs'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            final sorted = [...state.donors]
              ..sort((a, b) => b.points.compareTo(a.points));

            if (sorted.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Aucun donateur pour le moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white60),
                ),
              );
            }

            return ListView.separated(
              shrinkWrap: true,
              itemCount: sorted.length,
              separatorBuilder: (_, __) =>
                  const Divider(color: Color(0x22FFFFFF)),
              itemBuilder: (context, i) {
                final donor = sorted[i];

                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFF181820),
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  title: Text(
                    donor.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  subtitle: Text(
                    '${donor.points} pts',
                    style: const TextStyle(
                      color: Colors.white60,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Modifier',
                        onPressed: () => _editDonorDialog(
                          dialogContext,
                          state,
                          donor,
                        ),
                        icon: const Icon(
                          Icons.edit_outlined,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Supprimer',
                        onPressed: () => _deleteDonorDialog(
                          dialogContext,
                          state,
                          donor,
                        ),
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.redAccent,
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
}

Future<void> _challengeDialog(BuildContext context, TwiixState state) async {
  final a = TextEditingController(), b = TextEditingController(), c = TextEditingController();
  await _formDialog(context, 'Créer un défi', [('Nom', a), ('Description', b), ('Points', c)], () async { final pts = int.tryParse(c.text.trim()) ?? 0; if (a.text.trim().isNotEmpty) await state.addChallenge(a.text.trim(), b.text.trim(), pts); });
}

Future<void> _pollDialog(BuildContext context, TwiixState state) async {
  final question = TextEditingController();
  final option1 = TextEditingController();
  final option2 = TextEditingController();
  final option3 = TextEditingController();
  final option4 = TextEditingController();

  final date = await showDatePicker(
    context: context,
    initialDate: DateTime.now(),
    firstDate: DateTime.now(),
    lastDate: DateTime.now().add(const Duration(days: 365)),
  );
  if (date == null) return;

  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.now(),
  );
  if (time == null) return;

  final endAt = DateTime(
    date.year,
    date.month,
    date.day,
    time.hour,
    time.minute,
  );

  await _formDialog(
    context,
    'Créer un sondage',
    [
      ('Question', question),
      ('Réponse 1', option1),
      ('Réponse 2', option2),
      ('Réponse 3 (optionnelle)', option3),
      ('Réponse 4 (optionnelle)', option4),
    ],
    () async {
      await state.addPoll(
        question.text.trim(),
        [
          option1.text.trim(),
          option2.text.trim(),
          option3.text.trim(),
          option4.text.trim(),
        ],
        endAt,
      );
    },
  );
}


Future<void> _formDialog(BuildContext context, String title, List<(String, TextEditingController)> fields, Future<void> Function() save) async {
  await showDialog(context: context, builder: (dialogContext) => AlertDialog(
    title: Text(title),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: fields.map((f) => Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(controller: f.$2, decoration: InputDecoration(labelText: f.$1)))).toList())),
    actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Annuler')), FilledButton(onPressed: () async { await save(); if (dialogContext.mounted) Navigator.pop(dialogContext); }, child: const Text('Publier'))],
  ));
}

class AdminAction extends StatelessWidget {
  final IconData icon; final String title; final VoidCallback onTap;
  const AdminAction({super.key, required this.icon, required this.title, required this.onTap});
  @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 10), child: ListTile(onTap: onTap, tileColor: const Color(0xFF111117), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)), leading: CircleAvatar(backgroundColor: const Color(0x22FF2C7D), child: Icon(icon, color: pink)), title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)), trailing: const Icon(Icons.chevron_right)));
}

class SectionTitle extends StatelessWidget {
  final String text; const SectionTitle(this.text, {super.key});
  @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 9), child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)));
}
class InfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? trailing;
  final VoidCallback? onTrailingTap;

  const InfoCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTrailingTap,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(15),
        decoration: cardDecoration(),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: const Color(0x22FF2C7D),
              child: Icon(icon, color: pink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Colors.white60),
                  ),
                ],
              ),
            ),
            if (trailing != null)
              InkWell(
                onTap: onTrailingTap,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    trailing!,
                    style: const TextStyle(
                      color: pink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}
class MiniAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  const MiniAction({super.key, required this.icon, required this.title, required this.subtitle, this.onTap});
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(18),
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: pink),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ],
      ),
    ),
  );
}
class FeedCard extends StatelessWidget {
  final String title;
  final String body;

  const FeedCard({
    super.key,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFF121218),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 18,
                backgroundImage:
                    AssetImage('assets/images/twiix_profile_logo.png'),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Twiix Officiel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    SizedBox(width: 5),
                    Icon(
                      Icons.verified,
                      color: pink,
                      size: 16,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x22FF2C7D),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'OFFICIEL',
                  style: TextStyle(
                    color: pink,
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              height: 1.25,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            body,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 14,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
class ChallengeCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final int points;
  final bool completed;
  final int? progress;
  final int? target;
  final String? progressLabel;

  const ChallengeCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.points,
    this.completed = false,
    this.progress,
    this.target,
    this.progressLabel,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: cardDecoration(),
        child: Row(
          children: [
            if (completed) ...[
              const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFFFFD34E),
                size: 28,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    completed ? 'Défi accompli' : subtitle,
                    style: TextStyle(
                      color: completed
                          ? const Color(0xFFFFD34E)
                          : Colors.white60,
                      fontWeight:
                          completed ? FontWeight.w800 : FontWeight.normal,
                    ),
                  ),
                  if (!completed &&
                      progress != null &&
                      target != null &&
                      target! > 0) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: (progress! / target!).clamp(0.0, 1.0),
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(10),
                      backgroundColor: Colors.white12,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFFFFD34E),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      progressLabel ?? '$progress / $target',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              completed ? '✓ +$points pts' : '+$points pts',
              style: const TextStyle(
                color: Color(0xFFFFD34E),
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      );
}

class DonorTile extends StatelessWidget {
  final int rank;
  final Donor donor;

  const DonorTile({
    super.key,
    required this.rank,
    required this.donor,
  });

  @override
  Widget build(BuildContext context) {
    final isTopThree = rank <= 3;

    final Color accent;
    final Color accentSoft;
    final IconData rankIcon;
    final String subtitle;

    switch (rank) {
      case 1:
        accent = const Color(0xFFFFD700);
        accentSoft = const Color(0xFF8F7400);
        rankIcon = Icons.workspace_premium;
        subtitle = 'Champion du Hall of Fame';
        break;
      case 2:
        accent = const Color(0xFFD7D7DF);
        accentSoft = const Color(0xFF777783);
        rankIcon = Icons.military_tech;
        subtitle = 'Top supporter';
        break;
      case 3:
        accent = const Color(0xFFE28A42);
        accentSoft = const Color(0xFF7B4721);
        rankIcon = Icons.military_tech;
        subtitle = 'Podium Les Twiix';
        break;
      default:
        accent = Colors.white54;
        accentSoft = Colors.white24;
        rankIcon = Icons.star_outline;
        subtitle = '';
    }

    if (!isTopThree) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: cardDecoration(),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              child: Text(
                '$rank',
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                  color: Colors.white60,
                ),
              ),
            ),
            const CircleAvatar(
              radius: 20,
              backgroundImage: AssetImage(
                'assets/images/twiix_profile_logo.png',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                donor.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Text(
              '${donor.points} pts',
              style: const TextStyle(
                color: pink,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: rank == 1 ? 0.24 : 0.14),
            blurRadius: rank == 1 ? 30 : 22,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Container(
        padding: const EdgeInsets.all(1.7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              accent.withValues(alpha: 0.95),
              accentSoft.withValues(alpha: 0.45),
              accent.withValues(alpha: 0.15),
              accent.withValues(alpha: 0.75),
            ],
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF18181F),
                const Color(0xFF101015),
                accent.withValues(alpha: 0.045),
              ],
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                top: -24,
                right: -18,
                child: Icon(
                  rankIcon,
                  size: 92,
                  color: accent.withValues(alpha: 0.045),
                ),
              ),
              Positioned(
                left: 0,
                top: 22,
                bottom: 22,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: accent,
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.7),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 17,
                ),
                child: Row(
                  children: [
                    _DonorRankNumber(
                      rank: rank,
                      accent: accent,
                    ),
                    const SizedBox(width: 12),
                    _DonorProfileAvatar(
                      rank: rank,
                    ),
                    const SizedBox(width: 15),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            donor.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 18,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Icon(
                                rankIcon,
                                size: 14,
                                color: accent,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: accent.withValues(alpha: 0.88),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${donor.points}',
                          style: TextStyle(
                            color: accent,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          'PTS',
                          style: TextStyle(
                            color: accent.withValues(alpha: 0.7),
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ],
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

class _DonorRankNumber extends StatelessWidget {
  final int rank;
  final Color accent;

  const _DonorRankNumber({
    required this.rank,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 54,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: accent.withValues(alpha: 0.08),
        border: Border.all(
          color: accent.withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        '$rank',
        style: TextStyle(
          color: accent,
          fontSize: 27,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _DonorProfileAvatar extends StatelessWidget {
  final int rank;

  const _DonorProfileAvatar({
    required this.rank,
  });

  @override
  Widget build(BuildContext context) {
    final Color accent;
    final Color accent2;
    final IconData icon;

    switch (rank) {
      case 1:
        accent = const Color(0xFFFFD700);
        accent2 = const Color(0xFFFFF1A0);
        icon = Icons.workspace_premium;
        break;
      case 2:
        accent = const Color(0xFFD7D7DF);
        accent2 = const Color(0xFFFFFFFF);
        icon = Icons.military_tech;
        break;
      default:
        accent = const Color(0xFFE28A42);
        accent2 = const Color(0xFFFFC27C);
        icon = Icons.military_tech;
    }

    return SizedBox(
      width: 66,
      height: 66,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(
                colors: [
                  accent,
                  accent2,
                  accent,
                  accent.withValues(alpha: 0.35),
                  accent,
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: rank == 1 ? 0.42 : 0.28),
                  blurRadius: rank == 1 ? 20 : 14,
                  spreadRadius: 1,
                ),
              ],
            ),
            padding: const EdgeInsets.all(4),
            child: Container(
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF09090D),
              ),
              padding: const EdgeInsets.all(3),
              child: const CircleAvatar(
                backgroundColor: Color(0xFF111117),
                backgroundImage: AssetImage(
                  'assets/images/twiix_profile_logo.png',
                ),
              ),
            ),
          ),
          Positioned(
            top: -5,
            right: -4,
            child: Container(
              width: 29,
              height: 29,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF101015),
                border: Border.all(
                  color: accent,
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.4),
                    blurRadius: 8,
                  ),
                ],
              ),
              child: Icon(
                icon,
                size: 17,
                color: accent,
              ),
            ),
          ),
          Positioned(
            bottom: -4,
            left: -3,
            child: Container(
              width: 27,
              height: 27,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accent2,
                    accent,
                  ],
                ),
                border: Border.all(
                  color: const Color(0xFF101015),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.35),
                    blurRadius: 7,
                  ),
                ],
              ),
              child: Text(
                '$rank',
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

BoxDecoration cardDecoration() => BoxDecoration(color: const Color(0xFF111117), borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0x22FFFFFF)));

Future<void> _manageNewsDialog(BuildContext context, TwiixState state) async {
  await showDialog(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Gérer les actualités'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) => ListView.builder(
            shrinkWrap: true,
            itemCount: state.news.length,
            itemBuilder: (context, i) {
              final item = state.news[i];
              return ListTile(
                title: Text(item.title),
                subtitle: Text(item.body),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (confirmContext) => AlertDialog(
                        title: const Text('Supprimer cette actualité ?'),
                        content: Text(item.title),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(confirmContext, false),
                            child: const Text('Annuler'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(confirmContext, true),
                            child: const Text('Supprimer'),
                          ),
                        ],
                      ),
                    );

                    if (ok == true) {
                      await state.deleteNewsByTitle(item.title);
                    }
                  },
                ),
              );
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
}

Future<void> _manageLivesDialog(BuildContext context, TwiixState state) async {
  await showDialog(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Gérer les lives'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) => ListView.builder(
            shrinkWrap: true,
            itemCount: state.lives.length,
            itemBuilder: (context, i) {
              final live = state.lives[i];
              return ListTile(
                title: Text(live.title),
                subtitle: Text('${live.day} • ${live.time}'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (confirmContext) => AlertDialog(
                        title: const Text('Supprimer ce live ?'),
                        content: Text('${live.title}\n${live.day} • ${live.time}'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(confirmContext, false),
                            child: const Text('Annuler'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(confirmContext, true),
                            child: const Text('Supprimer'),
                          ),
                        ],
                      ),
                    );

                    if (ok == true) {
                      await state.deleteLive(live.title, live.scheduledAt);
                    }
                  },
                ),
              );
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
}

class TwiixArcadePage extends StatelessWidget {
  const TwiixArcadePage({super.key});

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Arcade Les Twiix',
    children: [
      const Text(
        'Fais défiler pour choisir ton jeu.',
        style: TextStyle(color: Colors.white70),
      ),
      const SizedBox(height: 18),
      TwiixPosterCarousel(
        height: (MediaQuery.sizeOf(context).height * 0.54)
            .clamp(300.0, 480.0).toDouble(),
        children: [
          _cover(
            context,
            title: 'La Mascotte Run',
            eyebrow: 'COURSE • RECORDS',
            subtitle: 'Sauts, ballons et road trip',
            asset: 'mascotte_run_cover.webp',
            color: pink,
            page: const MascotteRunPage(),
          ),
          _cover(
            context,
            title: 'Le Duel des Twiix',
            eyebrow: 'FOOT • RIVALITÉ',
            subtitle: 'Marseille × Paris · Mort subite',
            asset: 'duel_cover.webp',
            color: const Color(0xFF49CFFF),
            page: const TwiixDuelPage(),
          ),
        ],
      ),
    ],
  );

  Widget _cover(
    BuildContext context, {
    required String title,
    required String eyebrow,
    required String subtitle,
    required String asset,
    required Color color,
    required Widget page,
  }) => TwiixPosterCard(
    title: title,
    eyebrow: eyebrow,
    subtitle: subtitle,
    accent: color,
    visual: Image.asset('assets/images/$asset', fit: BoxFit.cover,
        alignment: Alignment.topCenter, excludeFromSemantics: true),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => page),
    ),
  );
}

class MascotteRunPage extends StatefulWidget {
  const MascotteRunPage({super.key});

  @override
  State<MascotteRunPage> createState() => _MascotteRunPageState();
}

class _MascotteRunPageState extends State<MascotteRunPage> {
  int _bestDistance = 0;

  @override
  void initState() {
    super.initState();
    _loadBestDistance();
  }

  Future<void> _loadBestDistance() async {
    final prefs = await SharedPreferences.getInstance();
    final best = prefs.getInt('mascotte_run_best_distance') ?? 0;

    if (!mounted) return;

    setState(() {
      _bestDistance = best;
    });
  }

  Future<void> _openGame(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MascotteRunPlayPage(),
      ),
    );

    await _loadBestDistance();
  }

  void _openBadges(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MascotteRunBadgesPage(),
      ),
    );
  }

  void _openLeaderboard(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MascotteRunLeaderboardPage(),
      ),
    );
  }

  void _openWardrobe(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MascotteRunWardrobePage(),
      ),
    );
  }


  void _openTutorial(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MascotteRunTutorialPage(),
      ),
    );
  }



  void _openStats(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MascotteRunStatsPage(),
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      appBar: AppBar(
        title: const Text('La Mascotte Run'),
        backgroundColor: Colors.black,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              flex: 13,
              child: Container(
                width: double.infinity,
                color: Colors.black,
                child: Image.asset(
                  'assets/images/mascotte_run_cover.webp',
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Expanded(
              flex: 7,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                color: const Color(0xFF09090D),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 54,
                            decoration: cardDecoration(),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.emoji_events_rounded,
                                  color: pink,
                                ),
                                SizedBox(width: 8),
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'RECORD',
                                      style: TextStyle(
                                        color: Colors.white60,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      '$_bestDistance m',
                                      style: const TextStyle(
                                        color: pink,
                                        fontSize: 20,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 54,
                            child: FilledButton.icon(
                              onPressed: () => _openGame(context),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 28,
                              ),
                              label: const Text(
                                'JOUER',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: _MascotteMenuButton(
                              icon: Icons.leaderboard_rounded,
                              label: 'CLASSEMENT',
                                onPressed: () => _openLeaderboard(context),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _MascotteMenuButton(
                              icon: Icons.workspace_premium_rounded,
                              label: 'BADGES',
                                onPressed: () => _openBadges(context),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _MascotteMenuButton(
                                icon: Icons.checkroom_rounded,
                                label: 'VESTIAIRE',
                                onPressed: () => _openWardrobe(context),
                              )
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 36,
                            child: OutlinedButton.icon(
                              onPressed: () => _openTutorial(context),
                              icon: const Icon(
                                Icons.sports_esports_rounded,
                                size: 17,
                              ),
                              label: const Text(
                                'TUTO',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: 36,
                            child: OutlinedButton.icon(
                              onPressed: () => _openStats(context),
                              icon: const Icon(
                                Icons.query_stats_rounded,
                                size: 17,
                              ),
                              label: const Text(
                                'STATS',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Trois, deux, Zin !',
                      style: TextStyle(
                        color: Colors.white60,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}



class MascotteRunStatsPage extends StatefulWidget {
  const MascotteRunStatsPage({super.key});

  @override
  State<MascotteRunStatsPage> createState() =>
      _MascotteRunStatsPageState();
}

class _MascotteRunStatsPageState
    extends State<MascotteRunStatsPage> {
  int games = 0;
  int totalDistance = 0;
  int bestDistance = 0;
  int bestScore = 0;
  int balls = 0;
  int twiixModes = 0;

  String favoriteSkin = 'Gnomi';
  int favoriteSkinGames = 0;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    final prefs = await SharedPreferences.getInstance();

    final skinStats = <String, int>{
      'Gnomi':
          prefs.getInt('mascotte_run_stats_skin_gnomi') ?? 0,
      'Wendy':
          prefs.getInt('mascotte_run_stats_skin_wendy') ?? 0,
      'Swan':
          prefs.getInt('mascotte_run_stats_skin_swan') ?? 0,
      'Dean':
          prefs.getInt('mascotte_run_stats_skin_dean') ?? 0,
    };

    var favorite = 'Gnomi';
    var favoriteGames = skinStats['Gnomi'] ?? 0;

    for (final entry in skinStats.entries) {
      if (entry.value > favoriteGames) {
        favorite = entry.key;
        favoriteGames = entry.value;
      }
    }

    if (!mounted) return;

    setState(() {
      games = prefs.getInt('mascotte_run_stats_games') ?? 0;
      totalDistance =
          prefs.getInt('mascotte_run_stats_distance') ?? 0;
      bestDistance =
          prefs.getInt('mascotte_run_best_distance') ?? 0;
      bestScore =
          prefs.getInt('mascotte_run_stats_best_score') ?? 0;
      balls =
          prefs.getInt('mascotte_run_stats_balls') ?? 0;
      twiixModes =
          prefs.getInt('mascotte_run_stats_twiix_modes') ?? 0;

      favoriteSkin = favorite;
      favoriteSkinGames = favoriteGames;
    });
  }

  Widget _statCard({
    required IconData icon,
    required String value,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            color: pink,
            size: 27,
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 21,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final averageDistance =
        games == 0 ? 0 : (totalDistance / games).round();

    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      appBar: AppBar(
        title: const Text('Stats Mascotte Run'),
        backgroundColor: Colors.black,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Icon(
              Icons.query_stats_rounded,
              color: pink,
              size: 48,
            ),
            const SizedBox(height: 8),
            const Text(
              'TA CARRIÈRE',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Toutes tes aventures dans La Mascotte Run',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white60,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 20),

            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.35,
              children: [
                _statCard(
                  icon: Icons.sports_esports_rounded,
                  value: '$games',
                  label: 'PARTIES JOUÉES',
                ),
                _statCard(
                  icon: Icons.emoji_events_rounded,
                  value: '$bestDistance m',
                  label: 'RECORD',
                ),
                _statCard(
                  icon: Icons.route_rounded,
                  value: '$totalDistance m',
                  label: 'DISTANCE TOTALE',
                ),
                _statCard(
                  icon: Icons.speed_rounded,
                  value: '$averageDistance m',
                  label: 'MOYENNE / PARTIE',
                ),
                _statCard(
                  icon: Icons.stars_rounded,
                  value: '$bestScore',
                  label: 'MEILLEUR SCORE',
                ),
                _statCard(
                  icon: Icons.sports_soccer_rounded,
                  value: '$balls',
                  label: 'BALLONS RAMASSÉS',
                ),
                _statCard(
                  icon: Icons.auto_awesome_rounded,
                  value: '$twiixModes',
                  label: 'MODES TWIIX',
                ),
                _statCard(
                  icon: Icons.pets_rounded,
                  value: favoriteSkinGames == 0
                      ? '—'
                      : favoriteSkin,
                  label: 'MASCOTTE FAVORITE',
                ),
              ],
            ),

            const SizedBox(height: 18),

            Container(
              padding: const EdgeInsets.all(16),
              decoration: cardDecoration(),
              child: const Column(
                children: [
                  Icon(
                    Icons.workspace_premium_rounded,
                    color: pink,
                    size: 30,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Continue de courir !',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Chaque partie fait progresser tes statistiques.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white60,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            const Text(
              'Trois, deux, Zin !',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white60,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MascotteRunTutorialPage extends StatelessWidget {
  const MascotteRunTutorialPage({super.key});

  Widget _card({
    required IconData icon,
    required String title,
    required String text,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: pink.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: pink, size: 25),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  text,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 14,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      appBar: AppBar(
        title: const Text('Comment jouer ?'),
        backgroundColor: Colors.black,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
          children: [
            const Icon(
              Icons.sports_esports_rounded,
              color: pink,
              size: 48,
            ),
            const SizedBox(height: 10),
            const Text(
              'LA MASCOTTE RUN',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 25,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Cours. Esquive. Collectionne. Bats ton record.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white60,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 22),

            _card(
              icon: Icons.flag_rounded,
              title: 'BUT DU JEU',
              text:
                  'Cours le plus loin possible, évite les obstacles '
                  'et essaie de battre ton record.',
            ),
            _card(
              icon: Icons.touch_app_rounded,
              title: 'COMMENT JOUER',
              text:
                  'Tape sur l’écran pour sauter. '
                  'Le jeu accélère progressivement.',
            ),
            _card(
              icon: Icons.sports_soccer_rounded,
              title: 'BALLONS',
              text:
                  'Récupère les ballons pour augmenter ton score.',
            ),
            _card(
              icon: Icons.flash_on_rounded,
              title: 'TWIIX GAUCHE — BOOST ZIN',
              text:
                  'Tu accélères et deviens temporairement invincible.',
            ),
            _card(
              icon: Icons.sports_soccer_rounded,
              title: 'TWIIX DROIT — PLUIE DE BALLONS',
              text:
                  'Les ballons deviennent beaucoup plus nombreux.',
            ),
            _card(
              icon: Icons.auto_awesome_rounded,
              title: 'MODE TWIIX ×2',
              text:
                  'Quand les deux Twiix apparaissent ensemble : '
                  '3, 2, ZIN ! Boost, invincibilité, pluie de ballons '
                  'et score ×2.',
            ),
            _card(
              icon: Icons.emoji_events_rounded,
              title: 'RECORDS & BADGES',
              text:
                  'Plus tu vas loin, plus tu débloques de badges '
                  'et améliores ton record.',
            ),
            _card(
              icon: Icons.checkroom_rounded,
              title: 'VESTIAIRE',
              text:
                  'Débloque Wendy, Swan et Dean et découvre '
                  'leurs badges légendaires.',
            ),
            _card(
              icon: Icons.stars_rounded,
              title: 'TWIIX POINTS & DÉFIS',
              text:
                  'Tes performances peuvent compléter des défis '
                  'et rapporter des Twiix Points.',
            ),

            const SizedBox(height: 8),

            SizedBox(
              height: 54,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.check_circle_rounded),
                label: const Text(
                  'J’AI COMPRIS — GO !',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 16),

            const Text(
              'Trois, deux, Zin !',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white60,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MascotteMenuButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _MascotteMenuButton({
    required this.icon,
    required this.label,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(
          horizontal: 4,
          vertical: 6,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 23),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MascotteRunWardrobePage extends StatefulWidget {
  const MascotteRunWardrobePage({super.key});

  @override
  State<MascotteRunWardrobePage> createState() =>
      _MascotteRunWardrobePageState();
}

class _MascotteRunWardrobePageState
    extends State<MascotteRunWardrobePage> {
  static const String _equippedSkinKey =
      'mascotte_run_equipped_skin';

  static const String _equippedSkinUpdatedAtKey =
      'mascotte_run_equipped_skin_updated_at';

  int _bestDistance = 0;
  String _equippedSkin = 'gnomi';

  static const List<Map<String, dynamic>> _skins = [
    {
      'id': 'gnomi',
      'name': 'Gnomi',
      'asset': 'assets/images/mascotte_run_frame.webp',
      'distance': 0,
      'description': 'Le héros de toujours.',
      'color': Color(0xFFFF2E93),
    },
    {
      'id': 'wendy',
      'name': 'Wendy',
      'asset': 'assets/images/mascotte_run_wendy.webp',
      'distance': 500,
      'description': 'Toujours pleine d’énergie.',
      'color': Color(0xFFFF4DA6),
    },
    {
      'id': 'swan',
      'name': 'Swan',
      'asset': 'assets/images/mascotte_run_swan.webp',
      'distance': 2000,
      'description': 'Fidèle et courageux.',
      'color': Color(0xFF2196F3),
    },
    {
      'id': 'dean',
      'name': 'Dean',
      'asset': 'assets/images/mascotte_run_dean.webp',
      'distance': 3500,
      'description': 'Une vraie boule d’énergie.',
      'color': Color(0xFFFF4B3E),
    },
  ];

  @override
  void initState() {
    super.initState();
    _loadWardrobe();
  }

  Future<void> _loadWardrobe() async {
    final prefs = await SharedPreferences.getInstance();

    final best =
        prefs.getInt('mascotte_run_best_distance') ?? 0;

    var equipped =
        prefs.getString(_equippedSkinKey) ?? 'gnomi';

    var localUpdatedAt =
        prefs.getInt(_equippedSkinUpdatedAtKey) ?? 0;

    const validSkins = {'gnomi', 'wendy', 'swan', 'dean'};

    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user != null && !user.isAnonymous) {
        final snapshot = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();

        final data = snapshot.data();
        final cloudSelection = data?['mascotteRunEquippedSkin'];

        if (cloudSelection is Map) {
          final cloudSkin = cloudSelection['skinId'];
          final cloudUpdatedAt = cloudSelection['updatedAt'];

          final cloudMillis = cloudUpdatedAt is Timestamp
              ? cloudUpdatedAt.millisecondsSinceEpoch
              : 0;

          if (cloudSkin is String &&
              validSkins.contains(cloudSkin) &&
              cloudMillis > localUpdatedAt) {
            equipped = cloudSkin;
            localUpdatedAt = cloudMillis;

            await prefs.setString(
              _equippedSkinKey,
              cloudSkin,
            );

            await prefs.setInt(
              _equippedSkinUpdatedAtKey,
              cloudMillis,
            );
          }
        }
      }
    } catch (e) {
      debugPrint(
        'Mascotte Run: restauration skin équipé impossible: $e',
      );
    }

    if (!validSkins.contains(equipped)) {
      equipped = 'gnomi';
      await prefs.setString(_equippedSkinKey, equipped);
    }

    if (!mounted) return;

    setState(() {
      _bestDistance = best;
      _equippedSkin = equipped;
    });
  }

  Future<void> _equipSkin(
    String skinId,
    int requiredDistance,
  ) async {
    if (_bestDistance < requiredDistance) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      _equippedSkinKey,
      skinId,
    );

    final equippedAt = DateTime.now().millisecondsSinceEpoch;

    await prefs.setInt(
      _equippedSkinUpdatedAtKey,
      equippedAt,
    );

    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user != null && !user.isAnonymous) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .set(
          {
            'mascotteRunEquippedSkin': {
              'skinId': skinId,
              'updatedAt': FieldValue.serverTimestamp(),
            },
          },
          SetOptions(merge: true),
        );
      }
    } catch (e) {
      debugPrint(
        'Mascotte Run: sauvegarde skin équipé impossible: $e',
      );
    }

    if (!mounted) return;

    setState(() {
      _equippedSkin = skinId;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      appBar: AppBar(
        title: const Text('Vestiaire'),
        backgroundColor: Colors.black,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                16,
                16,
                16,
                8,
              ),
              child: Column(
                children: [
                  const Text(
                    'VESTIAIRE',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Choisis ton compagnon pour le run',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF15151B),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white12,
                      ),
                    ),
                    child: Text(
                      'RECORD  $_bestDistance m',
                      style: const TextStyle(
                        color: pink,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(
                  12,
                  8,
                  12,
                  20,
                ),
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 0.72,
                ),
                itemCount: _skins.length,
                itemBuilder: (context, index) {
                  final skin = _skins[index];

                  final id = skin['id'] as String;
                  final name = skin['name'] as String;
                  final asset = skin['asset'] as String;
                  final requiredDistance =
                      skin['distance'] as int;
                  final description =
                      skin['description'] as String;
                  final accent =
                      skin['color'] as Color;

                  final unlocked =
                      _bestDistance >= requiredDistance;

                  final equipped =
                      _equippedSkin == id;

                  return Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF121217),
                      borderRadius:
                          BorderRadius.circular(18),
                      border: Border.all(
                        color: equipped
                            ? accent
                            : Colors.white12,
                        width: equipped ? 2.5 : 1,
                      ),
                      boxShadow: equipped
                          ? [
                              BoxShadow(
                                color: accent.withValues(
                                  alpha: 0.22,
                                ),
                                blurRadius: 14,
                              ),
                            ]
                          : null,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        children: [
                          Expanded(
                            child: Image.asset(
                              asset,
                              fit: BoxFit.contain,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            name.toUpperCase(),
                            style: TextStyle(
                              color: accent,
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            description,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (!unlocked)
                            Row(
                              mainAxisAlignment:
                                  MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.lock_rounded,
                                  color: accent,
                                  size: 15,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    '$requiredDistance m',
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 12,
                                      fontWeight:
                                          FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          else
                            const SizedBox(height: 15),
                          const SizedBox(height: 7),
                          SizedBox(
                            width: double.infinity,
                            height: 38,
                            child: FilledButton(
                              onPressed: unlocked
                                  ? () => _equipSkin(
                                        id,
                                        requiredDistance,
                                      )
                                  : null,
                              style: FilledButton.styleFrom(
                                backgroundColor: equipped
                                    ? accent
                                    : const Color(0xFF24242C),
                                disabledBackgroundColor:
                                    const Color(0xFF1A1A20),
                              ),
                              child: Text(
                                equipped
                                    ? 'ÉQUIPÉ'
                                    : unlocked
                                        ? 'ÉQUIPER'
                                        : 'VERROUILLÉ',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight:
                                      FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(
                bottom: 12,
              ),
              child: Text(
                'Plus qu’un jeu, une famille ♥',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MascotteRunLeaderboardPage extends StatelessWidget {
  const MascotteRunLeaderboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;

    final scores = FirebaseFirestore.instance
        .collection('mascotte_run_scores')
        .orderBy('bestDistance', descending: true)
        .limit(50);

    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      appBar: AppBar(
        title: const Text('Classement Mascotte Run'),
        backgroundColor: Colors.black,
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: scores.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Impossible de charger le classement pour le moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            );
          }

          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(
                color: pink,
              ),
            );
          }

          final docs = snapshot.data!.docs;

          if (docs.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.emoji_events_rounded,
                      color: pink,
                      size: 58,
                    ),
                    SizedBox(height: 16),
                    Text(
                      'Le classement attend son premier Zin !',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Joue à La Mascotte Run pour inscrire ton record.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white60,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 16, 14, 28),
            itemCount: docs.length,
            itemBuilder: (context, index) {
              final doc = docs[index];
              final data = doc.data();

              final rank = index + 1;

              final pseudo =
                  (data['pseudo'] as String?)?.trim();

              final displayPseudo =
                  pseudo != null && pseudo.isNotEmpty
                      ? pseudo
                      : 'Membre Twiix';

              final distance =
                  (data['bestDistance'] as num?)?.toInt() ?? 0;

              final bestScore =
                  (data['bestScore'] as num?)?.toInt() ?? distance;

              final isMe =
                  currentUid != null && doc.id == currentUid;

              IconData rankIcon;
              Color rankColor;

              switch (rank) {
                case 1:
                  rankIcon = Icons.emoji_events_rounded;
                  rankColor = const Color(0xFFFFD54F);
                  break;
                case 2:
                  rankIcon = Icons.workspace_premium_rounded;
                  rankColor = const Color(0xFFBFC5CC);
                  break;
                case 3:
                  rankIcon = Icons.workspace_premium_rounded;
                  rankColor = const Color(0xFFCD7F32);
                  break;
                default:
                  rankIcon = Icons.pets_rounded;
                  rankColor = Colors.white38;
              }

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: isMe
                      ? const Color(0xFF1B1319)
                      : const Color(0xFF121217),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isMe ? pink : Colors.white12,
                    width: isMe ? 2 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Column(
                        children: [
                          Icon(
                            rankIcon,
                            color: rankColor,
                            size: rank <= 3 ? 27 : 21,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '#$rank',
                            style: TextStyle(
                              color: rank <= 3
                                  ? rankColor
                                  : Colors.white54,
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  displayPseudo,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              if (isMe) ...[
                                const SizedBox(width: 7),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: pink,
                                    borderRadius:
                                        BorderRadius.circular(20),
                                  ),
                                  child: const Text(
                                    'TOI',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Score $bestScore',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '$distance m',
                      style: TextStyle(
                        color: isMe ? pink : Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class MascotteRunBadgesPage extends StatefulWidget {
  const MascotteRunBadgesPage({super.key});

  @override
  State<MascotteRunBadgesPage> createState() =>
      _MascotteRunBadgesPageState();
}

class _MascotteRunBadgesPageState
    extends State<MascotteRunBadgesPage> {
  int _bestDistance = 0;
  Set<String> _unlockedLegendary = <String>{};
  Set<String> _unlockedTwiix = <String>{};

  static const List<Map<String, dynamic>> _distanceBadges = [
    {
      'target': 500,
      'title': 'Premiers Pas',
      'asset':
          'assets/images/badges/mascotte_run/premiers_pas_500.png',
    },
    {
      'target': 1000,
      'title': 'Zin Runner',
      'asset':
          'assets/images/badges/mascotte_run/zin_runner_1000.png',
    },
    {
      'target': 2000,
      'title': 'Chihuahua',
      'asset':
          'assets/images/badges/mascotte_run/chihuahua_2000.png',
    },
    {
      'target': 3500,
      'title': 'Maître Chien',
      'asset':
          'assets/images/badges/mascotte_run/maitre_chien_3500.png',
    },
    {
      'target': 5000,
      'title': 'King Gnomi',
      'asset':
          'assets/images/badges/mascotte_run/king_gnomi_5000.png',
    },
  ];

  static const List<Map<String, dynamic>> _legendaryBadges = [
    {
      'key': 'mascotte_run_legend_queen_wendy',
      'title': 'Queen Wendy',
      'subtitle': 'Atteins 1 500 m avec Wendy',
      'asset':
          'assets/images/badges/mascotte_run/queen_wendy.png',
    },
    {
      'key': 'mascotte_run_legend_swan_fusee',
      'title': 'Swan La Fusée',
      'subtitle': 'Atteins 3 000 m avec Swan',
      'asset':
          'assets/images/badges/mascotte_run/swan_la_fusee.png',
    },
    {
      'key': 'mascotte_run_legend_dean_sage',
      'title': 'Dean Le Sage',
      'subtitle': 'Atteins 5 000 m avec Dean',
      'asset':
          'assets/images/badges/mascotte_run/dean_le_sage.png',
    },
  ];

  static const List<Map<String, dynamic>> _twiixBadges = [
    {
      'key': 'mascotte_run_badge_twiix_gauche',
      'title': 'Twiix Gauche',
      'subtitle': 'Déclenche BOOST ZIN !',
      'asset':
          'assets/images/badges/mascotte_run/twiix_gauche.png',
    },
    {
      'key': 'mascotte_run_badge_twiix_droit',
      'title': 'Twiix Droit',
      'subtitle': 'Déclenche PLUIE DE BALLONS !',
      'asset':
          'assets/images/badges/mascotte_run/twiix_droit.webp',
    },
    {
      'key': 'mascotte_run_badge_3_2_zin',
      'title': '3, 2, ZIN !',
      'subtitle': 'Déclenche le MODE TWIIX ×2',
      'asset':
          'assets/images/badges/mascotte_run/3_2_zin.webp',
    },
  ];


  @override
  void initState() {
    super.initState();
    _loadProgress();
  }

  Future<void> _loadProgress() async {
    final prefs = await SharedPreferences.getInstance();

    final best =
        prefs.getInt('mascotte_run_best_distance') ?? 0;

    final legendary = <String>{};

    const legendaryKeys = [
      'mascotte_run_legend_queen_wendy',
      'mascotte_run_legend_swan_fusee',
      'mascotte_run_legend_dean_sage',
    ];

    for (final key in legendaryKeys) {
      if (prefs.getBool(key) == true) {
        legendary.add(key);
      }
    }

    const twiixKeys = [
      'mascotte_run_badge_twiix_gauche',
      'mascotte_run_badge_twiix_droit',
      'mascotte_run_badge_3_2_zin',
    ];

    final twiix = <String>{};

    for (final key in twiixKeys) {
      if (prefs.getBool(key) == true) {
        twiix.add(key);
      }
    }

    if (!mounted) return;

    setState(() {
      _bestDistance = best;
      _unlockedLegendary = legendary;
      _unlockedTwiix = twiix;
    });
  }

  void _openBadge({
    required String asset,
    required String title,
    required bool unlocked,
    String? subtitle,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            title: Text(title),
            backgroundColor: Colors.black,
          ),
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 4,
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(24),
                        child: ColorFiltered(
                          colorFilter: unlocked
                              ? const ColorFilter.mode(
                                  Colors.transparent,
                                  BlendMode.dst,
                                )
                              : const ColorFilter.mode(
                                  Color(0xFF555555),
                                  BlendMode.saturation,
                                ),
                          child: Image.asset(
                            asset,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                    if (!unlocked)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(
                            alpha: 0.72,
                          ),
                          borderRadius:
                              BorderRadius.circular(22),
                          border: Border.all(
                            color: Colors.white24,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.lock_rounded,
                              color: Colors.white,
                              size: 42,
                            ),
                            if (subtitle != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                subtitle,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontWeight:
                                      FontWeight.w800,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unlockedCount = _distanceBadges
        .where(
          (badge) =>
              _bestDistance >= (badge['target'] as int),
        )
        .length;

    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      appBar: AppBar(
        title: const Text('Badges Mascotte Run'),
        backgroundColor: Colors.black,
      ),
      body: SafeArea(
        child: ListView(
          padding:
              const EdgeInsets.fromLTRB(16, 16, 16, 30),
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFF15151B),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: pink.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                children: [
                  const Icon(
                    Icons.workspace_premium_rounded,
                    color: pink,
                    size: 34,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'RECORD  $_bestDistance m',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '$unlockedCount / 5 badges de distance débloqués',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'BADGES DE DISTANCE',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Cours toujours plus loin pour compléter la collection.',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 14),
            for (final badge in _distanceBadges)
              _buildDistanceBadge(badge),
            const SizedBox(height: 22),
            const Text(
              'BADGES TWIIX',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '${_unlockedTwiix.length} / 3 badges Twiix débloqués',
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            for (final badge in _twiixBadges)
              _buildTwiixBadge(badge),
            const SizedBox(height: 22),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'BADGES LÉGENDAIRES',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: pink.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'ULTRA RARES',
                    style: TextStyle(
                      color: pink,
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            const Text(
              'Wendy, Swan et Dean possèdent leurs propres récompenses légendaires.',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 14),
            for (final badge in _legendaryBadges)
              _buildLegendaryBadge(badge),
          ],
        ),
      ),
    );
  }

  Widget _buildDistanceBadge(
    Map<String, dynamic> badge,
  ) {
    final target = badge['target'] as int;
    final title = badge['title'] as String;
    final asset = badge['asset'] as String;

    final unlocked = _bestDistance >= target;

    final progress =
        (_bestDistance / target)
            .clamp(0.0, 1.0)
            .toDouble();

    return GestureDetector(
      onTap: () => _openBadge(
        asset: asset,
        title: title,
        unlocked: unlocked,
        subtitle: unlocked
            ? 'Badge débloqué'
            : 'Atteins $target m pour le débloquer',
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF121218),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: unlocked
                ? pink.withValues(alpha: 0.55)
                : Colors.white12,
            width: unlocked ? 2 : 1,
          ),
          boxShadow: unlocked
              ? [
                  BoxShadow(
                    color: pink.withValues(alpha: 0.10),
                    blurRadius: 18,
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius:
                        const BorderRadius.vertical(
                      top: Radius.circular(21),
                    ),
                    child: ColorFiltered(
                      colorFilter: unlocked
                          ? const ColorFilter.mode(
                              Colors.transparent,
                              BlendMode.dst,
                            )
                          : const ColorFilter.mode(
                              Color(0xFF555555),
                              BlendMode.saturation,
                            ),
                      child: Opacity(
                        opacity: unlocked ? 1 : 0.38,
                        child: Image.asset(
                          asset,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                ),
                if (!unlocked)
                  const Positioned.fill(
                    child: Center(
                      child: CircleAvatar(
                        radius: 31,
                        backgroundColor:
                            Color(0xCC09090D),
                        child: Icon(
                          Icons.lock_rounded,
                          color: Colors.white,
                          size: 32,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: unlocked
                          ? pink
                          : const Color(0xCC09090D),
                      borderRadius:
                          BorderRadius.circular(18),
                    ),
                    child: Text(
                      unlocked
                          ? 'DÉBLOQUÉ'
                          : '$target m',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: unlocked
                          ? Colors.white
                          : Colors.white60,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius:
                        BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 7,
                      backgroundColor: Colors.white10,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    unlocked
                        ? '$target m atteints'
                        : '$_bestDistance / $target m',
                    style: TextStyle(
                      color: unlocked
                          ? pink
                          : Colors.white38,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTwiixBadge(
    Map<String, dynamic> badge,
  ) {
    final key = badge['key'] as String;
    final title = badge['title'] as String;
    final asset = badge['asset'] as String;
    final subtitle = badge['subtitle'] as String;

    final unlocked = _unlockedTwiix.contains(key);

    return GestureDetector(
      onTap: () => _openBadge(
        asset: asset,
        title: title,
        unlocked: unlocked,
        subtitle: unlocked
            ? 'Badge Twiix débloqué'
            : subtitle,
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF121218),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: unlocked
                ? const Color(0xFFFF4081)
                    .withValues(alpha: 0.45)
                : Colors.white12,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius:
                        const BorderRadius.vertical(
                      top: Radius.circular(21),
                    ),
                    child: Container(
                      color: const Color(0xFF0B0B10),
                      child: ColorFiltered(
                        colorFilter: unlocked
                            ? const ColorFilter.mode(
                                Colors.transparent,
                                BlendMode.dst,
                              )
                            : const ColorFilter.mode(
                                Color(0xFF555555),
                                BlendMode.saturation,
                              ),
                        child: Opacity(
                          opacity: unlocked ? 1.0 : 0.42,
                          child: Image.asset(
                            asset,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (!unlocked)
                  const Positioned.fill(
                    child: Center(
                      child: CircleAvatar(
                        radius: 34,
                        backgroundColor:
                            Color(0xCC09090D),
                        child: Icon(
                          Icons.lock_rounded,
                          color: Colors.white,
                          size: 36,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xCC09090D),
                      borderRadius:
                          BorderRadius.circular(18),
                    ),
                    child: const Text(
                      'TWIIX',
                      style: TextStyle(
                        color: Color(0xFFFFD54F),
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    unlocked
                        ? Icons.bolt_rounded
                        : Icons.lock_rounded,
                    color: unlocked
                        ? const Color(0xFFFFD54F)
                        : Colors.white38,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: unlocked
                                ? Colors.white
                                : Colors.white70,
                            fontSize: 18,
                            fontWeight:
                                FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          unlocked
                              ? 'Débloqué'
                              : subtitle,
                          style: TextStyle(
                            color: unlocked
                                ? const Color(
                                    0xFFFFD54F,
                                  )
                                : Colors.white38,
                            fontSize: 12,
                            fontWeight:
                                FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    unlocked
                        ? Icons.check_circle_rounded
                        : Icons.lock_rounded,
                    color: unlocked
                        ? const Color(0xFFFFD54F)
                        : Colors.white38,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegendaryBadge(
    Map<String, dynamic> badge,
  ) {
    final key = badge['key'] as String;
    final title = badge['title'] as String;
    final asset = badge['asset'] as String;
    final subtitle = badge['subtitle'] as String;

    final unlocked = _unlockedLegendary.contains(key);

    return GestureDetector(
      onTap: () => _openBadge(
        asset: asset,
        title: title,
        unlocked: unlocked,
        subtitle: unlocked
            ? 'Badge légendaire débloqué'
            : subtitle,
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF121218),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: Colors.white12,
          ),
        ),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius:
                        const BorderRadius.vertical(
                      top: Radius.circular(21),
                    ),
                    child: ColorFiltered(
                      colorFilter:
                          const ColorFilter.mode(
                        Color(0xFF555555),
                        BlendMode.saturation,
                      ),
                      child: Opacity(
                        opacity: 0.42,
                        child: Image.asset(
                          asset,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                ),
                const Positioned.fill(
                  child: Center(
                    child: CircleAvatar(
                      radius: 34,
                      backgroundColor:
                          Color(0xCC09090D),
                      child: Icon(
                        Icons.lock_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xCC09090D),
                      borderRadius:
                          BorderRadius.circular(18),
                    ),
                    child: const Text(
                      'LÉGENDAIRE',
                      style: TextStyle(
                        color: Color(0xFFFFD54F),
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    color: Color(0xFFFFD54F),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 18,
                            fontWeight:
                                FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: Colors.white38,
                            fontSize: 12,
                            fontWeight:
                                FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.lock_rounded,
                    color: Colors.white38,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MascotteRunPlayPage extends StatefulWidget {
  const MascotteRunPlayPage({super.key});

  @override
  State<MascotteRunPlayPage> createState() =>
      _MascotteRunPlayPageState();
}

class _MascotteRunPlayPageState
    extends State<MascotteRunPlayPage>
    with WidgetsBindingObserver {
  static const String _soundPreferenceKey =
      'mascotte_run_sound_enabled';

  final AudioPlayer _musicPlayer = AudioPlayer();

  MascotteRunGame? _game;
  bool _soundEnabled = true;
  bool _pausedByLifecycle = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadGameSettings();
  }

  Future<void> _loadGameSettings() async {
    final prefs = await SharedPreferences.getInstance();

    final skinId =
        prefs.getString('mascotte_run_equipped_skin')
            ?? 'gnomi';

    final soundEnabled =
        prefs.getBool(_soundPreferenceKey) ?? true;

    if (!mounted) return;

    setState(() {
      _soundEnabled = soundEnabled;
      _game = MascotteRunGame(
        skinId: skinId,
        soundEnabled: soundEnabled,
      );
    });

    if (soundEnabled) {
      await _startMusic();
    }
  }

  Future<void> _startMusic() async {
    try {
      await _musicPlayer.setReleaseMode(
        ReleaseMode.loop,
      );
      await _musicPlayer.setVolume(0.32);

      await _musicPlayer.play(
        AssetSource(
          kIsWeb ? 'audio/mascotte_run_music.m4a' : 'audio/mascotte_run_music.ogg',
        ),
      );
    } catch (error) {
      debugPrint(
        'Mascotte Run audio error: $error',
      );
    }
  }

  Future<void> _toggleSound() async {
    final newValue = !_soundEnabled;

    setState(() {
      _soundEnabled = newValue;
    });

    final prefs = await SharedPreferences.getInstance();

    await prefs.setBool(
      _soundPreferenceKey,
      newValue,
    );

    if (newValue) {
      await _startMusic();
    } else {
      await _musicPlayer.stop();
    }

    if (mounted) {
      final prefs = await SharedPreferences.getInstance();

      final skinId =
          prefs.getString('mascotte_run_equipped_skin')
              ?? 'gnomi';

      setState(() {
        _game = MascotteRunGame(
          skinId: skinId,
          soundEnabled: newValue,
        );
      });
    }
  }

  @override
  void didChangeAppLifecycleState(
    AppLifecycleState state,
  ) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      if (_soundEnabled) {
        _pausedByLifecycle = true;
        _musicPlayer.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_soundEnabled && _pausedByLifecycle) {
        _pausedByLifecycle = false;
        _musicPlayer.resume();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _musicPlayer.stop();
    _musicPlayer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;

    return Scaffold(
      backgroundColor: const Color(0xFF09090D),
      body: SafeArea(
        child: game == null
            ? const Center(
                child: CircularProgressIndicator(
                  color: pink,
                ),
              )
            : Stack(
                children: [
                  Positioned.fill(
                    child: GameWidget(
                      game: game,
                    ),
                  ),
                  Positioned(
                    top: 10,
                    left: 10,
                    child: IconButton.filledTonal(
                      onPressed: () =>
                          Navigator.pop(context),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: IconButton.filledTonal(
                      tooltip: _soundEnabled
                          ? 'Couper la musique'
                          : 'Activer la musique',
                      onPressed: _toggleSound,
                      icon: Icon(
                        _soundEnabled
                            ? Icons.volume_up_rounded
                            : Icons.volume_off_rounded,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
