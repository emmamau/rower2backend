package com.connectiq.rowerrace

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private var ftmsPeripheral: FtmsBlePeripheral? = null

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
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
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
