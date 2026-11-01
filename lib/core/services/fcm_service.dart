import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'firebase_providers.dart';

class FcmService {
  FcmService(this._messaging, this._db);

  final FirebaseMessaging _messaging;
  final FirebaseFirestore _db;

  String? _registeredUid;
  String? _token;
  StreamSubscription<String>? _tokenSubscription;

  Future<AuthorizationStatus> register(String uid) async {
    if (kIsWeb) return AuthorizationStatus.notDetermined;

    debugPrint('[FCM] Starting registration for $defaultTargetPlatform');

    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    debugPrint('[FCM] Permission: ${settings.authorizationStatus}');

    final granted =
        settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;

    if (!granted) {
      debugPrint('[FCM] Notification permission not granted');
      return settings.authorizationStatus;
    }

    _registeredUid = uid;

    // On iOS, Firebase Messaging must wait for APNs registration.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      String? apnsToken;

      for (var attempt = 1; attempt <= 20; attempt++) {
        apnsToken = await _messaging.getAPNSToken();

        if (apnsToken != null && apnsToken.isNotEmpty) {
          debugPrint('[FCM] APNs token received');
          break;
        }

        debugPrint('[FCM] Waiting for APNs token ($attempt/20)');
        await Future<void>.delayed(const Duration(seconds: 1));
      }

      if (apnsToken == null || apnsToken.isEmpty) {
        throw StateError(
          'iOS APNs token unavailable after 20 attempts. '
          'Check Apple notification registration and iOS configuration.',
        );
      }
    }

    final token = await _messaging.getToken();

    if (token == null || token.isEmpty) {
      throw StateError('[FCM] Firebase returned an empty FCM token');
    }

    debugPrint('[FCM] FCM token received (${token.length} characters)');

    await _save(uid, token);
    debugPrint('[FCM] Device token saved successfully');

    // Create only one token refresh listener per service instance.
    _tokenSubscription ??= _messaging.onTokenRefresh.listen(
      (newToken) async {
        final currentUid = _registeredUid;

        if (currentUid == null || newToken.isEmpty) return;

        try {
          final previousToken = _token;
          await _save(currentUid, newToken);

          if (previousToken != null && previousToken != newToken) {
            await _deleteToken(currentUid, previousToken);
          }

          debugPrint('[FCM] Refreshed token saved');
        } catch (error, stackTrace) {
          debugPrint('[FCM] Token refresh failed: $error');
          debugPrintStack(stackTrace: stackTrace);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('[FCM] Token refresh stream error: $error');
        debugPrintStack(stackTrace: stackTrace);
      },
    );

    return settings.authorizationStatus;
  }

  Future<void> _save(String uid, String token) async {
    await _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(token)
        .set({
          'token': token,
          'platform': defaultTargetPlatform.name,
          'updatedAt': FieldValue.serverTimestamp(),
        });

    _token = token;
  }

  Future<void> _deleteToken(String uid, String token) {
    return _db
        .collection('users')
        .doc(uid)
        .collection('devices')
        .doc(token)
        .delete();
  }

  Future<void> unregister(String uid) async {
    final token = _token;

    _registeredUid = null;
    _token = null;

    if (token == null || kIsWeb) return;

    try {
      await _deleteToken(uid, token);
      debugPrint('[FCM] Device token removed on sign-out');
    } catch (error) {
      debugPrint('[FCM] Failed to remove device token: $error');
    }
  }

  void dispose() {
    _tokenSubscription?.cancel();
  }

  Stream<RemoteMessage> get foregroundMessages => kIsWeb
      ? const Stream<RemoteMessage>.empty()
      : FirebaseMessaging.onMessage;
}

final fcmServiceProvider = Provider<FcmService>((ref) {
  final service = FcmService(
    ref.watch(firebaseMessagingProvider),
    ref.watch(firestoreProvider),
  );

  ref.onDispose(service.dispose);
  return service;
});

final notificationPermissionProvider = StateProvider<AuthorizationStatus?>(
  (_) => null,
);
