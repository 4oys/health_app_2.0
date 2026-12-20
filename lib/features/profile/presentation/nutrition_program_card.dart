import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../health/domain/calculations.dart';
import '../../health/domain/models.dart';
import 'nutrition_targets_dialog.dart';

class NutritionProgramCard extends StatelessWidget {
  const NutritionProgramCard({
    super.key,
    required this.user,
    required this.onTargetsChanged,
  });

  final UserProfile user;
  final Future<bool> Function(int?, MacroTargets?) onTargetsChanged;

  void _showCalculation(BuildContext context, NutritionTargets targets) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Как рассчитана цель'),
        content: Text(
          user.age < 18 || targets.restingEnergy <= 0
              ? 'Уточните данные профиля для персонального расчёта.'
              : 'Расход в покое по Миффлину — Сан Жеору: '
                    '${targets.restingEnergy.round()} ккал.\n'
                    'Коэффициент активности: ${targets.activityFactor}.\n'
                    'Поправка по цели: ${targets.adjustment} ккал.\n'
                    'Итоговая цель: ${targets.calories} ккал в день.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    final targets = HealthCalculations.nutritionTargets(user);
    final numbers = MaterialLocalizations.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: colors.pale,
                foregroundColor: colors.green,
                child: const Icon(Icons.flag_outlined),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Моя программа', style: theme.titleMedium),
                    Text(
                      user.goal.title,
                      style: TextStyle(color: colors.muted),
                    ),
                  ],
                ),
              ),
              if (user.manualCalorieTarget == null)
                IconButton(
                  tooltip: 'Как рассчитана цель',
                  onPressed: () => _showCalculation(context, targets),
                  icon: const Icon(Icons.info_outline),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.pale,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Дневная цель', style: theme.labelMedium),
                const SizedBox(height: 3),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(
                      numbers.formatDecimal(targets.calories),
                      style: theme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text('ккал'),
                  ],
                ),
                if (user.manualCalorieTarget != null)
                  Text('Калории заданы вручную', style: theme.bodySmall),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            spacing: 6,
            children: [
              for (final (nutrient, amount) in [
                (NutrientStyle.protein, targets.protein),
                (NutrientStyle.fat, targets.fat),
                (NutrientStyle.carbs, targets.carbs),
              ])
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: nutrient.background(context),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children: [
                        Text(
                          nutrient.label,
                          textAlign: TextAlign.center,
                          style: theme.labelSmall?.copyWith(
                            color: nutrient.foreground(context),
                          ),
                        ),
                        Text(
                          '${numbers.formatDecimal(amount)} г',
                          textAlign: TextAlign.center,
                          style: theme.titleSmall?.copyWith(
                            color: nutrient.foreground(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (user.manualMacroTargets != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('БЖУ заданы вручную', style: theme.bodySmall),
            ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) =>
                  NutritionTargetsDialog(user: user, onSave: onTargetsChanged),
            ),
            icon: const Icon(Icons.tune),
            label: const Text('Настроить КБЖУ'),
          ),
        ],
      ),
    );
  }
}
