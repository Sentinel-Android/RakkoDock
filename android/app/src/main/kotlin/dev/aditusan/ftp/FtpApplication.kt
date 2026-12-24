package dev.aditusan.ftp

import android.app.Application
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

class FtpApplication : Application() {
    lateinit var engine: FlutterEngine
        private set
    lateinit var bridge: FtpBridge
        private set
    fun ensureEngine(): FlutterEngine {
        if (!::engine.isInitialized) {
            engine = FlutterEngine(this)
            registerBrandLinks(this, engine.dartExecutor.binaryMessenger)
            bridge = FtpBridge(this, engine.dartExecutor.binaryMessenger)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
        return engine
    }
}
