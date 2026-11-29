import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError('Utiliser la configuration Firebase Web.');
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError('Plateforme non configurée pour Firebase.');
    }
  }

  /// Loaded from an asset so the beta can be configured without recompiling.
  static FirebaseOptions webFromConfig(Map<String, Object?> config) {
    String requiredString(String key) {
      final value = config[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException(
          'Configuration Firebase Web : champ $key manquant.',
        );
      }
      return value.trim();
    }

    final appId = requiredString('appId');
    final sender = requiredString('messagingSenderId');
    final project = requiredString('projectId');
    if (project != android.projectId ||
        !appId.startsWith('1:$sender:web:') ||
        sender != android.messagingSenderId) {
      throw const FormatException(
        'Configuration Firebase Web Les Twiix invalide.',
      );
    }

    return FirebaseOptions(
      apiKey: requiredString('apiKey'),
      appId: appId,
      messagingSenderId: sender,
      projectId: project,
      authDomain: requiredString('authDomain'),
      storageBucket: config['storageBucket'] as String?,
    );
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDsNaxQd5qCA7QC33IdAajHCqby6SWtzHo',
    appId: '1:259034172860:android:032f5132f88d234e2fafb9',
    messagingSenderId: '259034172860',
    projectId: 'les-twiix',
    storageBucket: 'les-twiix.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyDccPzThbt4puILyurFZwRsmay7TmS8jNw',
    appId: '1:259034172860:ios:3149a0cc5c84d31f2fafb9',
    messagingSenderId: '259034172860',
    projectId: 'les-twiix',
    storageBucket: 'les-twiix.firebasestorage.app',
    iosBundleId: 'com.lestwiix.lesTwiixApp',
  );
}
