package com.example.ecofix_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createReportNotificationChannel()
    }

    private fun createReportNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return

        val manager = getSystemService(NotificationManager::class.java) ?: return

        val audio = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val channel = NotificationChannel(
            "ecofix_report_updates",
            "Report Updates",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Status updates for your EcoFix reports"
            enableVibration(true)
            setSound(Settings.System.DEFAULT_NOTIFICATION_URI, audio)
        }

        manager.createNotificationChannel(channel)
    }
}