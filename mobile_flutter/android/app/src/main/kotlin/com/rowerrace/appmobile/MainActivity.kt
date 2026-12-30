package com.rowerrace.appmobile

import android.graphics.Color
import android.os.Bundle
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var ftmsPeripheral: FtmsBlePeripheral? = null
    private var blePermissionsHandler: BlePermissionsHandler? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT)
        )
        hideSystemBarsImmersive()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            hideSystemBarsImmersive()
            window.decorView.post {
                if (hasWindowFocus()) {
                    hideSystemBarsImmersive()
                }
            }
        }
    }

    private fun hideSystemBarsImmersive() {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.systemBars())
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val peripheral = FtmsBlePeripheral(this)
        ftmsPeripheral = peripheral

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FtmsBlePeripheral.METHOD_CHANNEL
        ).setMethodCallHandler(peripheral)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FtmsBlePeripheral.EVENT_CHANNEL
        ).setStreamHandler(peripheral)

        val permissionsHandler = BlePermissionsHandler(this)
        blePermissionsHandler = permissionsHandler
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BlePermissionsHandler.METHOD_CHANNEL
        ).setMethodCallHandler(permissionsHandler)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (blePermissionsHandler?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) {
            return
        }
        if (ftmsPeripheral?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        ftmsPeripheral?.stopBroadcast()
        super.onDestroy()
    }
}
