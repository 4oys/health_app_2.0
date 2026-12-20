import 'package:flutter_test/flutter_test.dart';
import 'package:health_app_ui/features/diary/data/food_catalog.dart';
import 'package:health_app_ui/features/health/domain/calculations.dart';
import 'package:health_app_ui/features/health/domain/models.dart';

void main() {
  test('BMI formula and category boundaries', () {
    expect(HealthCalculations.bmi(72, 180), closeTo(22.22, 0.01));
    for (final (value, label) in [
      (18.49, 'Недостаточный вес'),
      (18.5, 'Нормальный вес'),
      (24.99, 'Нормальный вес'),
      (25.0, 'Избыточный вес'),
      (29.99, 'Избыточный вес'),
      (30.0, 'Ожирение'),
    ]) {
      expect(HealthCalculations.bmiStatus(value), label, reason: 'ИМТ $value');
    }
  });

  test('calorie goals use the profile activity, goal and manual override', () {
    const profile = UserProfile(
      weightKg: 80,
      heightCm: 180,
      age: 30,
      sex: 'Мужской',
      goal: Goal.maintain,
      activityLevel: 'Минимальная',
    );
    expect(HealthCalculations.nutritionTargets(profile).calories, 2136);
    expect(
      HealthCalculations.nutritionTargets(profile.copyWith(goal: Goal.lose))
          .calories,
      1836,
    );
    expect(
      HealthCalculations.nutritionTargets(profile.copyWith(goal: Goal.gain))
          .calories,
      2336,
    );
    expect(
      HealthCalculations.nutritionTargets(
        profile.copyWith(manualCalorieTarget: 2000),
      ).calories,
      2000,
    );
  });

  test(
    'catalog accepts zero nutrients and rejects missing or negative values',
    () {
      Map<String, Object> product(Map<String, Object> nutrients) => {
        'code': '3017620422003',
        'product_name': 'Test product',
        'nutriments': nutrients,
      };
      final nutrients = <String, Object>{
        'energy-kcal_100g': 100,
        'proteins_100g': 3,
        'fat_100g': 0,
        'carbohydrates_100g': 22,
      };
      expect(FoodCatalog.parseProduct(product(nutrients))?.fat, 0);
      expect(
        FoodCatalog.parseProduct(product({...nutrients, 'fat_100g': -1})),
        isNull,
      );
      expect(
        FoodCatalog.parseProduct(product({...nutrients}..remove('fat_100g'))),
        isNull,
      );
    },
  );
}
