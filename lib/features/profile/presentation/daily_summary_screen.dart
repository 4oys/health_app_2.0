import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../health/data/device_services.dart';

class DailySummaryScreen extends StatefulWidget {
  const DailySummaryScreen({super.key, required this.notificationsEnabled});

  final bool notificationsEnabled;

  @override
  State<DailySummaryScreen> createState() => _DailySummaryScreenState();
}

class _DailySummaryScreenState extends State<DailySummaryScreen> {
  late Future<DailySummarySettings> _settings =
      DeviceServices.loadDailySummary();
  bool _busy = false;

  Future<void> _update(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      final updated = await DeviceServices.loadDailySummary();
      if (mounted) {
        setState(() {
          _settings = Future.value(updated);
        });
      }
    } catch (error) {
      debugPrint('Итоги дня ANVIA: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось сохранить настройку.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Итоги дня')),
    body: FutureBuilder<DailySummarySettings>(
      future: _settings,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() {
                _settings = DeviceServices.loadDailySummary();
              }),
              child: const Text('Повторить загрузку'),
            ),
          );
        }
        final settings = snapshot.data;
        if (settings == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final time = TimeOfDay(hour: settings.hour, minute: settings.minute);
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            AppCard(
              child: Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Присылать итоги дня'),
                    subtitle: const Text(
                      'Калории, вода и шаги в одном уведомлении',
                    ),
                    value: settings.enabled,
                    onChanged: _busy
                        ? null
                        : (enabled) => _update(
                            () => DeviceServices.saveDailySummary(
                              enabled: enabled,
                              hour: time.hour,
                              minute: time.minute,
                            ),
                          ),
                  ),
                  Semantics(
                    container: true,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Время уведомления'),
                      trailing: Text(
                        MaterialLocalizations.of(context)
                            .formatTimeOfDay(time, alwaysUse24HourFormat: true),
                      ),
                      onTap: _busy
                          ? null
                          : () async {
                              final selected = await showTimePicker(
                                context: context,
                                initialTime: time,
                                builder: (context, child) => MediaQuery(
                                  data: MediaQuery.of(context)
                                      .copyWith(alwaysUse24HourFormat: true),
                                  child: child!,
                                ),
                              );
                              if (mounted && selected != null) {
                                await _update(
                                  () => DeviceServices.saveDailySummary(
                                    enabled: settings.enabled,
                                    hour: selected.hour,
                                    minute: selected.minute,
                                  ),
                                );
                              }
                            },
                    ),
                  ),
                ],
              ),
            ),
            if (!widget.notificationsEnabled)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Включите «Напоминания» в настройках, чтобы получать итоги дня.',
                ),
              ),
          ],
        );
      },
    ),
  );
}
