import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DeviceServices {
  static const _channel = MethodChannel('anvia/device');

  static bool get supportsReminders =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String?> loadAccountToken() async {
    if (!_isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('loadAccountToken');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> saveAccountToken(String? token) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('saveAccountToken', {'token': token});
    } on PlatformException catch (error) {
      debugPrint('Не удалось сохранить сессию ANVIA: ${error.code}');
    } on MissingPluginException {
      // Local use is still possible.
    }
  }

  static Future<void> setLaunchDarkMode(bool dark) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setLaunchDarkMode', {'dark': dark});
    } on PlatformException catch (error) {
      debugPrint('Не удалось обновить заставку ANVIA: $error');
    } on MissingPluginException {
      // The app theme can still be applied without native splash support.
    }
  }

  static Future<bool> activitySourcesEnabled() async =>
      _isAndroid &&
      (await _channel.invokeMethod<bool>('activitySourcesEnabled') ?? false);

  static Future<void> setActivitySourcesEnabled(bool enabled) => _channel
      .invokeMethod<void>('setActivitySourcesEnabled', {'enabled': enabled});

  static bool get supportsActivitySources => _isAndroid;

  static Future<Map<String, bool>> healthConnectStatus() async {
    if (!_isAndroid) return {};
    return await _channel.invokeMapMethod<String, bool>(
          'healthConnectStatus',
        ) ??
        {};
  }

  static Future<bool> connectHealthConnect() async =>
      await _channel.invokeMethod<bool>('connectHealthConnect') ?? false;

  static Future<bool> allowHealthConnectBackground() async =>
      await _channel.invokeMethod<bool>('allowHealthConnectBackground') ??
      false;

  static Future<void> openHealthConnectStore() =>
      _channel.invokeMethod<void>('openHealthConnectStore');

  static Future<bool> samsungActivityConnected() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('samsungActivityConnected') ??
          false;
    } on PlatformException {
      return false;
    }
  }

  static Future<bool> samsungCaloriesAvailable() async =>
      _isAndroid &&
      (await _channel.invokeMethod<bool>('samsungCaloriesAvailable') ?? false);

  static Future<bool> connectSamsungCalories() async =>
      await _channel.invokeMethod<bool>('connectSamsungCalories') ?? false;

  static Future<DailyDeviceHealth> readHealth(
    DateTime date, {
    bool includeDetails = false,
  }) async {
    if (!_isAndroid) return const DailyDeviceHealth();
    final start = DateTime(date.year, date.month, date.day);
    final end = DateTime(date.year, date.month, date.day + 1);
    final data =
        await _channel.invokeMapMethod<String, Object?>('readHealth', {
          'start': start.millisecondsSinceEpoch,
          'end': end.millisecondsSinceEpoch,
          'includeDetails': includeDetails,
        }) ??
        {};
    final stages = data['sleepStages'] as Map<Object?, Object?>?;
    return DailyDeviceHealth(
      steps: (data['steps'] as num?)?.toInt(),
      burnedCalories: (data['burnedCalories'] as num?)?.toInt(),
      readFailed: data['readFailed'] == true,
      heartRate: (data['heartRate'] as num?)?.toInt(),
      sleepStages: {
        if (stages != null)
          for (final stage in stages.entries)
            stage.key as String: (stage.value as num).toInt(),
      },
      detailsPermissionRequired: data['detailsPermissionRequired'] == true,
      detailsReadFailed: data['detailsReadFailed'] == true,
    );
  }

  static bool get supportsDailySummary => _isAndroid;

  static Future<DailySummarySettings> loadDailySummary() async {
    final data = (await _channel.invokeMapMethod<String, Object>(
      'dailySummarySettings',
    ))!;
    return (
      enabled: data['enabled'] as bool,
      hour: data['hour'] as int,
      minute: data['minute'] as int,
    );
  }

  static Future<void> saveDailySummary({
    required bool enabled,
    required int hour,
    required int minute,
  }) => _channel.invokeMethod<void>('saveDailySummarySettings', {
    'enabled': enabled,
    'hour': hour,
    'minute': minute,
  });

  static Future<List<ReminderSchedule>> loadReminderSchedule() async {
    final entries = await _channel.invokeListMethod<Map>('reminderSchedule');
    return [
      for (final entry in entries ?? const <Map>[])
        ReminderSchedule(
          title:
              entry['title'] as String? ??
              (entry['type'] == 'water' ? 'Пить воду' : 'Записать вес'),
          hour: entry['hour'] as int,
          minute: entry['minute'] as int,
          days: (entry['days'] as List).cast<int>().toSet(),
        ),
    ];
  }

  static Future<void> saveReminderSchedule(List<ReminderSchedule> entries) =>
      _channel.invokeMethod<void>('saveReminderSchedule', {
        'entries': [
          for (final entry in entries)
            {
              'title': entry.title,
              'hour': entry.hour,
              'minute': entry.minute,
              'days': entry.days.toList()..sort(),
            },
        ],
      });

  static Future<bool> remindersEnabled({bool? enable}) async {
    if (!supportsReminders) return false;
    return await _channel.invokeMethod<bool>(
          enable == null ? 'remindersEnabled' : 'setRemindersEnabled',
          enable == null ? null : {'enabled': enable},
        ) ??
        false;
  }
}

class DailyDeviceHealth {
  const DailyDeviceHealth({
    this.steps,
    this.burnedCalories,
    this.readFailed = false,
    this.heartRate,
    this.sleepStages = const {},
    this.detailsPermissionRequired = false,
    this.detailsReadFailed = false,
  });

  final int? steps;
  final int? burnedCalories;
  final bool readFailed;
  final int? heartRate;
  final Map<String, int> sleepStages;
  final bool detailsPermissionRequired;
  final bool detailsReadFailed;
}

class ReminderSchedule {
  const ReminderSchedule({
    required this.title,
    required this.hour,
    required this.minute,
    required this.days,
  });

  static const allDays = {1, 2, 3, 4, 5, 6, 7};
  static const maxEntries = 8;

  final String title;
  final int hour;
  final int minute;
  final Set<int> days;
}

typedef DailySummarySettings = ({bool enabled, int hour, int minute});
