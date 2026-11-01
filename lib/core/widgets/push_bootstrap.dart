import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/presentation/auth_providers.dart';
import '../services/fcm_service.dart';
import 'dialogs.dart';

class PushBootstrap extends ConsumerStatefulWidget {
  const PushBootstrap({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PushBootstrap> createState() => _PushBootstrapState();
}

class _PushBootstrapState extends ConsumerState<PushBootstrap> {
  StreamSubscription<dynamic>? _sub;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;

      final uid = ref.read(currentUidProvider);

      if (uid == null) {
        debugPrint('[FCM] Registration skipped: user not signed in');
        return;
      }

      final fcm = ref.read(fcmServiceProvider);

      // Register the foreground listener independently of token setup.
      _sub = fcm.foregroundMessages.listen((message) {
        if (!mounted) return;

        final notification = message.notification;

        if (notification != null) {
          showSnack(
            context,
            [
              notification.title,
              notification.body,
            ].whereType<String>().join(': '),
          );
        }
      });

      try {
        debugPrint('[FCM] Registering device for signed-in user');

        final status = await fcm.register(uid);

        if (!mounted) return;

        ref.read(notificationPermissionProvider.notifier).state = status;

        debugPrint('[FCM] Registration completed: $status');
      } catch (error, stackTrace) {
        debugPrint('[FCM] REGISTRATION FAILED: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
