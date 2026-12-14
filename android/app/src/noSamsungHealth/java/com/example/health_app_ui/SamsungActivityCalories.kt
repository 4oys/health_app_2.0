package com.example.health_app_ui

import android.app.Activity
import android.content.Context

internal object SamsungActivityCalories {
    fun available(context: Context): Boolean = false
    suspend fun connected(context: Context): Boolean = false
    suspend fun request(activity: Activity): Boolean = false
    suspend fun readSteps(context: Context, start: Long, end: Long): Int? = null
    suspend fun read(context: Context, start: Long, end: Long): Int? = null
    suspend fun readDetails(context: Context, start: Long, end: Long): Map<String, Any?> = emptyMap()
}
