package dev.aditusan.ftp

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val app get() = application as FtpApplication
    override fun provideFlutterEngine(context: Context): FlutterEngine = app.ensureEngine()
    override fun shouldDestroyEngineWithHost(): Boolean = false
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        app.bridge.activity = this
    }
    override fun onResume() { super.onResume(); app.bridge.activity = this }
    override fun onDestroy() {
        if (app.bridge.activity === this) app.bridge.activity = null
        super.onDestroy()
    }
    @Deprecated("Activity result bridge for Flutter host")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == FtpBridge.PICK_FOLDER) app.bridge.folderResult(resultCode, data)
    }
}
