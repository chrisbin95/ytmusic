import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

Future<void> showSleepTimerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _SleepTimerSheet(),
  );
}

class _SleepTimerSheet extends ConsumerWidget {
  const _SleepTimerSheet();

  static const List<(String, Duration)> _durations = <(String, Duration)>[
    ('15 minutes', Duration(minutes: 15)),
    ('30 minutes', Duration(minutes: 30)),
    ('45 minutes', Duration(minutes: 45)),
    ('1 hour', Duration(hours: 1)),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remaining = ref.watch(sleepTimerProvider).valueOrNull;
    final handler = ref.read(audioHandlerProvider);
    final endOfTrack = handler.sleepAtEndOfTrack;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Sleep Timer',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                if (remaining != null)
                  Text(
                    _formatDuration(remaining),
                    style: const TextStyle(
                      color: AppTheme.accentBright,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                else if (endOfTrack)
                  const Text(
                    'End of track',
                    style: TextStyle(
                      color: AppTheme.accentBright,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ..._durations.map(
              (item) => ListTile(
                leading: const Icon(Icons.bedtime_rounded),
                title: Text(item.$1),
                onTap: () {
                  handler.setSleepTimer(item.$2);
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Sleep timer set for ${item.$1}')),
                  );
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.music_off_rounded),
              title: const Text('Stop at end of current track'),
              trailing: endOfTrack
                  ? const Icon(
                      Icons.check_circle_rounded,
                      color: AppTheme.accentBright,
                    )
                  : null,
              onTap: () {
                handler.setSleepTimer(null, endOfTrack: true);
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Playback will pause after this track'),
                  ),
                );
              },
            ),
            if (remaining != null || endOfTrack)
              ListTile(
                leading: const Icon(
                  Icons.timer_off_rounded,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Turn off timer',
                  style: TextStyle(color: Colors.redAccent),
                ),
                onTap: () {
                  handler.setSleepTimer(null);
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final mins = d.inMinutes;
    final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }
}
