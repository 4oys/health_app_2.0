import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../health/data/device_services.dart';
import '../../health/data/local_health_store.dart';
import '../../help/presentation/help_screen.dart';
import 'daily_summary_screen.dart';
import 'reminder_settings_screen.dart';

String _themeLabel(ThemeMode mode) =>
    mode == ThemeMode.light ? 'Светлая' : 'Тёмная';

class ProfileSettingsScreen extends StatelessWidget {
  const ProfileSettingsScreen({
    super.key,
    required this.onExit,
    required this.stepGoal,
    required this.onStepGoalChanged,
    required this.onTemplates,
    required this.themeMode,
    required this.onThemeChanged,
    required this.activityEnabled,
    required this.onActivitySourcesChanged,
    required this.onActivityChanged,
    required this.reminders,
    required this.onRemindersChanged,
  });

  final VoidCallback onExit;
  final int stepGoal;
  final ValueChanged<int> onStepGoalChanged;
  final VoidCallback onTemplates;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeChanged;
  final bool activityEnabled;
  final VoidCallback onActivitySourcesChanged;
  final ValueChanged<bool>? onActivityChanged;
  final bool reminders;
  final ValueChanged<bool>? onRemindersChanged;

  Future<void> _editStepGoal(BuildContext context) async {
    final form = GlobalKey<FormState>();
    var value = '$stepGoal';
    final goal = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Цель по шагам'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: value,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Шагов в день'),
            onChanged: (text) => value = text,
            validator: (text) {
              final number = int.tryParse(text?.trim() ?? '');
              return number != null &&
                      number >= 1 &&
                      number <= LocalHealthStore.maxStepGoal
                  ? null
                  : 'Введите целое число от 1 до 100 000';
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, int.parse(value.trim()));
              }
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (context.mounted && goal != null && goal != stepGoal) {
      onStepGoalChanged(goal);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
    children: [
      AppCard(
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Тема'),
              subtitle: Text(_themeLabel(themeMode)),
              trailing: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined),
                    tooltip: 'Светлая тема',
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined),
                    tooltip: 'Тёмная тема',
                  ),
                ],
                selected: {themeMode},
                onSelectionChanged: (selection) =>
                    onThemeChanged(selection.single),
              ),
            ),
            if (DeviceServices.supportsActivitySources)
              Row(
                children: [
                  Expanded(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Данные активности'),
                      subtitle: const Text('Samsung Health и Health Connect'),
                      onTap: () async {
                        await showModalBottomSheet<void>(
                          context: context,
                          builder: (_) => const _ActivitySourcesSheet(),
                        );
                        onActivitySourcesChanged();
                      },
                    ),
                  ),
                  Semantics(
                    label: 'Чтение данных активности',
                    child: Switch(
                      value: activityEnabled,
                      onChanged: onActivityChanged,
                    ),
                  ),
                ],
              ),
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Напоминания'),
                    subtitle: const Text('Расписание и итоги дня'),
                    onTap: DeviceServices.supportsReminders
                        ? () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  _RemindersMenu(enabled: reminders),
                            ),
                          )
                        : null,
                  ),
                ),
                Semantics(
                  label: 'Уведомления ANVIA',
                  child: Switch(
                    value: reminders,
                    onChanged: DeviceServices.supportsReminders
                        ? onRemindersChanged
                        : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: () => _editStepGoal(context),
              leading: const Icon(Icons.directions_walk_outlined),
              title: const Text('Цель по шагам'),
              subtitle: Text(
                '${MaterialLocalizations.of(context).formatDecimal(stepGoal)} шагов в день',
              ),
              trailing: const Icon(Icons.chevron_right),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: onTemplates,
              leading: const Icon(Icons.calendar_view_week),
              title: const Text('Шаблоны приёмов пищи'),
              trailing: const Icon(Icons.chevron_right),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const HelpScreen()),
              ),
              leading: const Icon(Icons.help_outline),
              title: const Text('Помощь и вопросы'),
              trailing: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      OutlinedButton.icon(
        onPressed: onExit,
        icon: const Icon(Icons.logout),
        label: const Text('Выйти из аккаунта'),
      ),
    ],
  );
}

class _RemindersMenu extends StatelessWidget {
  const _RemindersMenu({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Напоминания')),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          child: Column(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Расписание напоминаний'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReminderSettingsScreen(enabled: enabled),
                  ),
                ),
              ),
              if (DeviceServices.supportsDailySummary) ...[
                const Divider(height: 1),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Итоги дня'),
                  subtitle: const Text('Уведомление о дневных целях'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          DailySummaryScreen(notificationsEnabled: enabled),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _ActivitySourcesSheet extends StatefulWidget {
  const _ActivitySourcesSheet();

  @override
  State<_ActivitySourcesSheet> createState() => _ActivitySourcesSheetState();
}

class _ActivitySourcesSheetState extends State<_ActivitySourcesSheet> {
  late var _sources = _load();
  bool _busy = false;

  Future<
    ({bool samsungAvailable, bool samsungConnected, Map<String, bool> connect})
  >
  _load() async => (
    samsungAvailable: await DeviceServices.samsungCaloriesAvailable(),
    samsungConnected: await DeviceServices.samsungActivityConnected(),
    connect: await DeviceServices.healthConnectStatus(),
  );

  Future<void> _change(Future<bool> Function() connect) async {
    setState(() => _busy = true);
    try {
      if (await connect()) {
        await DeviceServices.setActivitySourcesEnabled(true);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось подключить источник данных.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _sources = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FutureBuilder(
      future: _sources,
      builder: (context, snapshot) {
        final sources = snapshot.data;
        if (sources == null) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: snapshot.hasError
                ? TextButton(
                    onPressed: () => setState(() => _sources = _load()),
                    child: const Text('Повторить загрузку'),
                  )
                : const Center(
                    heightFactor: 2,
                    child: CircularProgressIndicator(),
                  ),
          );
        }
        final connect = sources.connect;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Источники активности',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (sources.samsungAvailable)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Samsung Health'),
                  subtitle: Text(
                    sources.samsungConnected
                        ? 'Подключено · в том числе потраченные калории'
                        : 'Подключить данные Samsung Health',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy
                      ? null
                      : () => _change(DeviceServices.connectSamsungCalories),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Health Connect'),
                subtitle: Text(switch (connect) {
                  {'partial': true} => 'Разрешена часть показателей',
                  {'connected': true} => 'Подключено · шаги, пульс и сон',
                  {'available': true} =>
                    'Подключить данные Mi Fitness и других приложений',
                  {'installRequired': true} =>
                    'Установить или обновить в Google Play',
                  _ => 'Недоступно на этом устройстве',
                }),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy
                    ? null
                    : connect['available'] == true
                    ? () => _change(DeviceServices.connectHealthConnect)
                    : connect['installRequired'] == true
                    ? () => _change(() async {
                        await DeviceServices.openHealthConnectStore();
                        return false;
                      })
                    : null,
              ),
              if (connect['canRequestBackground'] == true &&
                  connect['backgroundGranted'] != true)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _change(
                          DeviceServices.allowHealthConnectBackground,
                        ),
                  child: const Text('Разрешить фоновое чтение шагов'),
                ),
            ],
          ),
        );
      },
    ),
  );
}
