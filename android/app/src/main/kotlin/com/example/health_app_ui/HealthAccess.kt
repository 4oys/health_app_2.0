package com.example.health_app_ui

import android.app.Activity
import android.os.Bundle
import android.app.AlertDialog

class HealthPermissionsActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AlertDialog.Builder(this)
            .setTitle("Доступ к данным здоровья")
            .setMessage(
                "ANVIA читает разрешённые шаги, пульс и сон из Health Connect. " +
                "С отдельного разрешения приложение читает шаги в фоне для «Итогов дня». " +
                "Управлять доступом можно в настройках Health Connect."
            )
            .setPositiveButton("Закрыть") { _, _ -> finish() }
            .setOnCancelListener { finish() }
            .show()
    }
}
