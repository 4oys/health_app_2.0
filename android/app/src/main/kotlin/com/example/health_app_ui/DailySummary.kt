package com.example.health_app_ui

import android.content.BroadcastReceiver
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import android.util.Log
import java.util.Calendar
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.async
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull

internal object DailySummary {
    const val ID = 9
    private const val DEFAULT_STEP_GOAL = 10_000
    private const val MAX_STEP_GOAL = 100_000

    private fun prefs(context: Context) =
        context.getSharedPreferences("anvia_device", Context.MODE_PRIVATE)

    fun settings(context: Context): Map<String, Any> = mapOf(
        "enabled" to prefs(context).getBoolean("daily_summary_enabled", false),
        "hour" to prefs(context).getInt("daily_summary_hour", 21),
        "minute" to prefs(context).getInt("daily_summary_minute", 0),
    )

    fun time(context: Context): Pair<Int, Int>? {
        val preferences = prefs(context)
        if (!preferences.getBoolean("daily_summary_enabled", false)) return null
        return preferences.getInt("daily_summary_hour", 21) to
            preferences.getInt("daily_summary_minute", 0)
    }

    fun save(context: Context, enabled: Boolean, hour: Int, minute: Int) {
        prefs(context).edit()
            .putBoolean("daily_summary_enabled", enabled)
            .putInt("daily_summary_hour", hour)
            .putInt("daily_summary_minute", minute)
            .apply()
        Reminders.reschedule(context, ID)
    }

    fun deliver(context: Context, pending: BroadcastReceiver.PendingResult) {
        if (!Reminders.enabled(context) || time(context) == null) {
            pending.finish()
            return
        }
        val now = Calendar.getInstance()
        val start = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        // A provider can publish the current count as a record covering the entire day.
        val nextMidnight = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, 1) }
        CoroutineScope(Dispatchers.Main).launch {
            try {
                val healthConnectSteps = async {
                    if (!ActivitySources.enabled(context)) return@async null
                    try {
                        withTimeoutOrNull(4000) {
                            HealthConnectAccess.readSummarySteps(context, java.time.Instant.ofEpochMilli(start.timeInMillis), java.time.Instant.ofEpochMilli(nextMidnight.timeInMillis))
                        }
                    } catch (error: CancellationException) {
                        throw error
                    } catch (error: Exception) {
                        Log.w("AnviaDailySummary", "Could not read Health Connect steps", error)
                        null
                    }
                }
                val activity = ActivitySources.read(context, start.timeInMillis, nextMidnight.timeInMillis)
                val steps = healthConnectSteps.await() ?: activity.steps
                if (time(context) == null) return@launch
                val totals = loadTotals(context, now) ?: return@launch
                val target = totals.calorieTarget + (activity.calories ?: 0)
                val excess = totals.eatenCalories - target
                val calorieLine = if (target > 0 && excess > 0) {
                    "Калории: сверх нормы $excess ккал"
                } else {
                    goalLine("Калории", totals.eatenCalories, target, "ккал")
                }
                val stepLine = steps?.let {
                    val remaining = (totals.stepGoal - it).coerceAtLeast(0)
                    if (remaining == 0) "Шаги: $it из ${totals.stepGoal}, цель выполнена"
                    else "Шаги: осталось $remaining шагов ($it из ${totals.stepGoal})"
                }
                val spentLine = activity.calories?.let { "Потрачено: $it ккал" }
                val lines = listOfNotNull(stepLine, calorieLine, spentLine, totals.waterLine)
                Reminders.notify(context, ID, "Итоги дня", lines.joinToString("\n"))
            } finally {
                pending.finish()
            }
        }
    }

    private data class Totals(
        val calorieTarget: Int,
        val eatenCalories: Int,
        val waterLine: String,
        val stepGoal: Int,
    )

    private fun selectedDiary(context: Context): String? {
        val deviceDb = context.getDatabasePath("anvia_local.db")
        if (!deviceDb.isFile) return null
        val selected = SQLiteDatabase.openDatabase(
            deviceDb.path, null, SQLiteDatabase.OPEN_READONLY,
        ).use { db ->
            if (db.version < 7) null else db.rawQuery(
                "SELECT value FROM app_settings WHERE name = 'selected_diary'", null,
            ).use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
        }
        return when {
            selected == null || selected == deviceDb.name -> deviceDb.name
            Regex("anvia_account_[a-f0-9]{64}\\.db").matches(selected) -> selected
            else -> null
        }
    }

    private fun loadTotals(context: Context, day: Calendar): Totals? {
        val date = "%04d-%02d-%02d".format(
            java.util.Locale.ROOT,
            day.get(Calendar.YEAR), day.get(Calendar.MONTH) + 1, day.get(Calendar.DAY_OF_MONTH),
        )
        return try {
            val diary = selectedDiary(context) ?: return null
            val dbFile = context.getDatabasePath(diary)
            if (!dbFile.isFile) return null
            SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
                val calorieTarget = if (db.version >= 8) "COALESCE(manual_calories, calories)" else "calories"
                val stepGoal = if (db.version >= 7)
                    "(SELECT value FROM app_settings WHERE name = 'step_goal')" else "NULL"
                db.rawQuery(
                    """
                    SELECT $calorieTarget,
                      COALESCE((SELECT ROUND(SUM(kcal * grams / 100.0)) FROM food_entries WHERE day = ?), 0),
                      COALESCE((SELECT goal_ml FROM water_settings WHERE id = 1), 2000),
                      COALESCE((SELECT volume FROM water WHERE day = ?), 0),
                      $stepGoal
                    FROM profile WHERE id = 1 AND active = 1
                    """.trimIndent(),
                    arrayOf(date, date),
                ).use { cursor ->
                    if (!cursor.moveToFirst()) null else Totals(
                        calorieTarget = cursor.getInt(0),
                        eatenCalories = cursor.getInt(1),
                        waterLine = goalLine("Вода", cursor.getInt(3), cursor.getInt(2), "мл"),
                        stepGoal = cursor.getString(4)?.toIntOrNull()
                            ?.takeIf { it in 1..MAX_STEP_GOAL } ?: DEFAULT_STEP_GOAL,
                    )
                }
            }
        } catch (error: SQLiteException) {
            Log.w("AnviaDailySummary", "Could not read daily goals", error)
            null
        }
    }

    private fun goalLine(label: String, value: Int, goal: Int, unit: String): String =
        when {
            goal <= 0 -> "$label: цель не задана"
            value >= goal -> "$label: цель выполнена"
            else -> "$label: осталось ${goal - value} $unit"
        }
}
