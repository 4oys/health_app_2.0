package com.example.health_app_ui

import android.content.Context
import android.os.Build
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.request.AggregateRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.CancellationException

internal object HealthConnectAccess {
    const val PROVIDER = "com.google.android.apps.healthdata"
    val permissionContract = PermissionController.createRequestPermissionResultContract(PROVIDER)

    const val STEPS = "android.permission.health.READ_STEPS"
    const val BACKGROUND = "android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND"
    private const val HEART = "android.permission.health.READ_HEART_RATE"
    private const val SLEEP = "android.permission.health.READ_SLEEP"
    val permissions = setOf(STEPS, HEART, SLEEP)

    private fun preferences(context: Context) =
        context.getSharedPreferences("anvia_device", Context.MODE_PRIVATE)

    fun setEnabled(context: Context, enabled: Boolean) {
        preferences(context).edit().putBoolean("health_enabled", enabled).apply()
    }

    private fun enabled(context: Context) = preferences(context).getBoolean("health_enabled", false)

    private fun availability(context: Context) = if (Build.VERSION.SDK_INT >= 28) {
        HealthConnectClient.getSdkStatus(context, PROVIDER)
    } else HealthConnectClient.SDK_UNAVAILABLE
    private fun client(context: Context) = HealthConnectClient.getOrCreate(context, PROVIDER)

    suspend fun grants(context: Context): Set<String> =
        if (availability(context) == HealthConnectClient.SDK_AVAILABLE)
            client(context).permissionController.getGrantedPermissions()
        else emptySet()

    fun supportsBackgroundSteps(context: Context): Boolean =
        availability(context) == HealthConnectClient.SDK_AVAILABLE &&
            client(context).features.getFeatureStatus(
                HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_IN_BACKGROUND
            ) == HealthConnectFeatures.FEATURE_STATUS_AVAILABLE

    suspend fun summaryStepPermissions(context: Context): Pair<Boolean, Boolean> {
        if (!enabled(context) || !supportsBackgroundSteps(context)) {
            return false to false
        }
        val granted = grants(context)
        val stepsGranted = STEPS in granted
        return stepsGranted to (stepsGranted && BACKGROUND in granted)
    }

    suspend fun readSummarySteps(context: Context, start: Instant, end: Instant): Int? {
        if (!summaryStepPermissions(context).second) return null
        return readSteps(client(context), TimeRangeFilter.between(start, end))?.toInt()
    }

    private suspend fun readSteps(client: HealthConnectClient, day: TimeRangeFilter): Long? =
        client.aggregate(AggregateRequest(setOf(StepsRecord.COUNT_TOTAL), day))[StepsRecord.COUNT_TOTAL]

    suspend fun status(context: Context): Map<String, Boolean> {
        val availability = availability(context)
        val available = availability == HealthConnectClient.SDK_AVAILABLE
        val enabled = available && enabled(context)
        val count = if (enabled) grants(context).count { it in permissions } else 0
        val background = summaryStepPermissions(context)
        return mapOf(
            "available" to available,
            "installRequired" to (availability == HealthConnectClient.SDK_UNAVAILABLE_PROVIDER_UPDATE_REQUIRED),
            "enabled" to enabled,
            "connected" to (count > 0),
            "partial" to (count in 1 until permissions.size),
            "canRequestBackground" to background.first,
            "backgroundGranted" to background.second,
        )
    }

    suspend fun read(context: Context, startMillis: Long, endMillis: Long, includeDetails: Boolean): Map<String, Any> {
        if (!enabled(context)) return emptyMap()
        val grants = grants(context)
        if (grants.isEmpty()) return emptyMap()
        val client = client(context)
        val start = Instant.ofEpochMilli(startMillis)
        val end = Instant.ofEpochMilli(endMillis)
        val day = TimeRangeFilter.between(start, end)
        val values = mutableMapOf<String, Any>()
        suspend fun readGranted(permission: String, read: suspend () -> Unit) {
            if (permission !in grants) return
            try {
                read()
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                values["readFailed"] = true
            }
        }

        readGranted(STEPS) {
            readSteps(client, day)?.let { values["steps"] = it }
        }
        if (!includeDetails) return values
        readGranted(HEART) {
            val result = client.readRecords(ReadRecordsRequest(HeartRateRecord::class, day, ascendingOrder = false, pageSize = 50))
            result.records.asSequence().flatMap { it.samples.asSequence() }
                .filter { it.time >= start && it.time < end }.maxByOrNull { it.time }
                ?.let { values["heartRate"] = it.beatsPerMinute }
        }
        readGranted(SLEEP) {
            val overnight = TimeRangeFilter.between(start.minus(Duration.ofHours(24)), end)
            val result = client.readRecords(ReadRecordsRequest(SleepSessionRecord::class, overnight, ascendingOrder = false, pageSize = 50))
            val session = result.records.filter {
                it.endTime >= start && it.endTime < end && it.stages.isNotEmpty()
            }.maxByOrNull { it.endTime }
            val phases = mapOf(
                SleepSessionRecord.STAGE_TYPE_DEEP to "DEEP",
                SleepSessionRecord.STAGE_TYPE_LIGHT to "LIGHT",
                SleepSessionRecord.STAGE_TYPE_REM to "REM",
                SleepSessionRecord.STAGE_TYPE_AWAKE to "AWAKE",
            )
            val minutes = session?.stages.orEmpty().filter { it.stage in phases }.groupBy { it.stage }
                .mapKeys { phases.getValue(it.key) }
                .mapValues { (_, stages) ->
                    stages.sumOf { Duration.between(it.startTime, it.endTime).seconds } / 60
                }
            if (minutes.isNotEmpty()) values["sleepStages"] = minutes
        }
        return values
    }
}
