package dev.aditusan.ftp

import android.content.Context
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal fun registerBrandLinks(context: Context, messenger: BinaryMessenger) {
    val app = context.applicationContext
    val allowed = setOf("aditusan.dev", "rakkodock.aditusan.dev", "github.com",
                        "play.google.com", "apps.microsoft.com")
    MethodChannel(messenger, "dev.aditusan/brand").setMethodCallHandler { call, result ->
        val uri = (call.arguments as? String)?.let { Uri.parse(it) }
        when {
            call.method != "open" -> result.notImplemented()
            uri == null || uri.scheme != "https" || uri.authority !in allowed -> result.success(false)
            else -> {
                fun open(target: String?): Boolean = try {
                    val intent = Intent(Intent.ACTION_VIEW, uri)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    if (target != null) intent.setPackage(target)
                    app.startActivity(intent)
                    true
                } catch (_: Exception) { false }
                result.success((uri.host == "play.google.com" && open("com.android.vending")) || open(null))
            }
        }
    }
}
