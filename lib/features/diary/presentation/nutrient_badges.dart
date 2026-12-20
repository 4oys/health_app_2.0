import 'package:flutter/material.dart';

import '../../../core/theme.dart';

String formatGrams(double value) => value
    .toStringAsFixed(1)
    .replaceFirst(RegExp(r'\.0$'), '')
    .replaceFirst('.', ',');

class NutrientBadges extends StatelessWidget {
  const NutrientBadges({
    super.key,
    required this.protein,
    required this.fat,
    required this.carbs,
    this.singleLine = false,
  });

  final double protein;
  final double fat;
  final double carbs;
  final bool singleLine;

  @override
  Widget build(BuildContext context) {
    final badges = [
      for (final (nutrient, amount) in [
        (NutrientStyle.protein, protein),
        (NutrientStyle.fat, fat),
        (NutrientStyle.carbs, carbs),
      ])
        DecoratedBox(
          decoration: BoxDecoration(
            color: nutrient.background(context),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Text(
              '${nutrient.label} ${formatGrams(amount)} г',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: nutrient.foreground(context)),
            ),
          ),
        ),
    ];
    if (singleLine) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: badges,
        ),
      );
    }
    return Wrap(spacing: 6, runSpacing: 4, children: badges);
  }
}
