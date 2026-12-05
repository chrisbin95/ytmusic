import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../providers/app_providers.dart';
import '../services/audio_handler.dart';
import '../theme/app_theme.dart';

Future<void> showAudioEffectsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => const _AudioEffectsSheet(),
  );
}

class _AudioEffectsSheet extends ConsumerStatefulWidget {
  const _AudioEffectsSheet();

  @override
  ConsumerState<_AudioEffectsSheet> createState() => _AudioEffectsSheetState();
}

class _AudioEffectsSheetState extends ConsumerState<_AudioEffectsSheet> {
  AndroidEqualizerParameters? _eqParams;
  bool _eqUnavailable = false;

  @override
  void initState() {
    super.initState();
    _loadEqParameters();
  }

  Future<void> _loadEqParameters() async {
    try {
      final params =
          await ref.read(audioHandlerProvider).equalizer.parameters;
      if (mounted) {
        setState(() => _eqParams = params);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _eqUnavailable = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final handler = ref.read(audioHandlerProvider);

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.5,
        maxChildSize: 0.92,
        builder: (context, scrollController) {
          return ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Center(
                child: Container(
                  width: 38,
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
                    'Audio Effects & Equalizer',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  TextButton(
                    onPressed: () async {
                      await notifier.resetAudioEffects();
                      await _loadEqParameters();
                    },
                    child: const Text('Reset'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('5-Band Equalizer'),
                subtitle: Text(
                  settings.eqEnabled
                      ? 'Preset: ${settings.eqPreset}'
                      : 'Off',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                value: settings.eqEnabled,
                onChanged: (value) async {
                  await notifier.setEqEnabled(value);
                  await _loadEqParameters();
                },
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: YTMusicAudioHandler.eqPresets.keys.map((preset) {
                  final selected = settings.eqPreset == preset;
                  return ChoiceChip(
                    label: Text(
                      preset,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    selected: selected,
                    showCheckmark: false,
                    onSelected: settings.eqEnabled
                        ? (_) async {
                            await notifier.setEqPreset(preset);
                            await _loadEqParameters();
                          }
                        : null,
                    selectedColor: AppTheme.accent.withValues(alpha: 0.35),
                    backgroundColor: AppTheme.surfaceElevated,
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              if (_eqUnavailable)
                const Text(
                  'Hardware equalizer parameters become available once audio playback initializes on Android.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                )
              else if (_eqParams != null)
                ..._eqParams!.bands.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final band = entry.value;
                  final freqHz = band.centerFrequency.round();
                  final label = freqHz >= 1000
                      ? '${(freqHz / 1000).toStringAsFixed(1)} kHz'
                      : '$freqHz Hz';
                  return Row(
                    children: [
                      SizedBox(
                        width: 64,
                        child: Text(
                          label,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: band.gain.clamp(
                            _eqParams!.minDecibels,
                            _eqParams!.maxDecibels,
                          ),
                          min: _eqParams!.minDecibels,
                          max: _eqParams!.maxDecibels,
                          onChanged: settings.eqEnabled
                              ? (val) async {
                                  await handler.setBandGain(idx, val);
                                  if (mounted) {
                                    setState(() {});
                                  }
                                }
                              : null,
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${band.gain.toStringAsFixed(1)}dB',
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
                  );
                }),
              const Divider(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Loudness & Bass Boost',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '+${settings.loudnessGainDb.toStringAsFixed(1)} dB',
                    style: const TextStyle(
                      color: AppTheme.accentBright,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: settings.loudnessGainDb,
                min: 0.0,
                max: 15.0,
                divisions: 30,
                onChanged: notifier.setLoudnessGainDb,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Pitch',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${settings.pitch.toStringAsFixed(2)}x',
                    style: const TextStyle(
                      color: AppTheme.accentBright,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: settings.pitch,
                min: 0.75,
                max: 1.25,
                divisions: 20,
                onChanged: notifier.setPitch,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Playback Speed',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${settings.speed.toStringAsFixed(2)}x',
                    style: const TextStyle(
                      color: AppTheme.accentBright,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: settings.speed,
                min: 0.75,
                max: 1.50,
                divisions: 15,
                onChanged: notifier.setSpeed,
              ),
            ],
          );
        },
      ),
    );
  }
}
