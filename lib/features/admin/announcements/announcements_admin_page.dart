import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/dialogs.dart';
import '../../announcements/domain/announcement.dart';
import '../../announcements/presentation/announcement_banner.dart';
import '../../announcements/presentation/announcement_providers.dart';
import '../shared/admin_providers.dart';

/// Publishes an announcement banner to every student's home screen, with an
/// adjustable display time (minimum 24 hours) and an optional push notification.
class AnnouncementsAdminPage extends ConsumerStatefulWidget {
  const AnnouncementsAdminPage({super.key});

  @override
  ConsumerState<AnnouncementsAdminPage> createState() =>
      _AnnouncementsAdminPageState();
}

class _AnnouncementsAdminPageState
    extends ConsumerState<AnnouncementsAdminPage> {
  static const _minHours = 24;
  static const _maxHours = 24 * 90;
  static const _presets = <(String, int)>[
    ('24 hours', 24),
    ('2 days', 48),
    ('3 days', 72),
    ('7 days', 168),
    ('14 days', 336),
    ('30 days', 720),
  ];

  final _functions = FirebaseFunctions.instanceFor(region: 'europe-west2');
  final _title = TextEditingController();
  final _message = TextEditingController();
  final _customHours = TextEditingController();

  int _hours = 24;
  bool _custom = false;
  bool _sendPush = true;
  bool _busy = false;
  String? _removingId;

  @override
  void dispose() {
    _title.dispose();
    _message.dispose();
    _customHours.dispose();
    super.dispose();
  }

  int? get _effectiveHours =>
      _custom ? int.tryParse(_customHours.text.trim()) : _hours;

  bool get _durationValid {
    final h = _effectiveHours;
    return h != null && h >= _minHours && h <= _maxHours;
  }

  static String _label(int hours) {
    if (hours % 24 == 0) {
      final days = hours ~/ 24;
      return days == 1 ? '24 hours' : '$days days';
    }
    return '$hours hours';
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _publish() async {
    if (_busy) return;
    final message = _message.text.trim();
    final hours = _effectiveHours;
    if (message.isEmpty) {
      _snack('Write the announcement message first');
      return;
    }
    if (hours == null || !_durationValid) {
      _snack('The banner must be displayed for 24 hours to 90 days');
      return;
    }

    final students = ref.read(adminStudentsProvider).valueOrNull;
    final activeCount = students?.where((s) => s.isActive).length;
    final audience = activeCount == null
        ? 'all students'
        : '$activeCount student${activeCount == 1 ? '' : 's'}';
    final ok = await confirmDialog(
      context,
      title: 'Publish announcement?',
      message:
      'It will appear on every student’s home screen for ${_label(hours)}.'
          '${_sendPush ? '\n\nA push notification will be sent now to $audience, even if their app is closed.' : '\n\nNo push notification will be sent.'}'
          '\n\nThis can’t be recalled once published, only removed from the banner.',
      confirmLabel: 'Publish',
      cancelLabel: 'Review',
    );
    if (!ok || !mounted) return;

    setState(() => _busy = true);
    try {
      final res = await _functions
          .httpsCallable(
        'publishAnnouncement',
        options: HttpsCallableOptions(timeout: const Duration(minutes: 5)),
      )
          .call({
        'title': _title.text.trim(),
        'message': message,
        'durationHours': hours,
        'sendPush': _sendPush,
      });
      final data = Map<String, dynamic>.from(res.data as Map);
      final recipients = (data['recipients'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      _title.clear();
      _message.clear();
      setState(() {});
      _snack(
        _sendPush
            ? 'Published. Push sent to $recipients student${recipients == 1 ? '' : 's'}.'
            : 'Published. Students will see the banner on their home screen.',
      );
    } on FirebaseFunctionsException catch (e) {
      _snack(e.message ?? 'Could not publish the announcement.');
    } catch (e) {
      _snack('Could not publish the announcement: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(Announcement a) async {
    final ok = await confirmDialog(
      context,
      title: 'Remove this banner?',
      message:
      'Students will stop seeing it straight away. Push notifications '
          'already sent can’t be recalled.',
      confirmLabel: 'Remove banner',
      cancelLabel: 'Keep it',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _removingId = a.id);
    try {
      await _functions.httpsCallable('withdrawAnnouncement').call({'id': a.id});
      _snack('Banner removed');
    } on FirebaseFunctionsException catch (e) {
      _snack(e.message ?? 'Could not remove the banner.');
    } catch (e) {
      _snack('Could not remove the banner: $e');
    } finally {
      if (mounted) setState(() => _removingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final history =
        ref.watch(announcementHistoryProvider).valueOrNull ??
            const <Announcement>[];
    final now = DateTime.now().toUtc();
    final previewText = _message.text.trim();

    return Scaffold(
      appBar: AppBar(title: const Text('Announcements')),
      body: ListView(
        children: [
          ContentWidth(
            maxWidth: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Publish a banner on every student’s home screen, with an '
                      'optional push notification.',
                  style: t.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.md),

                TextField(
                  controller: _title,
                  enabled: !_busy,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Title (optional)',
                    prefixIcon: Icon(Icons.title),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextField(
                  controller: _message,
                  enabled: !_busy,
                  maxLength: 500,
                  minLines: 3,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Message',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),

                Text('Display for', style: t.titleSmall),
                const SizedBox(height: 4),
                Text(
                  'The banner stays visible for at least 24 hours.',
                  style: t.bodySmall,
                ),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in _presets)
                      ChoiceChip(
                        label: Text(p.$1),
                        selected: !_custom && _hours == p.$2,
                        onSelected: _busy
                            ? null
                            : (_) => setState(() {
                          _custom = false;
                          _hours = p.$2;
                        }),
                      ),
                    ChoiceChip(
                      label: const Text('Custom'),
                      selected: _custom,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _custom = true),
                    ),
                  ],
                ),
                if (_custom) ...[
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    controller: _customHours,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Hours to display',
                      helperText: 'Minimum 24 hours, maximum 2160 (90 days)',
                      errorText:
                      _customHours.text.isNotEmpty && !_durationValid
                          ? 'Enter 24 to 2160 hours'
                          : null,
                      suffixText: 'hours',
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),

                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _sendPush,
                  onChanged: _busy ? null : (v) => setState(() => _sendPush = v),
                  title: const Text('Send push notification'),
                  subtitle: Text(
                    _sendPush
                        ? 'Students are notified on their phones now, even when the app is closed.'
                        : 'Banner only. No notification is sent.',
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),

                Text('Preview', style: t.titleSmall),
                const SizedBox(height: AppSpacing.sm),
                AnnouncementCard(
                  title: _title.text,
                  message: previewText.isEmpty
                      ? 'Your message will appear here.'
                      : previewText,
                ),
                const SizedBox(height: AppSpacing.md),

                FilledButton.icon(
                  onPressed: _busy ? null : _publish,
                  icon: _busy
                      ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                      : const Icon(Icons.campaign_outlined),
                  label: Text(_busy ? 'Publishing…' : 'Publish announcement'),
                ),

                const SizedBox(height: AppSpacing.xl),
                const Divider(),
                const SizedBox(height: AppSpacing.sm),
                Text('Recent announcements', style: t.titleMedium),
                const SizedBox(height: AppSpacing.sm),
                if (history.isEmpty)
                  Text('Nothing published yet.', style: t.bodyMedium),
                for (final a in history)
                  _HistoryCard(
                    announcement: a,
                    live: a.isLive(now),
                    removing: _removingId == a.id,
                    onRemove: () => _remove(a),
                  ),
                const SizedBox(height: AppSpacing.lg),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.announcement,
    required this.live,
    required this.removing,
    required this.onRemove,
  });

  final Announcement announcement;
  final bool live;
  final bool removing;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final a = announcement;
    final t = Theme.of(context).textTheme;
    final status = a.isWithdrawn
        ? 'Removed'
        : live
        ? 'Live until ${DateTimeUtils.formatDateTime(a.expiresAt)}'
        : 'Ended ${DateTimeUtils.formatDateTime(a.expiresAt)}';
    final push = a.pushRequested
        ? 'Push sent to ${a.pushRecipients} student${a.pushRecipients == 1 ? '' : 's'}'
        : 'No push notification';

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  live ? Icons.circle : Icons.circle_outlined,
                  size: 12,
                  color: live ? AppColors.success : AppColors.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    a.title ?? 'Announcement',
                    style: t.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              a.message,
              style: t.bodyMedium,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            Text(
              'Published ${DateTimeUtils.formatDateTime(a.startsAt)} · $status',
              style: t.bodySmall,
            ),
            Text(push, style: t.bodySmall),
            if (live)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: removing ? null : onRemove,
                  icon: removing
                      ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                      : const Icon(Icons.visibility_off_outlined, size: 18),
                  label: const Text('Remove banner'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}