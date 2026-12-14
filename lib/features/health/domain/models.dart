enum Goal { lose, maintain, gain }

extension GoalTitle on Goal {
  String get title => switch (this) {
    Goal.lose => 'Снизить вес',
    Goal.maintain => 'Баланс / вес',
    Goal.gain => 'Набрать мышцы',
  };
}

typedef MacroTargets = ({int protein, int fat, int carbs});

class UserProfile {
  const UserProfile({
    this.name = 'Александр',
    this.email = '',
    this.age = 20,
    this.sex = 'Мужской',
    this.heightCm = 175,
    this.weightKg = 72,
    this.targetKg = 75,
    this.goal = Goal.lose,
    this.calorieTarget = 2200,
    this.manualCalorieTarget,
    this.manualMacroTargets,
    this.activityLevel = 'Умеренная',
  });
  final String name;
  final String email;
  final int age;
  final String sex;
  final double heightCm;
  final double weightKg;
  final double targetKg;
  final Goal goal;
  final int calorieTarget;
  final int? manualCalorieTarget;
  final MacroTargets? manualMacroTargets;
  final String activityLevel;

  UserProfile copyWith({
    String? name,
    String? email,
    int? age,
    String? sex,
    double? heightCm,
    double? weightKg,
    double? targetKg,
    Goal? goal,
    int? calorieTarget,
    int? manualCalorieTarget,
    bool resetCalorieTarget = false,
    MacroTargets? manualMacroTargets,
    bool resetMacroTargets = false,
    String? activityLevel,
  }) => UserProfile(
    name: name ?? this.name,
    email: email ?? this.email,
    age: age ?? this.age,
    sex: sex ?? this.sex,
    heightCm: heightCm ?? this.heightCm,
    weightKg: weightKg ?? this.weightKg,
    targetKg: targetKg ?? this.targetKg,
    goal: goal ?? this.goal,
    calorieTarget: calorieTarget ?? this.calorieTarget,
    manualCalorieTarget: resetCalorieTarget
        ? null
        : manualCalorieTarget ?? this.manualCalorieTarget,
    manualMacroTargets: resetMacroTargets
        ? null
        : manualMacroTargets ?? this.manualMacroTargets,
    activityLevel: activityLevel ?? this.activityLevel,
  );
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.kcal,
    required this.protein,
    required this.fat,
    required this.carbs,
    this.barcode = '',
    this.brand = '',
  });
  final int id;
  final String name;
  final double kcal;
  final double protein;
  final double fat;
  final double carbs;
  final String barcode;
  final String brand;
}

double? parsePortionGrams(String text) {
  final grams = double.tryParse(text.trim().replaceAll(',', '.'));
  return grams != null && grams.isFinite && grams > 0 && grams <= 100000
      ? grams
      : null;
}

class FoodEntry {
  const FoodEntry({
    required this.id,
    required this.product,
    required this.meal,
    required this.grams,
    required this.date,
  });
  final int id;
  final Product product;
  final String meal;
  final double grams;
  final DateTime date;
  FoodEntry withGrams(double value) =>
      FoodEntry(id: id, product: product, meal: meal, grams: value, date: date);
  double get kcal => product.kcal * grams / 100;
  double get protein => product.protein * grams / 100;
  double get fat => product.fat * grams / 100;
  double get carbs => product.carbs * grams / 100;
}

class WeightRecord {
  const WeightRecord(this.date, this.kg);
  final DateTime date;
  final double kg;
}

class ActivityRecord {
  const ActivityRecord({
    required this.date,
    required this.steps,
    required this.heartRate,
    required this.sleepMinutes,
    this.burnedCalories = 0,
    this.deepMinutes = 0,
    this.lightMinutes = 0,
    this.remMinutes = 0,
  });
  final DateTime date;
  final int steps;
  final int heartRate;
  final int sleepMinutes;
  final int burnedCalories;
  final int deepMinutes;
  final int lightMinutes;
  final int remMinutes;
}

const defaultMeals = ['Завтрак', 'Обед', 'Ужин', 'Перекус'];

class MealTemplate {
  const MealTemplate({
    required this.id,
    required this.name,
    required this.meals,
    required this.days,
  });

  final String id;
  final String name;
  final List<String> meals;
  final Set<int> days;

  MealTemplate withoutDays(Set<int> assigned) => MealTemplate(
    id: id,
    name: name,
    meals: meals,
    days: days.difference(assigned),
  );
}

class MealTemplates {
  const MealTemplates({this.custom = const []});

  final List<MealTemplate> custom;

  List<String> forDate(DateTime date) {
    for (final template in custom) {
      if (template.days.contains(date.weekday)) return template.meals;
    }
    return defaultMeals;
  }

  MealTemplates assign(MealTemplate updated) => MealTemplates(
    custom: [
      for (final template in custom)
        template.id == updated.id
            ? updated
            : template.withoutDays(updated.days),
      if (!custom.any((template) => template.id == updated.id)) updated,
    ],
  );

  MealTemplates remove(String id) => MealTemplates(
    custom: [
      for (final template in custom)
        if (template.id != id) template,
    ],
  );
}
