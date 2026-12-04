import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_providers.dart';
import '../services/cache_manager.dart';
import '../theme/app_theme.dart';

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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          const _SettingsSectionTitle('Playback & Radio'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Auto-Queue Radio'),
                  subtitle: const Text(
                    'Automatically append related tracks at the end of your queue',
                  ),
                  value: settings.radioAutoQueue,
                  onChanged: notifier.setRadioAutoQueue,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('High-Quality Audio'),
                  subtitle: const Text(
                    'Stream highest available audio bitrate from YouTube',
                  ),
                  value: settings.highQualityAudio,
                  onChanged: notifier.setHighQualityAudio,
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
                              fontSize: 13,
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
                          color: AppTheme.accent,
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
                    'Audio streams are temporarily cached via LockCachingAudioSource to eliminate playback jitter and enable instant seeking.',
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
