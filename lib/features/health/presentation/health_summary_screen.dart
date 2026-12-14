import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../data/device_services.dart';
import '../domain/calculations.dart';
import '../domain/models.dart';

class HealthSummaryScreen extends StatefulWidget {
  const HealthSummaryScreen({
    super.key,
    required this.date,
    required this.user,
    required this.weights,
    required this.entries,
    required this.waterForDay,
    required this.waterGoalMl,
  });

  final DateTime date;
  final UserProfile user;
  final List<WeightRecord> weights;
  final List<FoodEntry> entries;
  final int Function(DateTime) waterForDay;
  final int waterGoalMl;

  @override
  State<HealthSummaryScreen> createState() => _HealthSummaryScreenState();
}

class _HealthSummaryScreenState extends State<HealthSummaryScreen> {
  late DateTime _date = DateUtils.dateOnly(widget.date);
  late Future<DailyDeviceHealth> _activity = _readDetails(_date);
  bool _requestingAccess = false;

  Future<DailyDeviceHealth> _readDetails(DateTime day) =>
      DeviceServices.readHealth(day, includeDetails: true);

  Future<void> _allowDetails() async {
    setState(() => _requestingAccess = true);
    try {
      await DeviceServices.connectSamsungCalories();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось запросить доступ в Samsung Health.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _requestingAccess = false;
          _activity = _readDetails(_date);
        });
      }
    }
  }

  void _selectDate(DateTime day) {
    if (DateUtils.isSameDay(day, _date)) return;
    setState(() {
      _date = day;
      _activity = _readDetails(day);
    });
  }

  Future<void> _pickDate(DateTime today) async {
    final day = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1900),
      lastDate: today,
    );
    if (mounted && day != null) _selectDate(day);
  }

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final isToday = DateUtils.isSameDay(_date, today);
    final dateLabel = MaterialLocalizations.of(context).formatFullDate(_date);
    final targets = HealthCalculations.nutritionTargets(widget.user);
    final entries = widget.entries.where(
      (entry) => DateUtils.isSameDay(entry.date, _date),
    );
    final calories = entries.fold(0.0, (total, entry) => total + entry.kcal);
    final weight = widget.weights
        .where((record) => DateUtils.isSameDay(record.date, _date))
        .lastOrNull
        ?.kg;
    final bmi = weight == null
        ? null
        : HealthCalculations.bmi(weight, widget.user.heightCm);
    return Scaffold(
      appBar: AppBar(title: const Text('Сводка здоровья')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          AppCard(
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Предыдущий день',
                  onPressed: () =>
                      _selectDate(DateUtils.addDaysToDate(_date, -1)),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => _pickDate(today),
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(
                      isToday ? 'Сегодня\n$dateLabel' : dateLabel,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Следующий день',
                  onPressed: _date.isBefore(today)
                      ? () => _selectDate(DateUtils.addDaysToDate(_date, 1))
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FutureBuilder<DailyDeviceHealth>(
            future: _activity,
            builder: (context, snapshot) {
              final ready = snapshot.connectionState == ConnectionState.done;
              final data = ready ? snapshot.data : null;
              final stages = data?.sleepStages ?? const <String, int>{};
              const labels = {
                'LIGHT': 'Лёгкий сон',
                'DEEP': 'Глубокий сон',
                'REM': 'Быстрый сон',
                'AWAKE': 'Бодрствование',
              };
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SummaryCard(
                    icon: Icons.directions_walk_outlined,
                    title: 'Активность',
                    children: [
                      if (!ready) const LinearProgressIndicator(),
                      if (snapshot.hasError || data?.readFailed == true)
                        const Text(
                          'Не удалось загрузить часть данных активности.',
                        ),
                      _Metric('Шаги', _withUnit(data?.steps, 'шагов')),
                      _Metric(
                        'Потрачено',
                        _withUnit(data?.burnedCalories, 'ккал'),
                      ),
                      _Metric('Пульс', _withUnit(data?.heartRate, 'уд/мин')),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _SummaryCard(
                    icon: Icons.bedtime_outlined,
                    title: 'Фазы сна',
                    children: [
                      if (!ready)
                        const Text('Загрузка…')
                      else if (snapshot.hasError ||
                          data?.detailsReadFailed == true)
                        const Text(
                          'Не удалось загрузить данные Samsung Health.',
                        )
                      else if (stages.isEmpty)
                        const Text('Нет данных за день')
                      else
                        for (final stage in labels.entries)
                          if (stages.containsKey(stage.key))
                            _Metric(stage.value, '${stages[stage.key]} мин'),
                      if (data?.detailsPermissionRequired == true)
                        TextButton(
                          onPressed: _requestingAccess ? null : _allowDetails,
                          child: const Text('Разрешить доступ к пульсу и сну'),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          _SummaryCard(
            icon: Icons.restaurant_outlined,
            title: 'Питание и вода',
            children: [
              _Metric(
                'Калории',
                '${calories.round()} / ${targets.calories} ккал',
              ),
              _Metric(
                'Белки',
                '${HealthCalculations.totalProtein(entries).round()} / ${targets.protein} г',
                color: NutrientStyle.protein.foreground(context),
              ),
              _Metric(
                'Жиры',
                '${HealthCalculations.totalFat(entries).round()} / ${targets.fat} г',
                color: NutrientStyle.fat.foreground(context),
              ),
              _Metric(
                'Углеводы',
                '${HealthCalculations.totalCarbs(entries).round()} / ${targets.carbs} г',
                color: NutrientStyle.carbs.foreground(context),
              ),
              _Metric(
                'Вода',
                '${widget.waterForDay(_date)} / ${widget.waterGoalMl} мл',
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SummaryCard(
            icon: Icons.monitor_weight_outlined,
            title: 'Вес и ИМТ',
            children: [
              _Metric(
                'Запись веса',
                weight == null
                    ? 'Нет взвешивания'
                    : '${weight.toStringAsFixed(1)} кг',
              ),
              _Metric(
                'Целевой вес',
                '${widget.user.targetKg.toStringAsFixed(1)} кг',
              ),
              if (bmi != null)
                _Metric(
                  'ИМТ',
                  '${bmi.toStringAsFixed(1)} · ${HealthCalculations.bmiStatus(bmi)}',
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _withUnit(int? value, String unit) =>
      value == null ? '—' : '$value $unit';
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.icon,
    required this.title,
    required this.children,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ],
          ),
          const Divider(height: 24),
          ...children,
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, {this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(label, style: theme.bodyMedium?.copyWith(color: color)),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerEnd,
              child: Text(value, maxLines: 1, style: theme.titleSmall),
            ),
          ),
        ],
      ),
    );
  }
}
