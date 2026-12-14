import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../data/device_services.dart';
import '../domain/calculations.dart';
import '../domain/models.dart';

Future<void> shareHealthReport({
  required DateTimeRange range,
  required List<FoodEntry> entries,
  required List<WeightRecord> weights,
  required int Function(DateTime) waterForDay,
  required NutritionTargets targets,
  required int waterGoalMl,
}) async {
  final font = pw.Font.ttf(await rootBundle.load('assets/NotoSans.ttf'));
  final document = pw.Document(theme: pw.ThemeData.withFont(base: font));
  final entriesByDay = <DateTime, List<FoodEntry>>{};
  for (final entry in entries) {
    (entriesByDay[DateUtils.dateOnly(entry.date)] ??= []).add(entry);
  }
  final weightsByDay = {
    for (final weight in weights) DateUtils.dateOnly(weight.date): weight.kg,
  };

  final activityEnabled = await DeviceServices.activitySourcesEnabled();
  final rows = <List<String>>[];
  final logged = <FoodEntry>[];
  var loggedDays = 0;
  for (
    var day = DateUtils.dateOnly(range.start);
    !day.isAfter(range.end);
    day = DateUtils.addDaysToDate(day, 1)
  ) {
    final meals = entriesByDay[day] ?? const <FoodEntry>[];
    if (meals.isNotEmpty) {
      loggedDays++;
      logged.addAll(meals);
    }
    final weight = weightsByDay[day];
    final water = waterForDay(day);
    var activity = const DailyDeviceHealth();
    if (activityEnabled) {
      try {
        activity = await DeviceServices.readHealth(day);
      } on PlatformException {
        // Keep the locally recorded data in the report.
      }
    }
    rows.add([
      _date(day),
      if (meals.isEmpty) '—' else _calories(meals).round().toString(),
      if (meals.isEmpty) '—' else _macros(meals),
      if (water == 0) '—' else water.toString(),
      weight?.toStringAsFixed(1) ?? '—',
      activity.steps?.toString() ?? '—',
      activity.burnedCalories?.toString() ?? '—',
    ]);
  }

  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('${context.pageNumber} / ${context.pagesCount}'),
      ),
      build: (context) => [
        pw.Text(
          'ANVIA · Сводка здоровья',
          style: const pw.TextStyle(fontSize: 22),
        ),
        pw.SizedBox(height: 8),
        pw.Text('${_date(range.start)} – ${_date(range.end)}'),
        pw.Text('Дневник питания заполнен: $loggedDays из ${rows.length} дней'),
        if (loggedDays > 0) ...[
          pw.Text(
            'Среднее за дни с записями: ${(_calories(logged) / loggedDays).round()} ккал',
          ),
          pw.Text('Средние Б / Ж / У: ${_macros(logged, days: loggedDays)} г'),
        ],
        pw.Text(
          'Текущие цели: ${targets.calories} ккал, Б / Ж / У '
          '${targets.protein} / ${targets.fat} / ${targets.carbs} г, вода $waterGoalMl мл',
        ),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: const [
            'Дата',
            'Съедено, ккал',
            'Б / Ж / У, г',
            'Вода, мл',
            'Вес, кг',
            'Шаги',
            'Потрачено, ккал',
          ],
          data: rows,
          headerStyle: const pw.TextStyle(fontSize: 9),
          cellStyle: const pw.TextStyle(fontSize: 9),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
        ),
        pw.SizedBox(height: 8),
        pw.Text(
          '— нет записи или показатель недоступен. Цели приведены на дату формирования отчёта.',
        ),
      ],
    ),
  );
  final from = range.start.toIso8601String().split('T').first;
  final to = range.end.toIso8601String().split('T').first;
  await Printing.sharePdf(
    bytes: await document.save(),
    filename: 'ANVIA_${from}_$to.pdf',
  );
}

double _calories(Iterable<FoodEntry> entries) =>
    entries.fold(0.0, (total, entry) => total + entry.kcal);

String _macros(Iterable<FoodEntry> entries, {int days = 1}) =>
    '${(HealthCalculations.totalProtein(entries) / days).round()} / '
    '${(HealthCalculations.totalFat(entries) / days).round()} / '
    '${(HealthCalculations.totalCarbs(entries) / days).round()}';

String _date(DateTime day) =>
    '${day.day.toString().padLeft(2, '0')}.'
    '${day.month.toString().padLeft(2, '0')}.${day.year}';
