import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

class PushNotificationService {
  StreamSubscription<String>? _registration;
  int _session = 0;

  Future<void> start({
    required String expectedUid,
    required Future<void> Function(String fid) onRegistered,
    bool askPermission = false,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    final session = ++_session;
    final previous = _registration;
    _registration = null;

    bool isCurrent() =>
        session == _session &&
            expectedUid.isNotEmpty &&
            FirebaseAuth.instance.currentUser?.uid == expectedUid;

    try {
      await previous?.cancel();
      if (!isCurrent()) return;

      final messaging = FirebaseMessaging.instance;
      var settings = await messaging.getNotificationSettings();
      if (!isCurrent()) return;

      if (askPermission &&
          settings.authorizationStatus != AuthorizationStatus.authorized) {
        settings = await messaging.requestPermission();
      }

      if (!isCurrent() ||
          settings.authorizationStatus != AuthorizationStatus.authorized) {
        return;
      }

      // Listen before registering so the first ID is not missed.
      _registration = messaging.onRegistered.listen(
            (fid) async {
          if (!isCurrent() || fid.isEmpty) return;
          try {
            await onRegistered(fid);
          } catch (_) {
            debugPrint('EcoFix push device sync failed.');
          }
        },
        onError: (Object error) {
          debugPrint('EcoFix push registration stream failed.');
        },
      );

      await messaging.register();
    } catch (_) {
      if (session == _session) {
        await stop();
        debugPrint('EcoFix push registration failed.');
      }
    }
  }

  // Stops the local listener only. Server unlinking is separate.
  Future<void> stop() async {
    _session++;
    final previous = _registration;
    _registration = null;
    await previous?.cancel();
  }
}