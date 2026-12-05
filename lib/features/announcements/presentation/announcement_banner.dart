import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'announcement_providers.dart';

// Same palette as the student home screen.
const _panel = Color(0xFF101823);
const _line = Color(0xFF283241);
const _paper = Color(0xFFF5F7FA);
const _muted = Color(0xFF9AA8B7);
const _blue = Color(0xFF3979F6);

/// Announcement banner(s) for the top of the student home screen. Renders
/// nothing when there is no live announcement. Banners stay visible until they
/// expire (the admin picks at least 24 hours) and are not dismissible.
class AnnouncementBanner extends ConsumerStatefulWidget {
  const AnnouncementBanner({super.key});

  @override
  ConsumerState<AnnouncementBanner> createState() => _AnnouncementBannerState();
}

class _AnnouncementBannerState extends ConsumerState<AnnouncementBanner> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Re-check expiry while the app stays open.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(liveAnnouncementsProvider).valueOrNull ?? const [];
    final now = DateTime.now().toUtc();
    final live = all.where((a) => a.isLive(now)).take(3).toList();
    if (live.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < live.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            AnnouncementCard(title: live[i].title, message: live[i].message),
          ],
        ],
      ),
    );
  }
}

/// The banner visual (also used as the live preview in the admin composer).
class AnnouncementCard extends StatelessWidget {
  const AnnouncementCard({super.key, this.title, required this.message});

  final String? title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final heading = (title ?? '').trim();
    return Semantics(
      container: true,
      label: 'Announcement. ${heading.isEmpty ? '' : '$heading. '}$message',
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _panel,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _blue.withValues(alpha: 0.55)),
          boxShadow: [
            BoxShadow(
              color: _blue.withValues(alpha: 0.12),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _blue.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.campaign_rounded, color: _blue),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'ANNOUNCEMENT',
                    style: TextStyle(
                      color: _muted,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.6,
                    ),
                  ),
                  if (heading.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      heading,
                      style: const TextStyle(
                        color: _paper,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    message,
                    style: const TextStyle(
                      color: Color(0xFFDCE3EC),
                      fontSize: 14,
                      height: 1.45,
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