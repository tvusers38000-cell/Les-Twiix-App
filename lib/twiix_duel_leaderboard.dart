import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TwiixDuelLeaderboard {
  static const collection = 'twiix_duel_scores';

  CollectionReference<Map<String, dynamic>> get _scores =>
      FirebaseFirestore.instance.collection(collection);

  Stream<QuerySnapshot<Map<String, dynamic>>> watchTop() =>
      _scores.orderBy('bestStreak', descending: true).limit(50).snapshots();

  static String _pendingKey(String uid) => 'twiix_duel_pending_streak_$uid';

  static String? get playerUid {
    final user = FirebaseAuth.instance.currentUser;
    return user == null || user.isAnonymous ? null : user.uid;
  }

  static Future<void> discardPending(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingKey(uid));
  }

  Future<void> submit(String uid, int streak) async {
    if (streak < 1 || playerUid != uid) return;
    final prefs = await SharedPreferences.getInstance();
    if (playerUid != uid) return;
    final key = _pendingKey(uid);
    if (streak > (prefs.getInt(key) ?? 0)) {
      await prefs.setInt(key, streak);
    }
    await sync(uid);
  }

  Future<void> sync(String uid) async {
    if (playerUid != uid) return;
    final prefs = await SharedPreferences.getInstance();
    final key = _pendingKey(uid);
    final streak = prefs.getInt(key) ?? 0;
    if (streak < 1 || playerUid != uid) return;

    final profile = FirebaseFirestore.instance.collection('users').doc(uid);
    final record = _scores.doc(uid);
    await FirebaseFirestore.instance.runTransaction<void>((transaction) async {
      if (playerUid != uid) throw StateError('Le compte Twiix a changé.');
      final previous = await transaction.get(record);
      final best = previous.data()?['bestStreak'] as int? ?? 0;
      if (best >= streak) return;

      final data = (await transaction.get(profile)).data();
      final pseudo = data?['pseudo'];
      if (pseudo is! String || pseudo.trim().isEmpty) {
        throw StateError('Le profil Twiix n’a pas de pseudo.');
      }
      if (playerUid != uid) throw StateError('Le compte Twiix a changé.');
      transaction.set(record, {
        'pseudo': pseudo,
        'bestStreak': streak,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
    if ((prefs.getInt(key) ?? 0) <= streak) {
      await prefs.remove(key);
    }
  }
}
