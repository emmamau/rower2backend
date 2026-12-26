package com.rowerrace.appmobile

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Helper léger pour vérifier et demander les permissions BLE selon la version Android :
 * - Android 12+ (API 31+) : BLUETOOTH_SCAN et BLUETOOTH_CONNECT
 * - Android <= 11 (API <= 30) : ACCESS_FINE_LOCATION + service de localisation actif
 */
class BlePermissionsHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "com.rowerrace.appmobile/ble_permissions"
        private const val REQUEST_CODE_BLE_PERMS = 9412
    }

    private var pendingResult: MethodChannel.Result? = null
    private var requestedPermissions: Array<String> = emptyArray()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkBlePermissions" -> {
                result.success(buildStatusMap(checkPermanentlyDenied = false))
            }
            "requestBlePermissions" -> {
                val missing = getMissingPermissions()
                if (missing.isEmpty()) {
                    result.success(buildStatusMap(checkPermanentlyDenied = false))
                    return
                }
                if (pendingResult != null) {
                    result.success(buildStatusMap(checkPermanentlyDenied = false))
                    return
                }
                pendingResult = result
                requestedPermissions = missing.toTypedArray()
                ActivityCompat.requestPermissions(
                    activity,
                    requestedPermissions,
                    REQUEST_CODE_BLE_PERMS
                )
            }
            "openAppSettings" -> {
                val intent = Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", activity.packageName, null)
                )
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(intent)
                result.success(true)
            }
            "openLocationSettings" -> {
                val intent = Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(intent)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != REQUEST_CODE_BLE_PERMS) return false
        val res = pendingResult ?: return true
        pendingResult = null
        res.success(buildStatusMap(checkPermanentlyDenied = true))
        return true
    }

    private fun requiredPermissionsForSdk(): List<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            listOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT
            )
        } else {
            listOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    private fun getMissingPermissions(): List<String> {
        return requiredPermissionsForSdk().filter { perm ->
            ContextCompat.checkSelfPermission(activity, perm) != PackageManager.PERMISSION_GRANTED
        }
    }

    private fun isLocationServiceEnabled(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Android 12+ utilise neverForLocation sur BLUETOOTH_SCAN
            return true
        }
        val lm = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            ?: return true
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            lm.isLocationEnabled
        } else {
            @Suppress("DEPRECATION")
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }
    }

    private fun buildStatusMap(checkPermanentlyDenied: Boolean): Map<String, Any> {
        val missing = getMissingPermissions()
        val locationEnabled = isLocationServiceEnabled()
        val locationServiceRequired = missing.isEmpty() && !locationEnabled
        val permanentlyDenied = checkPermanentlyDenied && missing.any { perm ->
            !ActivityCompat.shouldShowRequestPermissionRationale(activity, perm)
        }
        return mapOf(
            "granted" to (missing.isEmpty() && locationEnabled),
            "locationServiceRequired" to locationServiceRequired,
            "permanentlyDenied" to permanentlyDenied,
            "sdkInt" to Build.VERSION.SDK_INT,
            "missingPermissions" to missing
        )
    }
}
