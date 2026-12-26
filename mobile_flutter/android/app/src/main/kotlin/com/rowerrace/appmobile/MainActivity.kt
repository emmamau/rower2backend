package com.rowerrace.appmobile

import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private var ftmsPeripheral: FtmsBlePeripheral? = null
    private var blePermissionsHandler: BlePermissionsHandler? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
        }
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

    @Suppress("DEPRECATION")
    private fun hideSystemBarsImmersive() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.let { controller ->
                controller.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(
                    WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars()
                )
            }
        } else {
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
            )
        }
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
