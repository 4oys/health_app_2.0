import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/theme.dart';
import 'features/dashboard/presentation/dashboard_screen.dart';
import 'features/diary/presentation/diary_screen.dart';
import 'features/diary/presentation/meal_template_screen.dart';
import 'features/health/data/backup_api.dart';
import 'features/health/data/diary_sync.dart';
import 'features/health/data/local_backup.dart';
import 'features/health/data/local_health_store.dart';
import 'features/health/data/device_services.dart';
import 'features/health/domain/calculations.dart';
import 'features/health/domain/models.dart';
import 'features/health/presentation/analytics_screen.dart';
import 'features/profile/presentation/nutrition_targets_dialog.dart';
import 'features/profile/presentation/profile_settings_screen.dart';

void main() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  binding.deferFirstFrame();
  runApp(HealthUiApp(onReady: binding.allowFirstFrame));
}

class HealthUiApp extends StatefulWidget {
  const HealthUiApp({super.key, this.onReady});

  final VoidCallback? onReady;
  @override
  State<HealthUiApp> createState() => _HealthUiAppState();
}

class _HealthUiAppState extends State<HealthUiApp> {
  int step = -1;
  ThemeMode themeMode = ThemeMode.dark;
  LocalHealthStore? store;
  LocalHealthStore? _deviceStore;
  int _profileGeneration = 0;
  bool busy = false;
  AccountSession? _session;
  String? _accountEmail;
  final entries = <FoodEntry>[];
  final water = <String, WaterIntake>{};
  int waterGoalMl = LocalHealthStore.defaultWaterGoalMl;
  int stepGoal = LocalHealthStore.defaultStepGoal;
  MealTemplates templates = const MealTemplates();

  @override
  void initState() {
    super.initState();
    unawaited(load().whenComplete(() => widget.onReady?.call()));
  }

  Future<void> load() async {
    try {
      final device = _deviceStore ??= await LocalHealthStore.open();
      final selected = await device.loadSelectedDiary();
      final savedTheme = await device.loadThemeMode();
      final loadedMode = savedTheme == 'light'
          ? ThemeMode.light
          : ThemeMode.dark;
      await DeviceServices.setLaunchDarkMode(loadedMode == ThemeMode.dark);
      if (selected == '' && BackupApi.endpoint != null) {
        if (!mounted) return;
        setState(() {
          store = null;
          themeMode = loadedMode;
          step = 0;
        });
        return;
      }
      final local = selected == null || selected.isEmpty
          ? device
          : await LocalHealthStore.open(selected);
      final saved = await local.loadProfile();
      final accountEmail = await local.loadAccountEmail();
      final token = saved.active && accountEmail != null && _session == null
          ? await DeviceServices.loadAccountToken()
          : null;
      final savedEntries = await local.loadEntries();
      final savedWater = await local.loadWater();
      final savedWaterGoal = await local.loadWaterGoal();
      final savedStepGoal = await local.loadStepGoal();
      final savedTemplates = await local.loadTemplates();
      if (!mounted) return;
      setState(() {
        store = local;
        profile = saved.profile ?? const UserProfile();
        themeMode = loadedMode;
        entries
          ..clear()
          ..addAll(savedEntries);
        water
          ..clear()
          ..addAll(savedWater);
        waterGoalMl = savedWaterGoal;
        stepGoal = savedStepGoal;
        templates = savedTemplates;
        _accountEmail = accountEmail;
        if (token != null && accountEmail != null) {
          _session = (email: accountEmail, token: token);
        }
        step =
            saved.active && (accountEmail != null || BackupApi.endpoint == null)
            ? 4
            : 0;
      });
    } catch (error) {
      debugPrint('Не удалось открыть хранилище ANVIA: $error');
      if (mounted) setState(() => step = -2);
    }
  }

  Future<void> openProfile(UserProfile user) async {
    if (busy) return;
    busy = true;
    try {
      await store!.saveProfile(user);
      await load();
    } catch (error) {
      debugPrint('Не удалось сохранить профиль: $error');
      if (mounted) setState(() => step = -2);
    } finally {
      busy = false;
    }
  }

  Future<void> _reloadRestoredProfile() async {
    if (!mounted) return;
    setState(() {
      _profileGeneration++;
      step = -1;
    });
    await load();
  }

  Future<void> _authenticate(
    String name,
    String email,
    String password, {
    required bool register,
  }) async {
    final device = _deviceStore!;
    final normalized = email.trim().toLowerCase();
    final session = await const BackupApi().authenticate(
      normalized,
      password,
      register: register,
    );
    final legacyOwner = await device.loadAccountEmail();
    final useLegacy =
        legacyOwner == session.email || (legacyOwner == null && register);
    final databaseName = useLegacy
        ? LocalHealthStore.defaultDatabaseName
        : LocalHealthStore.accountDatabaseName(session.email);
    final local = useLegacy
        ? device
        : await LocalHealthStore.open(databaseName);
    var saved = await local.loadProfile();
    if (saved.profile == null && !register) {
      final snapshot = await const BackupApi().restore(session);
      if (snapshot != null) {
        await local.restoreBackup(
          snapshot,
          accountEmail: session.email,
          markSynced: true,
        );
        saved = await local.loadProfile();
      }
    }
    await local.bindAccount(session.email);
    if (!mounted) return;
    await DeviceServices.saveAccountToken(session.token);
    await device.selectDiary(databaseName);
    if (!mounted) return;
    store = local;
    _session = session;
    _accountEmail = session.email;
    if (saved.profile != null) {
      await _reloadRestoredProfile();
    } else {
      setState(() {
        registrationProfile = const UserProfile().copyWith(
          name: name,
          email: session.email,
        );
        step = 3;
      });
    }
  }

  Future<void> _exitAccount() async {
    if (busy) return;
    final session = _session;
    await _deviceStore!.selectDiary('');
    _session = null;
    await DeviceServices.saveAccountToken(null);
    if (mounted) {
      setState(() {
        _accountEmail = null;
        registrationProfile = null;
        profile = const UserProfile();
        entries.clear();
        water.clear();
        waterGoalMl = LocalHealthStore.defaultWaterGoalMl;
        stepGoal = LocalHealthStore.defaultStepGoal;
        templates = const MealTemplates();
        store = null;
        step = 0;
      });
    }
    if (session != null) {
      try {
        await const BackupApi().signOut(session);
      } catch (_) {
        // The local session is closed even when the server is unreachable.
      }
    }
  }

  UserProfile profile = const UserProfile();
  UserProfile? registrationProfile;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'ANVIA',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    darkTheme: buildTheme(Brightness.dark),
    themeMode: themeMode,
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    home: switch (step) {
      -1 => const Scaffold(body: Center(child: CircularProgressIndicator())),
      -2 => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Не удалось открыть локальные данные.'),
              TextButton(
                onPressed: () {
                  setState(() => step = -1);
                  load();
                },
                child: const Text('Повторить'),
              ),
            ],
          ),
        ),
      ),
      0 => WelcomeScreen(
        onStart: () => setState(() => step = 2),
        onSignIn: () => setState(() => step = 1),
      ),
      1 => AccountScreen(
        key: const ValueKey('sign-in'),
        isRegistration: false,
        onBack: () => setState(() => step = 0),
        onSwitch: () => setState(() => step = 2),
        onContinue: (name, email, password) =>
            _authenticate(name, email, password, register: false),
      ),
      2 => AccountScreen(
        key: const ValueKey('sign-up'),
        isRegistration: true,
        onBack: () => setState(() => step = 0),
        onSwitch: () => setState(() => step = 1),
        onContinue: (name, email, password) =>
            _authenticate(name, email, password, register: true),
      ),
      3 => SetupScreen(
        user: registrationProfile ?? profile,
        onBack: _exitAccount,
        onContinue: openProfile,
      ),
      _ => AppShell(
        key: ValueKey(_profileGeneration),
        accountEmail: _accountEmail,
        session: _session,
        onCloudChanged: load,
        onThemeSaved: _deviceStore!.saveThemeMode,
        user: profile,
        store: store!,
        entries: entries,
        water: water,
        waterGoalMl: waterGoalMl,
        stepGoal: stepGoal,
        onStepGoalChanged: (value) => setState(() => stepGoal = value),
        themeMode: themeMode,
        onThemeChanged: (value) => setState(() => themeMode = value),
        onWaterGoalChanged: (value) => setState(() => waterGoalMl = value),
        templates: templates,
        onTemplatesChanged: (value) => setState(() => templates = value),
        onProfileChanged: (value) => setState(() => profile = value),
        onExit: _exitAccount,
      ),
    },
  );
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.onStart,
    required this.onSignIn,
  });
  final VoidCallback onStart;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            const Spacer(),
            Image.asset('assets/logo.png', width: 88, height: 88),
            const SizedBox(height: 24),
            Text('ANVIA', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 8),
            Text(
              'Твой путь к здоровью',
              style: TextStyle(color: context.colors.muted, fontSize: 16),
            ),
            const Spacer(),
            PrimaryButton(text: 'Начать', onPressed: onStart),
            TextButton(
              onPressed: onSignIn,
              child: const Text('У меня уже есть аккаунт'),
            ),
          ],
        ),
      ),
    ),
  );
}

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.isRegistration,
    required this.onBack,
    required this.onSwitch,
    required this.onContinue,
  });
  final bool isRegistration;
  final VoidCallback onBack;
  final VoidCallback onSwitch;
  final Future<void> Function(String name, String email, String password)
  onContinue;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  bool visible = false;

  bool _submitting = false;

  Future<void> _submit() async {
    if (_submitting || !formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    try {
      await widget.onContinue(
        name.text.trim(),
        email.text.trim(),
        password.text,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is BackupException
                  ? error.message
                  : 'Не удалось войти. Проверьте подключение к серверу.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: BackButton(onPressed: _submitting ? null : widget.onBack),
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
        children: [
          Text(
            'ANVIA',
            style: TextStyle(
              color: context.colors.green,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            widget.isRegistration ? 'Создать аккаунт' : 'Войти',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          const SizedBox(height: 24),
          AppCard(
            child: Form(
              key: formKey,
              child: Column(
                children: [
                  if (widget.isRegistration) ...[
                    TextFormField(
                      controller: name,
                      decoration: const InputDecoration(labelText: 'Ваше имя'),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Введите имя'
                          : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: email,
                    enabled: !_submitting,
                    validator: (value) =>
                        value != null && value.trim().contains('@')
                        ? null
                        : 'Введите электронную почту',
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Электронная почта',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: password,
                    enabled: !_submitting,
                    validator: (value) => (value?.length ?? 0) >= 12
                        ? null
                        : 'Минимум 12 символов',
                    obscureText: !visible,
                    decoration: InputDecoration(
                      labelText: 'Пароль',
                      suffixIcon: IconButton(
                        tooltip: visible ? 'Скрыть пароль' : 'Показать пароль',
                        onPressed: () => setState(() => visible = !visible),
                        icon: Icon(
                          visible
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (_submitting)
                    const LinearProgressIndicator()
                  else
                    PrimaryButton(
                      text: widget.isRegistration ? 'Создать аккаунт' : 'Войти',
                      onPressed: _submit,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: _submitting ? null : widget.onSwitch,
            child: Text(
              widget.isRegistration
                  ? 'Уже есть аккаунт? Войти'
                  : 'Нет аккаунта? Создать',
            ),
          ),
        ],
      ),
    ),
  );
}

class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.user,
    this.editing = false,
    this.accountEmail,
    required this.onBack,
    required this.onContinue,
  });
  final UserProfile user;
  final bool editing;
  final String? accountEmail;
  final VoidCallback onBack;
  final ValueChanged<UserProfile> onContinue;
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

String _activityKey(String value) => switch (value) {
  'Минимальный' => 'Минимальная',
  'Лёгкий' => 'Лёгкая',
  'Умеренный' => 'Умеренная',
  'Высокий' => 'Высокая',
  'Очень высокий' => 'Очень высокая',
  _ => value,
};

class _SetupScreenState extends State<SetupScreen> {
  final formKey = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.user.name);
  late final email = TextEditingController(
    text: widget.accountEmail ?? widget.user.email,
  );
  late final age = TextEditingController(
    text: widget.editing ? widget.user.age.toString() : '',
  );
  late final height = TextEditingController(
    text: widget.editing ? widget.user.heightCm.toStringAsFixed(0) : '',
  );
  late final weight = TextEditingController(
    text: widget.editing ? widget.user.weightKg.toStringAsFixed(1) : '',
  );
  late final target = TextEditingController(
    text: widget.editing ? widget.user.targetKg.toStringAsFixed(1) : '',
  );
  late Goal? goal = widget.editing ? widget.user.goal : null;
  late String? sex = widget.editing ? widget.user.sex : null;
  late String? activityLevel = widget.editing
      ? widget.user.activityLevel
      : null;
  @override
  void dispose() {
    name.dispose();
    email.dispose();
    age.dispose();
    height.dispose();
    weight.dispose();
    target.dispose();
    super.dispose();
  }

  String? validNumber(String? value) {
    final number = double.tryParse((value ?? '').replaceAll(',', '.'));
    return number == null || !number.isFinite || number <= 0 || number > 300
        ? 'Введите корректное значение'
        : null;
  }

  double number(TextEditingController controller) =>
      double.parse(controller.text.replaceAll(',', '.'));
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(leading: BackButton(onPressed: widget.onBack)),
    body: SafeArea(
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
        children: [
          Text(
            widget.editing ? 'Редактировать профиль' : 'Настройка профиля',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          const SizedBox(height: 20),
          AppCard(
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.editing || widget.user.name.isEmpty) ...[
                    TextFormField(
                      controller: name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Имя'),
                      validator: (value) =>
                          (value ?? '').trim().isEmpty ? 'Введите имя' : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (widget.editing) ...[
                    TextFormField(
                      controller: email,
                      readOnly: widget.accountEmail != null,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Электронная почта',
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  DropdownButtonFormField<String>(
                    initialValue: sex,
                    style: Theme.of(context).textTheme.bodyLarge,
                    decoration: const InputDecoration(labelText: 'Пол'),
                    items: ['Мужской', 'Женский']
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text(value),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => setState(() => sex = value),
                    validator: (value) => value == null ? 'Выберите пол' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: age,
                    onTapOutside: (_) => FocusScope.of(context).unfocus(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Возраст, лет',
                    ),
                    validator: (value) {
                      final years = int.tryParse(value ?? '');
                      return years == null || years < 18 || years > 120
                          ? 'Укажите возраст от 18 до 120 лет'
                          : null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: height,
                    onTapOutside: (_) => FocusScope.of(context).unfocus(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Рост, см'),
                    validator: validNumber,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: weight,
                    onTapOutside: (_) => FocusScope.of(context).unfocus(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Текущий вес, кг',
                    ),
                    validator: validNumber,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: target,
                    onTapOutside: (_) => FocusScope.of(context).unfocus(),
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => FocusScope.of(context).unfocus(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Желаемый вес, кг',
                    ),
                    validator: validNumber,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Цель',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final option in Goal.values)
                        ChoiceChip(
                          label: Text(option.title),
                          selected: goal == option,
                          onSelected: (_) => setState(() => goal = option),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Уровень активности',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  for (final option in const [
                    (
                      'Минимальный',
                      'Сидячая работа, почти нет прогулок и тренировок.',
                    ),
                    (
                      'Лёгкий',
                      'Прогулки или лёгкие тренировки 1–2 раза в неделю.',
                    ),
                    (
                      'Умеренный',
                      'Тренировки или активные прогулки 3–4 раза в неделю.',
                    ),
                    ('Высокий', 'Интенсивные тренировки 5–6 раз в неделю.'),
                    (
                      'Очень высокий',
                      'Физическая работа или тяжёлые тренировки каждый день.',
                    ),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(() => activityLevel = option.$1),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Icon(
                                activityLevel != null &&
                                        _activityKey(activityLevel!) ==
                                            _activityKey(option.$1)
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                color: context.colors.green,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      option.$1,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      option.$2,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: context.colors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                  PrimaryButton(
                    text: widget.editing
                        ? 'Сохранить профиль'
                        : 'Открыть главную',
                    onPressed: () {
                      if (!formKey.currentState!.validate()) return;
                      final selectedGoal = goal;
                      final selectedActivity = activityLevel;
                      if (selectedGoal == null || selectedActivity == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              selectedGoal == null
                                  ? 'Выберите цель'
                                  : 'Выберите уровень активности',
                            ),
                          ),
                        );
                        return;
                      }
                      widget.onContinue(
                        widget.user.copyWith(
                          name: name.text.trim(),
                          email: email.text.trim(),
                          age: int.parse(age.text),
                          sex: sex!,
                          heightCm: number(height),
                          weightKg: number(weight),
                          targetKg: number(target),
                          goal: selectedGoal,
                          activityLevel: selectedActivity,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

const _catalog = <Product>[
  Product(
    id: 1,
    name: 'Овсяная каша',
    kcal: 112,
    protein: 3.6,
    fat: 4,
    carbs: 15.2,
  ),
  Product(
    id: 2,
    name: 'Куриная грудка',
    kcal: 165,
    protein: 31,
    fat: 3.6,
    carbs: 0,
  ),
];

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.onExit,
    required this.onCloudChanged,
    required this.onThemeSaved,
    required this.accountEmail,
    required this.session,
    required this.user,
    required this.store,
    required this.entries,
    required this.water,
    required this.waterGoalMl,
    required this.stepGoal,
    required this.onStepGoalChanged,
    required this.onWaterGoalChanged,
    required this.themeMode,
    required this.onThemeChanged,
    required this.templates,
    required this.onTemplatesChanged,
    required this.onProfileChanged,
  });
  final LocalHealthStore store;
  final List<FoodEntry> entries;
  final Map<String, WaterIntake> water;
  final int waterGoalMl;
  final int stepGoal;
  final ValueChanged<int> onStepGoalChanged;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<int> onWaterGoalChanged;
  final MealTemplates templates;
  final ValueChanged<MealTemplates> onTemplatesChanged;
  final ValueChanged<UserProfile> onProfileChanged;
  final Future<void> Function() onExit;
  final Future<void> Function(String) onThemeSaved;
  final Future<void> Function() onCloudChanged;
  final String? accountEmail;
  final AccountSession? session;
  final UserProfile user;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int tab = 0;
  final _pages = PageController();
  bool _settingsOpen = false;
  DateTime _today = DateUtils.dateOnly(DateTime.now());
  DateTime? _selectedDate;
  Timer? _midnightTimer;
  Timer? _syncTimer;
  Timer? _syncDebounce;
  bool _syncQueued = false;
  String? _syncNotice;
  late final AppLifecycleListener _lifecycle;
  List<WeightRecord> _weights = [];
  bool _activityEnabled = false;
  bool _activityConnected = false;
  DailyDeviceHealth _deviceHealth = const DailyDeviceHealth();
  bool _reminders = false;
  bool _changingDeviceSettings = false;
  int _healthRequest = 0;

  DateTime get date => _selectedDate ?? _today;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resume);
    _syncTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => _scheduleSync(),
    );
    _scheduleSync();
    _refreshToday();
    unawaited(_loadWeights());
    unawaited(_refreshDeviceData());
    unawaited(_loadReminders());
  }

  @override
  void dispose() {
    _pages.dispose();
    _midnightTimer?.cancel();
    _syncTimer?.cancel();
    _syncDebounce?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _refreshToday() {
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    if (!DateUtils.isSameDay(_today, today)) {
      setState(() {
        _today = today;
        if (DateUtils.isSameDay(_selectedDate, today)) _selectedDate = null;
        if (_selectedDate == null) {
          _deviceHealth = const DailyDeviceHealth();
        }
      });
      unawaited(_refreshDeviceData());
    }
    final midnight = DateTime(now.year, now.month, now.day + 1);
    _midnightTimer?.cancel();
    _midnightTimer = Timer(midnight.difference(now), _refreshToday);
  }

  void _selectDate(DateTime value) {
    setState(() {
      _selectedDate = DateUtils.isSameDay(value, _today) ? null : value;
      _deviceHealth = const DailyDeviceHealth();
    });
    unawaited(_refreshDeviceData());
  }

  void _resume() {
    _scheduleSync();
    _refreshToday();
    if (!_changingDeviceSettings) {
      unawaited(_refreshDeviceData());
      unawaited(_loadReminders());
    }
  }

  Future<void> _loadWeights() async {
    try {
      final weights = await widget.store.loadWeights();
      if (mounted) setState(() => _weights = weights);
    } catch (error) {
      debugPrint('Не удалось загрузить историю веса: $error');
    }
  }

  Future<void> _refreshDeviceData() async {
    final request = ++_healthRequest;
    final day = date;
    try {
      final enabled = await DeviceServices.activitySourcesEnabled();
      final samsungAvailable = await DeviceServices.samsungCaloriesAvailable();
      final healthConnect = await DeviceServices.healthConnectStatus();
      final available = samsungAvailable || healthConnect['available'] == true;
      final connected =
          enabled &&
          (healthConnect['connected'] == true ||
              (samsungAvailable &&
                  await DeviceServices.samsungActivityConnected()));
      final data = enabled && available
          ? await DeviceServices.readHealth(day)
          : const DailyDeviceHealth();
      if (!mounted || request != _healthRequest) return;
      setState(() {
        _activityEnabled = enabled;
        _activityConnected = connected;
        _deviceHealth = data;
      });
    } catch (error) {
      if (!mounted || request != _healthRequest) return;
      setState(() => _deviceHealth = const DailyDeviceHealth(readFailed: true));
      debugPrint('Samsung Health: $error');
    }
  }

  Future<void> _changeActivitySources(bool enabled) async {
    await DeviceServices.setActivitySourcesEnabled(enabled);
    await _refreshDeviceData();
  }

  Future<void> _loadReminders({bool? enable}) async {
    try {
      final enabled = await DeviceServices.remindersEnabled(enable: enable);
      if (!mounted) return;
      setState(() => _reminders = enabled);
      if (enable == true && !enabled) {
        _deviceMessage('Разрешите уведомления ANVIA в настройках устройства.');
      }
    } catch (error) {
      if (mounted && enable != null) {
        _deviceMessage('Не удалось настроить напоминания.');
      }
      debugPrint('Напоминания ANVIA: $error');
    }
  }

  void _deviceMessage(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _changeDeviceSetting(Future<void> Function() change) async {
    if (_changingDeviceSettings) return;
    setState(() => _changingDeviceSettings = true);
    try {
      await change();
    } finally {
      if (mounted) setState(() => _changingDeviceSettings = false);
    }
  }

  Future<bool> _recordWeight(WeightRecord record) => write(() async {
    if (DateUtils.isSameDay(record.date, DateTime.now())) {
      final updated = user.copyWith(weightKg: record.kg);
      await widget.store.saveProfile(updated, weightDate: record.date);
      if (mounted) widget.onProfileChanged(updated);
    } else {
      await widget.store.saveWeight(record);
    }
    await _loadWeights();
  });

  int _waterForDay(DateTime day) =>
      widget.water[LocalHealthStore.dayKey(day)]?.volumeMl ?? 0;

  List<FoodEntry> get entries => widget.entries;
  Future<void> pendingWrite = Future<void>.value();
  bool exiting = false;

  void _scheduleSync() {
    if (widget.session == null || BackupApi.endpoint == null || exiting) {
      return;
    }
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(seconds: 2), () {
      if (_syncQueued || !mounted || exiting) return;
      final session = widget.session;
      if (session == null) return;
      _syncQueued = true;
      pendingWrite = pendingWrite.then((_) async {
        try {
          if (!mounted || exiting) return;
          final changed = await DiarySync(widget.store).sync(session);
          if (!mounted) return;
          if (changed) {
            await widget.onCloudChanged();
            await _loadWeights();
          }
          _syncNotice = null;
        } catch (error) {
          if (mounted && error is BackupException) {
            final message = switch (error.status) {
              401 => 'Для синхронизации войдите в аккаунт снова.',
              409 => error.message,
              _ => null,
            };
            if (message != null && _syncNotice != message) {
              _syncNotice = message;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(message)));
            }
          }
        } finally {
          _syncQueued = false;
        }
      });
    });
  }

  Future<bool> write(Future<void> Function() action) {
    if (exiting) return Future.value(false);
    final operation = pendingWrite.then((_) async {
      try {
        await action();
        if (mounted) {
          setState(() {});
          _scheduleSync();
        }
        return true;
      } catch (error) {
        debugPrint('Не удалось сохранить изменения: $error');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Изменения не сохранены. Повторите действие.'),
            ),
          );
        }
        return false;
      }
    });
    pendingWrite = operation.then((_) {});
    return operation;
  }

  Future<bool> _saveNutritionTargets(int? calories, MacroTargets? macros) =>
      write(() async {
        final updated = user.copyWith(
          manualCalorieTarget: calories,
          resetCalorieTarget: calories == null,
          manualMacroTargets: macros,
          resetMacroTargets: macros == null,
        );
        await widget.store.saveProfile(updated);
        if (mounted) widget.onProfileChanged(updated);
      });

  Future<void> editProfile() async {
    final updated = await Navigator.of(context).push<UserProfile>(
      MaterialPageRoute(
        builder: (context) => SetupScreen(
          user: user,
          editing: true,
          accountEmail: widget.accountEmail,
          onBack: () => Navigator.pop(context),
          onContinue: (value) => Navigator.pop(context, value),
        ),
      ),
    );
    if (!mounted || updated == null) return;
    await write(() async {
      final changedWeight = updated.weightKg != user.weightKg;
      await widget.store.saveProfile(
        updated,
        weightDate: changedWeight ? DateTime.now() : null,
      );
      if (mounted) widget.onProfileChanged(updated);
      if (changedWeight) await _loadWeights();
    });
  }

  void editTemplates() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MealTemplateScreen(
          templates: widget.templates,
          onSave: (value) => write(() async {
            await widget.store.saveTemplates(value);
            if (mounted) widget.onTemplatesChanged(value);
          }),
        ),
      ),
    );
  }

  void changeWater({int? additionMl}) {
    final day = _selectedDate ?? DateTime.now();
    write(() async {
      widget.water[LocalHealthStore.dayKey(day)] = additionMl == null
          ? await widget.store.undoWater(day)
          : await widget.store.addWater(day, additionMl);
    });
  }

  Future<void> signOut() async {
    if (exiting) return;
    exiting = true;
    try {
      await pendingWrite;
      await widget.store.signOut();
      if (mounted) await widget.onExit();
    } catch (error) {
      exiting = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось выйти из профиля.')),
        );
      }
    }
  }

  UserProfile get user => widget.user;
  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !_settingsOpen,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _settingsOpen) setState(() => _settingsOpen = false);
    },
    child: Scaffold(
      appBar: AppBar(
        backgroundColor: context.colors.background,
        leading: _settingsOpen
            ? BackButton(onPressed: () => setState(() => _settingsOpen = false))
            : Padding(
                padding: const EdgeInsets.all(10),
                child: Image.asset('assets/logo.png'),
              ),
        titleSpacing: _settingsOpen ? null : 0,
        title: _settingsOpen
            ? const Text('Настройки')
            : Row(
                children: [
                  const Text(
                    'ANVIA',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 22,
                    child: VerticalDivider(
                      width: 1,
                      color: context.colors.cardOutline,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      ['Главная', 'Дневник', 'Аналитика', 'Профиль'][tab],
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
        actions: [
          if (!_settingsOpen && tab != 3)
            IconButton(
              tooltip: 'Выбрать дату',
              icon: Icon(
                Icons.calendar_today_outlined,
                color: context.colors.green,
              ),
              onPressed: () async {
                final selected = await showDatePicker(
                  context: context,
                  initialDate: date,
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now(),
                  locale: const Locale('ru'),
                );
                if (mounted && selected != null) _selectDate(selected);
              },
            ),
          if (!_settingsOpen && tab != 3)
            IconButton(
              tooltip: 'Профиль',
              icon: Icon(Icons.person_outline, color: context.colors.green),
              onPressed: () => _pages.jumpToPage(3),
            ),
          if (!_settingsOpen && tab == 3)
            IconButton(
              tooltip: 'Настройки',
              icon: Icon(Icons.settings_outlined, color: context.colors.green),
              onPressed: () => setState(() => _settingsOpen = true),
            ),
        ],
      ),
      body: IndexedStack(
        index: _settingsOpen ? 1 : 0,
        children: [
          PageView(
            controller: _pages,
            onPageChanged: (value) => setState(() => tab = value),
            children: [
              _KeptTab(
                child: DashboardScreen(
                  user: user,
                  entries: entries
                      .where((entry) => DateUtils.isSameDay(entry.date, date))
                      .toList(),
                  activity: _deviceHealth,
                  healthConnected: _activityConnected,
                  healthSyncEnabled: _activityEnabled,
                  date: date,
                  waterMl: _waterForDay(date),
                  lastWaterAdditionMl:
                      widget.water[LocalHealthStore.dayKey(date)]?.lastAddedMl,
                  waterGoalMl: widget.waterGoalMl,
                  stepGoal: widget.stepGoal,
                  onWaterGoalChanged: (goalMl) => write(() async {
                    await widget.store.saveWaterGoal(goalMl);
                    if (mounted) widget.onWaterGoalChanged(goalMl);
                  }),
                  onAddWater: (amountMl) => changeWater(additionMl: amountMl),
                  onUndoWater: changeWater,
                ),
              ),
              _KeptTab(
                child: DiaryScreen(
                  history: entries,
                  entries: entries
                      .where((entry) => DateUtils.isSameDay(entry.date, date))
                      .toList(),
                  catalog: _catalog,
                  date: date,
                  onDateSelected: _selectDate,
                  plannedMeals: widget.templates.forDate(date),
                  onAddEntries: (items) => write(() async {
                    await widget.store.addEntries(items);
                    entries.addAll(items);
                  }),
                  onDeleteMeal: (day, meal) => write(() async {
                    await widget.store.deleteMeal(day, meal);
                    entries.removeWhere(
                      (entry) =>
                          DateUtils.isSameDay(entry.date, day) &&
                          entry.meal == meal,
                    );
                  }),
                  onDeleteEntry: (entry) => write(() async {
                    await widget.store.deleteEntry(entry);
                    entries.removeWhere(
                      (item) =>
                          item.id == entry.id &&
                          DateUtils.isSameDay(item.date, entry.date),
                    );
                  }),
                  onEditPortion: (entry, grams) => write(() async {
                    final index = entries.indexWhere(
                      (item) =>
                          item.id == entry.id &&
                          DateUtils.isSameDay(item.date, entry.date),
                    );
                    if (index < 0) throw StateError('Запись порции не найдена');
                    await widget.store.updatePortion(entry, grams);
                    entries[index] = entries[index].withGrams(grams);
                  }),
                ),
              ),
              _KeptTab(
                child: AnalyticsScreen(
                  user: user,
                  weights: _weights,
                  entries: entries,
                  waterForDay: _waterForDay,
                  waterGoalMl: widget.waterGoalMl,
                  date: date,
                  onRecordWeight: _recordWeight,
                ),
              ),
              _KeptTab(
                child: ProfileScreen(
                  user: user,
                  onEdit: editProfile,
                  onNutritionTargetsChanged: _saveNutritionTargets,
                ),
              ),
            ],
          ),
          ProfileSettingsScreen(
            onExit: signOut,
            stepGoal: widget.stepGoal,
            onStepGoalChanged: (goal) => write(() async {
              await widget.store.saveStepGoal(goal);
              if (mounted) widget.onStepGoalChanged(goal);
            }),
            onTemplates: editTemplates,
            themeMode: widget.themeMode,
            onThemeChanged: (value) => write(() async {
              await widget.onThemeSaved(value.name);
              await DeviceServices.setLaunchDarkMode(value == ThemeMode.dark);
              if (mounted) widget.onThemeChanged(value);
            }),
            activityEnabled: _activityEnabled,
            onActivitySourcesChanged: _refreshDeviceData,
            onActivityChanged: _changingDeviceSettings
                ? null
                : (value) =>
                      _changeDeviceSetting(() => _changeActivitySources(value)),
            reminders: _reminders,
            onRemindersChanged: _changingDeviceSettings
                ? null
                : (value) =>
                      _changeDeviceSetting(() => _loadReminders(enable: value)),
          ),
        ],
      ),
      bottomNavigationBar: _settingsOpen
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.colors.cardOutline),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: NavigationBar(
                  height: 68,
                  backgroundColor: context.colors.field,
                  surfaceTintColor: Colors.transparent,
                  indicatorColor: context.colors.mint,
                  selectedIndex: tab,
                  onDestinationSelected: _pages.jumpToPage,
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.monitor_heart_outlined),
                      label: 'Главная',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.restaurant_outlined),
                      label: 'Дневник',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.analytics_outlined),
                      label: 'Аналитика',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.account_circle_outlined),
                      label: 'Профиль',
                    ),
                  ],
                ),
              ),
            ),
    ),
  );
}

class _KeptTab extends StatefulWidget {
  const _KeptTab({required this.child});

  final Widget child;

  @override
  State<_KeptTab> createState() => _KeptTabState();
}

class _KeptTabState extends State<_KeptTab>
    with AutomaticKeepAliveClientMixin<_KeptTab> {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    required this.user,
    required this.onEdit,
    required this.onNutritionTargetsChanged,
  });

  final UserProfile user;
  final VoidCallback onEdit;
  final Future<bool> Function(int?, MacroTargets?) onNutritionTargetsChanged;

  @override
  Widget build(BuildContext context) {
    final targets = HealthCalculations.nutritionTargets(user);
    final bmi = HealthCalculations.bmi(user.weightKg, user.heightCm);
    final remaining = (user.weightKg - user.targetKg).abs();
    final targetNote = remaining < 0.05
        ? 'Цель достигнута'
        : 'Осталось ${remaining.toStringAsFixed(1)} кг';
    final activityDescription = switch (_activityKey(user.activityLevel)) {
      'Минимальная' => 'Почти без тренировок',
      'Лёгкая' => '1–2 тренировки в неделю',
      'Умеренная' => '3–4 тренировки в неделю',
      'Высокая' => '5–6 тренировок в неделю',
      'Очень высокая' => 'Активность каждый день',
      _ => '',
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
      children: [
        Text('Мой профиль', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 16),
        AppCard(
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 29,
                    backgroundColor: context.colors.mint,
                    child: Icon(
                      Icons.person_outline,
                      size: 32,
                      color: context.colors.green,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.name,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'ANVIA · Твой путь к здоровью',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.colors.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Редактировать профиль'),
                  style: FilledButton.styleFrom(
                    backgroundColor: context.colors.pale,
                    foregroundColor: context.colors.green,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '✧ ИМТ ${bmi.toStringAsFixed(1)} · ${HealthCalculations.bmiStatus(bmi)}',
            style: TextStyle(
              color: context.colors.green,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: MetricCard(
                'Рост',
                '${user.heightCm.toStringAsFixed(0)} см',
                icon: Icons.height,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MetricCard(
                'Текущий вес',
                '${user.weightKg.toStringAsFixed(1)} кг',
                icon: Icons.monitor_weight_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: MetricCard(
                'Желаемый вес',
                '${user.targetKg.toStringAsFixed(1)} кг',
                icon: Icons.flag_outlined,
                note: targetNote,
                noteColor: context.colors.orange,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MetricCard(
                'Активность',
                user.activityLevel,
                icon: Icons.directions_run,
                note: activityDescription,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Моя программа',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Chip(label: Text(user.goal.title)),
              Text('${targets.calories} ккал в день'),
              if (user.manualCalorieTarget != null)
                const Text('Калории заданы вручную'),
              Text(
                'Белки ${targets.protein} г · Жиры ${targets.fat} г · Углеводы ${targets.carbs} г',
              ),
              if (user.manualMacroTargets != null)
                const Text('БЖУ заданы вручную'),
              TextButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => NutritionTargetsDialog(
                    user: user,
                    onSave: onNutritionTargetsChanged,
                  ),
                ),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Изменить КБЖУ'),
              ),
              if (user.manualCalorieTarget == null)
                TextButton(
                  onPressed: () => showDialog<void>(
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
                  ),
                  child: const Text('Как рассчитана цель'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class MetricCard extends StatelessWidget {
  const MetricCard(
    this.title,
    this.value, {
    super.key,
    required this.icon,
    this.note,
    this.noteColor,
  });
  final String title;
  final String value;
  final IconData icon;
  final String? note;
  final Color? noteColor;
  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.all(16),
    child: SizedBox(
      height: 140,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontSize: 15, color: context.colors.ink),
                ),
              ),
              CircleAvatar(
                radius: 18,
                backgroundColor: context.colors.pale,
                child: Icon(icon, color: context.colors.green, size: 19),
              ),
            ],
          ),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                color: context.colors.ink,
                fontSize: 25,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (note != null)
            Text(
              note!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: noteColor ?? context.colors.muted,
              ),
            )
          else
            const SizedBox(height: 28),
        ],
      ),
    ),
  );
}
