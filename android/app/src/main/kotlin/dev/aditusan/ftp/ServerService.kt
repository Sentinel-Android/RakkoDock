package dev.aditusan.ftp

import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.*

class ServerService : Service() {
    private var wake: PowerManager.WakeLock? = null
    override fun onBind(intent: Intent?) = null
    override fun onCreate() {
        super.onCreate()
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel("file_server", "File server", NotificationManager.IMPORTANCE_LOW))
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "stop") {
            (application as FtpApplication).bridge.channel.invokeMethod("stopRequested", null)
            return START_NOT_STICKY
        }
        // Explicit user start only. Process death does not silently reopen shares.
        if (intent == null) { stopSelf(); return START_NOT_STICKY }
        val open = PendingIntent.getActivity(this, 1, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val stop = PendingIntent.getService(this, 2, Intent(this, ServerService::class.java).setAction("stop"), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = Notification.Builder(this, "file_server")
            .setSmallIcon(R.drawable.ic_notification).setContentTitle("RakkoDock is sharing")
            .setContentText("FTP and browser access are active").setContentIntent(open)
            .setOngoing(true).addAction(Notification.Action.Builder(null,"Stop server",stop).build()).build()
        if (Build.VERSION.SDK_INT >= 29) startForeground(2101, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        else startForeground(2101, notification)
        if (wake == null) {
            wake = (getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FtpServer:Sharing")
            wake!!.setReferenceCounted(false)
            wake!!.acquire()
        }
        return START_NOT_STICKY
    }
    override fun onDestroy() {
        (application as FtpApplication).bridge.stopTunnelProcess()
        (application as FtpApplication).bridge.stopPeerHost()
        (application as FtpApplication).bridge.channel.invokeMethod("serviceStopped",null)
        wake?.let { if (it.isHeld) it.release() }
        wake = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
