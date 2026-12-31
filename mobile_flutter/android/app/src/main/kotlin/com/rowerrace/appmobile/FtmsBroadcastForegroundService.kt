package com.rowerrace.appmobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * Service de premier plan léger maintenant actif le serveur GATT / Broadcast FTMS BLE
 * lorsque l'écran du smartphone s'éteint ou passe en arrière-plan pendant une course.
 */
class FtmsBroadcastForegroundService : Service() {

    companion object {
        private const val TAG = "FtmsBroadcastFgSvc"
        private const val CHANNEL_ID = "rowerrace_ftms_broadcast"
        private const val NOTIFICATION_ID = 4103

        fun start(context: Context) {
            try {
                val intent = Intent(context, FtmsBroadcastForegroundService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Unable to start foreground service: ${e.message}")
            }
        }

        fun stop(context: Context) {
            try {
                val intent = Intent(context, FtmsBroadcastForegroundService::class.java)
                context.stopService(intent)
            } catch (e: Exception) {
                Log.w(TAG, "Unable to stop foreground service: ${e.message}")
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureNotificationChannel()
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.w(TAG, "startForeground failed: ${e.message}")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "RowerRace FTMS Broadcast",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Diffusion Bluetooth FTMS en direct vers votre montre Garmin"
                    setShowBadge(false)
                }
                nm.createNotificationChannel(channel)
            }
        }
    }

    private fun buildNotification(): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("RowerRace FTMS")
            .setContentText("Diffusion Bluetooth active vers la montre Garmin")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }
}
