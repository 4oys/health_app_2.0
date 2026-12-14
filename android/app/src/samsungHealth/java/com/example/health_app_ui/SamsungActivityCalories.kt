package com.example.health_app_ui

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import com.samsung.android.sdk.health.data.HealthDataService
import com.samsung.android.sdk.health.data.permission.AccessType
import com.samsung.android.sdk.health.data.permission.Permission
import com.samsung.android.sdk.health.data.request.DataType
import com.samsung.android.sdk.health.data.request.DataTypes
import com.samsung.android.sdk.health.data.request.LocalTimeFilter
import com.samsung.android.sdk.health.data.request.InstantTimeFilter
import com.samsung.android.sdk.health.data.request.Ordering
import java.time.Duration
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import kotlin.math.roundToInt
import kotlinx.coroutines.withTimeoutOrNull

internal object SamsungActivityCalories {
    fun available(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        return try {
            context.packageManager.getApplicationInfo("com.sec.android.app.shealth", 0).enabled
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    private val permissions by lazy {
        setOf(Permission.of(DataTypes.ACTIVITY_SUMMARY, AccessType.READ), Permission.of(DataTypes.STEPS, AccessType.READ))
    }

    private val heartRatePermission by lazy { Permission.of(DataTypes.HEART_RATE, AccessType.READ) }
    private val sleepPermission by lazy { Permission.of(DataTypes.SLEEP, AccessType.READ) }
    private val detailsPermissions by lazy { setOf(heartRatePermission, sleepPermission) }

    suspend fun connected(context: Context): Boolean =
        available(context) && HealthDataService.getStore(context.applicationContext)
            .getGrantedPermissions(permissions).containsAll(permissions)

    suspend fun request(activity: Activity): Boolean {
        if (!available(activity)) return false
        val store = HealthDataService.getStore(activity.applicationContext)
        val requested = permissions + detailsPermissions
        val granted = store.getGrantedPermissions(requested)
        if (!granted.containsAll(requested)) store.requestPermissions(requested, activity)
        return store.getGrantedPermissions(permissions).containsAll(permissions)
    }

    suspend fun readDetails(context: Context, start: Long, end: Long): Map<String, Any?> =
        withTimeoutOrNull(4000) {
            val from = Instant.ofEpochMilli(start)
            val until = Instant.ofEpochMilli(minOf(end, System.currentTimeMillis()))
            if (!available(context) || !until.isAfter(from)) return@withTimeoutOrNull emptyMap()
            val store = HealthDataService.getStore(context.applicationContext)
            val granted = store.getGrantedPermissions(detailsPermissions)
            val heartRate = if (heartRatePermission in granted) {
                val request = DataTypes.HEART_RATE.readDataRequestBuilder
                    .setInstantTimeFilter(InstantTimeFilter.of(from, until))
                    .setOrdering(Ordering.DESC)
                    .setLimit(1)
                    .build()
                store.readData(request).dataList.firstOrNull()
                    ?.getValue(DataType.HeartRateType.HEART_RATE)
                    ?.takeIf { it.isFinite() && it > 0 }
                    ?.roundToInt()
            } else null

            val stages = if (sleepPermission in granted) {
                // Show the full night on the date the sleep session ended.
                val previousDay = from.atZone(ZoneId.systemDefault()).minusDays(1).toInstant()
                val request = DataTypes.SLEEP.readDataRequestBuilder
                    .setInstantTimeFilter(InstantTimeFilter.of(previousDay, until))
                    .build()
                store.readData(request).dataList
                    .flatMap { it.getValue(DataType.SleepType.SESSIONS).orEmpty() }
                    .filter { it.endTime >= from && it.endTime < until }
                    .flatMap { it.stages.orEmpty() }
                    .distinctBy { Triple(it.startTime, it.endTime, it.stage) }
                    .filter { it.stage != DataType.SleepType.StageType.UNDEFINED && it.endTime > it.startTime }
                    .groupBy { it.stage.name }
                    .mapValues { (_, intervals) ->
                        (intervals.sumOf { Duration.between(it.startTime, it.endTime).seconds } / 60.0).roundToInt()
                    }
            } else emptyMap()

            mapOf(
                "heartRate" to heartRate,
                "sleepStages" to stages,
                "detailsPermissionRequired" to !granted.containsAll(detailsPermissions),
            )
        } ?: emptyMap()

    suspend fun readSteps(context: Context, start: Long, end: Long): Int? =
        withTimeoutOrNull(4000) {
            if (!available(context)) return@withTimeoutOrNull null
            val store = HealthDataService.getStore(context.applicationContext)
            val permission = setOf(Permission.of(DataTypes.STEPS, AccessType.READ))
            if (!store.getGrantedPermissions(permission).containsAll(permission)) return@withTimeoutOrNull null
            val zone = ZoneId.systemDefault()
            val from = LocalDateTime.ofInstant(Instant.ofEpochMilli(start), zone)
            val until = LocalDateTime.ofInstant(Instant.ofEpochMilli(minOf(end, System.currentTimeMillis())), zone)
            if (!until.isAfter(from)) return@withTimeoutOrNull null
            val request = DataType.StepsType.TOTAL.requestBuilder
                .setLocalTimeFilter(LocalTimeFilter.of(from, until)).build()
            store.aggregateData(request).dataList.firstOrNull()?.value?.toInt()
        }

    suspend fun read(context: Context, start: Long, end: Long): Int? =
        withTimeoutOrNull(4000) {
            if (!available(context)) return@withTimeoutOrNull null
            val store = HealthDataService.getStore(context.applicationContext)
            val permission = setOf(Permission.of(DataTypes.ACTIVITY_SUMMARY, AccessType.READ))
            if (!store.getGrantedPermissions(permission).containsAll(permission)) return@withTimeoutOrNull null
            val zone = ZoneId.systemDefault()
            val from = LocalDateTime.ofInstant(Instant.ofEpochMilli(start), zone)
            val until = LocalDateTime.ofInstant(
                Instant.ofEpochMilli(minOf(end, System.currentTimeMillis())), zone,
            )
            if (!until.isAfter(from)) return@withTimeoutOrNull null
            val request = DataType.ActivitySummaryType.TOTAL_ACTIVE_CALORIES_BURNED
                .requestBuilder.setLocalTimeFilter(LocalTimeFilter.of(from, until)).build()
            store.aggregateData(request).dataList.firstOrNull()?.value
                ?.takeIf { it.isFinite() && it >= 0 }?.roundToInt()
        }
}
