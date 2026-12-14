package com.example.health_app_ui

import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.ActivityNotFoundException
import android.net.Uri
import android.util.Log
import android.os.Build
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

class MainActivity : FlutterActivity() {
    private var permissionResult: MethodChannel.Result? = null
    private val healthScope = MainScope()

    override fun onDestroy() {
        healthScope.cancel()
        super.onDestroy()
    }

    private fun samsungCall(result: MethodChannel.Result, block: suspend (CoroutineScope) -> Unit) {
        healthScope.launch {
            try {
                block(this)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                result.error("samsung_health", error.message, null)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (Reminders.enabled(this)) Reminders.reschedule(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "anvia/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "loadAccountToken" -> result.success(AccountSessionStorage.load(this))
                "saveAccountToken" -> {
                    try {
                        AccountSessionStorage.save(this, call.argument<String>("token"))
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("account_storage", error.message, null)
                    }
                }
                "setLaunchDarkMode" -> {
                    val dark = call.argument<Boolean>("dark")
                    if (dark != null && Build.VERSION.SDK_INT >= 31) {
                        val mode = if (dark) UiModeManager.MODE_NIGHT_YES else UiModeManager.MODE_NIGHT_NO
                        getSystemService(UiModeManager::class.java).setApplicationNightMode(mode)
                    }
                    result.success(null)
                }
                "activitySourcesEnabled" -> result.success(ActivitySources.enabled(this))
                "setActivitySourcesEnabled" -> {
                    ActivitySources.setEnabled(this, call.argument<Boolean>("enabled") == true)
                    result.success(null)
                }
                "samsungActivityConnected" -> samsungCall(result) {
                    result.success(SamsungActivityCalories.connected(this))
                }
                "samsungCaloriesAvailable" -> result.success(SamsungActivityCalories.available(this))
                "connectSamsungCalories" -> samsungCall(result) {
                    result.success(SamsungActivityCalories.request(this))
                }
                "healthConnectStatus" -> samsungCall(result) {
                    result.success(HealthConnectAccess.status(this))
                }
                "connectHealthConnect" -> connectHealthConnect(result)
                "allowHealthConnectBackground" -> connectHealthConnect(result, background = true)
                "openHealthConnectStore" -> {
                    val packageId = HealthConnectAccess.PROVIDER
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$packageId")))
                        result.success(null)
                    } catch (_: ActivityNotFoundException) {
                        result.error("unavailable", "Google Play is unavailable", null)
                    }
                }
                "readHealth" -> {
                    val start = call.argument<Number>("start")?.toLong()
                    val end = call.argument<Number>("end")?.toLong()
                    if (start == null || end == null || start >= end) {
                        result.error("invalid_range", "Invalid day", null)
                    } else {
                        samsungCall(result) { scope ->
                            val includeDetails = call.argument<Boolean>("includeDetails") == true
                            val fromConnect = scope.async {
                                if (ActivitySources.enabled(this@MainActivity)) {
                                    try {
                                        withTimeoutOrNull(4000) {
                                            HealthConnectAccess.read(this@MainActivity, start, end, includeDetails)
                                        }.orEmpty()
                                    } catch (error: CancellationException) {
                                        throw error
                                    } catch (error: Exception) {
                                        Log.w("AnviaActivity", "Could not read Health Connect", error)
                                        emptyMap()
                                    }
                                } else emptyMap()
                            }
                            val activity = ActivitySources.read(this, start, end)
                            val details = if (includeDetails &&
                                ActivitySources.enabled(this) && SamsungActivityCalories.available(this)
                            ) {
                                try {
                                    withContext(Dispatchers.IO) { SamsungActivityCalories.readDetails(this@MainActivity, start, end) }
                                } catch (error: CancellationException) {
                                    throw error
                                } catch (error: Exception) {
                                    Log.w("AnviaActivity", "Could not read Samsung Health details", error)
                                    mapOf("detailsReadFailed" to true)
                                }
                            } else emptyMap()
                            val connectedData = fromConnect.await()
                            result.success(mapOf(
                                "steps" to (connectedData["steps"] ?: activity.steps),
                                "burnedCalories" to activity.calories,
                                "readFailed" to activity.readFailed,
                            ) + details + connectedData.filterKeys { it == "heartRate" || it == "sleepStages" })
                        }
                    }
                }
                "dailySummarySettings" -> result.success(DailySummary.settings(this))
                "saveDailySummarySettings" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    val hour = call.argument<Int>("hour")
                    val minute = call.argument<Int>("minute")
                    if (hour == null || hour !in 0..23 || minute == null || minute !in 0..59) {
                        result.error("invalid_time", "Invalid summary time", null)
                    } else {
                        DailySummary.save(this, enabled, hour, minute)
                        result.success(null)
                    }
                }
                "reminderSchedule" -> result.success(Reminders.schedule(this))
                "saveReminderSchedule" -> {
                    if (Reminders.saveSchedule(this, call.argument("entries"))) result.success(null)
                    else result.error("invalid_schedule", "Invalid reminder schedule", null)
                }
                "remindersEnabled" -> result.success(Reminders.enabled(this))
                "setRemindersEnabled" -> changeReminders(call.argument<Boolean>("enabled") == true, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun connectHealthConnect(result: MethodChannel.Result, background: Boolean = false) {
        samsungCall(result) {
            val status = HealthConnectAccess.status(this)
            val requested = if (background) setOf(HealthConnectAccess.BACKGROUND) else HealthConnectAccess.permissions
            if (status["available"] != true ||
                (background && status["canRequestBackground"] != true)
            ) {
                result.success(false)
                return@samsungCall
            }
            if (HealthConnectAccess.grants(this).containsAll(requested)) {
                if (!background) HealthConnectAccess.setEnabled(this, true)
                result.success(true)
                return@samsungCall
            }
            if (permissionResult != null) {
                result.error("permission_pending", "Another permission request is open", null)
                return@samsungCall
            }
            val code = if (background) HEALTH_BACKGROUND_REQUEST else HEALTH_CONNECT_REQUEST
            permissionResult = result
            try {
                if (Build.VERSION.SDK_INT >= 34) {
                    requestPermissions(requested.toTypedArray(), code)
                } else {
                    val intent = HealthConnectAccess.permissionContract.createIntent(this, requested)
                    startActivityForResult(intent, code)
                }
            } catch (error: Exception) {
                permissionResult = null
                throw error
            }
        }
    }

    @Deprecated("Health Connect permission activity result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == HEALTH_CONNECT_REQUEST || requestCode == HEALTH_BACKGROUND_REQUEST) {
            completeHealthConnectPermission(requestCode)
        }
    }

    private fun completeHealthConnectPermission(requestCode: Int) {
        val pending = permissionResult ?: return
        permissionResult = null
        samsungCall(pending) {
            val granted = HealthConnectAccess.grants(this)
            if (requestCode == HEALTH_BACKGROUND_REQUEST) {
                pending.success(HealthConnectAccess.BACKGROUND in granted)
            } else {
                val connected = HealthConnectAccess.permissions.any { it in granted }
                HealthConnectAccess.setEnabled(this, connected)
                pending.success(connected)
            }
        }
    }

    private fun changeReminders(enabled: Boolean, result: MethodChannel.Result) {
        if (enabled && Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            askPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), REMINDER_REQUEST, result)
            return
        }
        Reminders.setEnabled(this, enabled && Reminders.canNotify(this))
        result.success(Reminders.enabled(this))
    }

    private fun askPermissions(permissions: Array<String>, code: Int, result: MethodChannel.Result) {
        if (permissionResult != null) {
            result.error("permission_pending", "Another permission request is open", null)
            return
        }
        permissionResult = result
        requestPermissions(permissions, code)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == HEALTH_CONNECT_REQUEST || code == HEALTH_BACKGROUND_REQUEST) {
            completeHealthConnectPermission(code)
            return
        }
        if (code != REMINDER_REQUEST) return
        val pending = permissionResult ?: return
        permissionResult = null
        Reminders.setEnabled(this, Reminders.canNotify(this))
        pending.success(Reminders.enabled(this))
    }

    private companion object {
        const val REMINDER_REQUEST = 42
        const val HEALTH_CONNECT_REQUEST = 44
        const val HEALTH_BACKGROUND_REQUEST = 45
    }
}


internal object ActivitySources {
    private fun prefs(context: Context) =
        context.getSharedPreferences("anvia_device", Context.MODE_PRIVATE)

    fun enabled(context: Context): Boolean =
        prefs(context).getBoolean("activity_sources_enabled", true)

    fun setEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean("activity_sources_enabled", enabled).apply()
    }

    data class Activity(val steps: Int? = null, val calories: Int? = null, val readFailed: Boolean = false)

    suspend fun read(context: Context, start: Long, end: Long): Activity = coroutineScope {
        if (!enabled(context) || !SamsungActivityCalories.available(context)) {
            return@coroutineScope Activity()
        }
        val steps = async { readMetric("steps") { SamsungActivityCalories.readSteps(context, start, end) } }
        val calories = async { readMetric("calories") { SamsungActivityCalories.read(context, start, end) } }
        val stepsResult = steps.await()
        val caloriesResult = calories.await()
        Activity(
            steps = stepsResult.getOrNull(),
            calories = caloriesResult.getOrNull(),
            readFailed = stepsResult.isFailure || caloriesResult.isFailure,
        )
    }

    private suspend fun readMetric(name: String, read: suspend () -> Int?): Result<Int?> =
        try {
            Result.success(read())
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            Log.w("AnviaActivity", "Could not read Samsung Health $name", error)
            Result.failure(error)
        }
}
