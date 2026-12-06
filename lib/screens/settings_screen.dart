import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_providers.dart';
import '../services/cache_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/audio_effects_sheet.dart';
import '../widgets/sleep_timer_sheet.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>.microtask(
      () => ref.read(settingsProvider.notifier).refreshCacheSize(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final localState = ref.watch(localTracksProvider);
    final sleepRemaining = ref.watch(sleepTimerProvider).valueOrNull;
    final handler = ref.read(audioHandlerProvider);

    String sleepSubtitle;
    if (sleepRemaining != null) {
      final mins = sleepRemaining.inMinutes;
      final secs = (sleepRemaining.inSeconds % 60).toString().padLeft(2, '0');
      sleepSubtitle = 'Active: $mins:$secs remaining';
    } else if (handler.sleepAtEndOfTrack) {
      sleepSubtitle = 'Active: Stops at end of track';
    } else {
      sleepSubtitle = 'Off';
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: [
          const _SettingsSectionTitle('Audio Effects & Sleep Timer'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.equalizer_rounded,
                    color: AppTheme.accentBright,
                  ),
                  title: const Text('Equalizer, Loudness & Pitch'),
                  subtitle: Text(
                    settings.eqEnabled
                        ? 'EQ: ${settings.eqPreset} • Pitch: ${settings.pitch.toStringAsFixed(2)}x'
                        : 'EQ: Off • Pitch: ${settings.pitch.toStringAsFixed(2)}x',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showAudioEffectsSheet(context),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.bedtime_rounded,
                    color: AppTheme.accentBright,
                  ),
                  title: const Text('Sleep Timer'),
                  subtitle: Text(
                    sleepSubtitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showSleepTimerSheet(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const _SettingsSectionTitle('Playback & Radio'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Auto-Queue Radio'),
                  subtitle: const Text(
                    'Automatically append related tracks at the end of your queue',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  value: settings.radioAutoQueue,
                  onChanged: notifier.setRadioAutoQueue,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('High-Quality Audio'),
                  subtitle: const Text(
                    'Stream highest available audio quality when supported',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  value: settings.highQualityAudio,
                  onChanged: notifier.setHighQualityAudio,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const _SettingsSectionTitle('Local Music Library'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Auto-Scan Device Music'),
                  subtitle: const Text(
                    'Scan phone storage automatically and add local tracks to Library',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  value: settings.autoScanLocalMusic,
                  onChanged: notifier.setAutoScanLocalMusic,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.library_music_rounded,
                    color: AppTheme.accentBright,
                  ),
                  title: const Text('Scan Phone Storage'),
                  subtitle: Text(
                    localState.isScanning
                        ? 'Scanning device folders...'
                        : '${localState.tracks.length} local ${localState.tracks.length == 1 ? 'song' : 'songs'} in Library',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  trailing: FilledButton.tonalIcon(
                    onPressed: localState.isScanning
                        ? null
                        : () async {
                            await ref
                                .read(localTracksProvider.notifier)
                                .scanDevice(promptPermission: true);
                            if (context.mounted) {
                              final count =
                                  ref.read(localTracksProvider).tracks.length;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Found $count local music ${count == 1 ? 'file' : 'files'}',
                                  ),
                                ),
                              );
                            }
                          },
                    icon: localState.isScanning
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(localState.isScanning ? 'Scanning' : 'Scan'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const _SettingsSectionTitle('Temporary Audio Cache'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Cached Audio Size',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${AudioCacheManager.formatBytes(settings.cacheSizeBytes)} used of ${settings.cacheLimitMb} MB',
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                      FilledButton.tonalIcon(
                        onPressed: settings.isClearing
                            ? null
                            : () async {
                                await notifier.clearCache();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Audio cache cleared'),
                                    ),
                                  );
                                }
                              },
                        icon: settings.isClearing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cleaning_services_rounded),
                        label: const Text('Clear Cache'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Maximum Cache Limit',
                        style: TextStyle(fontWeight: FontWeight.w500),
                      ),
                      Text(
                        '${settings.cacheLimitMb} MB',
                        style: const TextStyle(
                          color: AppTheme.accentBright,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: settings.cacheLimitMb.toDouble(),
                    min: 128,
                    max: 2048,
                    divisions: 15,
                    label: '${settings.cacheLimitMb} MB',
                    onChanged: (value) =>
                        notifier.setCacheLimitMb(value.round()),
                  ),
                  const Text(
                    'Temporary session audio cache files are purged automatically when the session ends.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionTitle extends StatelessWidget {
  const _SettingsSectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}
