package com.rowerrace.appmobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.*
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class FtmsBlePeripheral(private val activity: Activity) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "FtmsBlePeripheral"
        const val METHOD_CHANNEL = "com.connectiq.rowerrace/ftms_broadcaster"
        const val EVENT_CHANNEL = "com.connectiq.rowerrace/ftms_broadcaster_events"
        const val REQUEST_BLE_ADVERTISE_PERMS = 4102

        val FTMS_SERVICE_UUID: UUID = UUID.fromString("00001826-0000-1000-8000-00805f9b34fb")
        val ROWER_DATA_CHAR_UUID: UUID = UUID.fromString("00002ad1-0000-1000-8000-00805f9b34fb")
        val TRAINING_STATUS_CHAR_UUID: UUID = UUID.fromString("00002ad3-0000-1000-8000-00805f9b34fb")
        val CONTROL_POINT_CHAR_UUID: UUID = UUID.fromString("00002ad9-0000-1000-8000-00805f9b34fb")
        val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

        // Signature explicite "RR" + v1 pour identifier le broadcast RowerRace Flutter face aux rameurs FTMS physiques
        const val ROWERRACE_MANUFACTURER_ID = 0xFFFF
        val ROWERRACE_SIGNATURE: ByteArray = byteArrayOf(0x52, 0x52, 0x01)
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private var bluetoothManager: BluetoothManager? = null
    private var bluetoothAdapter: BluetoothAdapter? = null
    private var advertiser: BluetoothLeAdvertiser? = null
    private var gattServer: BluetoothGattServer? = null
    private var rowerDataChar: BluetoothGattCharacteristic? = null
    private var trainingStatusChar: BluetoothGattCharacteristic? = null

    private val subscribedDevices = ConcurrentHashMap<String, BluetoothDevice>()
    private val statusSubscribedDevices = ConcurrentHashMap<String, BluetoothDevice>()
    @Volatile
    private var lastTrainingStatusBytes: ByteArray = byteArrayOf(0x00, 0x01, 0x00, 0x00, 0x00, 0x00)
    private var isAdvertising = false
    private var pendingStartResult: MethodChannel.Result? = null
    private var pendingDeviceName: String = "RowerRace FTMS"

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        emitStatus()
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startBroadcast" -> {
                val deviceName = call.argument<String>("deviceName")?.trim().takeUnless { it.isNullOrEmpty() }
                    ?: "RowerRace FTMS"
                handleStartBroadcast(deviceName, result)
            }
            "stopBroadcast" -> {
                stopBroadcast()
                result.success(null)
            }
            "updateRowerData" -> {
                val bytes = call.argument<ByteArray>("data")
                if (bytes == null) {
                    result.success(false)
                    return
                }
                result.success(notifyRowerData(bytes))
            }
            "updateRaceStatus" -> {
                val bytes = call.argument<ByteArray>("data")
                if (bytes == null) {
                    result.success(false)
                    return
                }
                lastTrainingStatusBytes = bytes
                result.success(notifyTrainingStatus(bytes))
            }
            "getStatus" -> {
                result.success(
                    mapOf(
                        "isAdvertising" to isAdvertising,
                        "subscribedCount" to getUniqueSubscribedCount()
                    )
                )
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != REQUEST_BLE_ADVERTISE_PERMS) return false
        val pending = pendingStartResult ?: return true
        pendingStartResult = null
        val allGranted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        if (allGranted) {
            startInternal(pendingDeviceName, pending)
        } else {
            emitStatus("Permission Bluetooth Advertise refusée")
            pending.error("PERMISSION_DENIED", "Permission Bluetooth Advertise refusée", null)
        }
        return true
    }

    private fun hasRequiredPermissions(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val adv = ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_ADVERTISE)
            val conn = ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_CONNECT)
            return adv == PackageManager.PERMISSION_GRANTED && conn == PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun handleStartBroadcast(deviceName: String, result: MethodChannel.Result) {
        if (!hasRequiredPermissions() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            pendingStartResult = result
            pendingDeviceName = deviceName
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(
                    Manifest.permission.BLUETOOTH_ADVERTISE,
                    Manifest.permission.BLUETOOTH_CONNECT
                ),
                REQUEST_BLE_ADVERTISE_PERMS
            )
            return
        }
        startInternal(deviceName, result)
    }

    @SuppressLint("MissingPermission")
    private fun startInternal(deviceName: String, result: MethodChannel.Result) {
        val manager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = manager?.adapter
        if (manager == null || adapter == null || !adapter.isEnabled) {
            result.error("BLE_UNAVAILABLE", "Bluetooth désactivé ou indisponible", null)
            return
        }
        val bleAdvertiser = adapter.bluetoothLeAdvertiser
        if (bleAdvertiser == null) {
            result.error("ADVERTISE_UNSUPPORTED", "Ce téléphone ne supporte pas le mode périphérique BLE", null)
            return
        }

        stopBroadcast()

        bluetoothManager = manager
        bluetoothAdapter = adapter
        advertiser = bleAdvertiser

        try {
            adapter.name = deviceName
        } catch (_: SecurityException) {
            // Certains constructeurs restreignent la modification du nom adaptateur
        }

        val server = manager.openGattServer(activity, gattServerCallback)
        if (server == null) {
            result.error("GATT_SERVER_ERROR", "Impossible d'ouvrir le serveur GATT", null)
            return
        }
        gattServer = server

        val service = BluetoothGattService(FTMS_SERVICE_UUID, BluetoothGattService.SERVICE_TYPE_PRIMARY)

        val dataChar = BluetoothGattCharacteristic(
            ROWER_DATA_CHAR_UUID,
            BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            0
        )
        val cccd = BluetoothGattDescriptor(
            CCCD_UUID,
            BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
        )
        cccd.value = BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
        dataChar.addDescriptor(cccd)
        service.addCharacteristic(dataChar)
        rowerDataChar = dataChar

        val statusChar = BluetoothGattCharacteristic(
            TRAINING_STATUS_CHAR_UUID,
            BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ
        )
        val statusCccd = BluetoothGattDescriptor(
            CCCD_UUID,
            BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
        )
        statusCccd.value = BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
        statusChar.addDescriptor(statusCccd)
        @Suppress("DEPRECATION")
        statusChar.value = lastTrainingStatusBytes
        service.addCharacteristic(statusChar)
        trainingStatusChar = statusChar

        val ctrlChar = BluetoothGattCharacteristic(
            CONTROL_POINT_CHAR_UUID,
            BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_INDICATE,
            BluetoothGattCharacteristic.PERMISSION_WRITE
        )
        val ctrlCccd = BluetoothGattDescriptor(
            CCCD_UUID,
            BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
        )
        ctrlCccd.value = BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
        ctrlChar.addDescriptor(ctrlCccd)
        service.addCharacteristic(ctrlChar)

        val added = server.addService(service)
        if (!added) {
            stopBroadcast()
            result.error("GATT_SERVICE_ERROR", "Impossible d'ajouter le service FTMS 0x1826", null)
            return
        }

        // Attendre onServiceAdded avant startAdvertising, et onStartSuccess/Failure avant result.success
        pendingDeviceName = deviceName
        pendingStartResult = result
        Log.d(TAG, "addService(0x1826) initiated, waiting for onServiceAdded...")
    }

    @SuppressLint("MissingPermission")
    private fun startAdvertisingNow() {
        val bleAdvertiser = advertiser ?: return
        val adapter = bluetoothAdapter

        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true)
            .build()

        // Paquet primaire (<= 21/31 octets) : UUID 0x1826 + Service Data "RR\x01" + Manufacturer Data 0xFFFF "RR\x01"
        // Garantit une identification 100% fiable côté Garmin même si l'OEM bloque le renommage Bluetooth du téléphone.
        val advData = AdvertiseData.Builder()
            .setIncludeDeviceName(false)
            .addServiceUuid(ParcelUuid(FTMS_SERVICE_UUID))
            .addServiceData(ParcelUuid(FTMS_SERVICE_UUID), ROWERRACE_SIGNATURE)
            .addManufacturerData(ROWERRACE_MANUFACTURER_ID, ROWERRACE_SIGNATURE)
            .build()

        val adapterNameBytes = try {
            (adapter?.name ?: "").toByteArray(Charsets.UTF_8).size
        } catch (_: SecurityException) {
            999
        }
        val includeNameInScanResponse = adapterNameBytes in 1..28
        val scanResponse = AdvertiseData.Builder()
            .setIncludeDeviceName(includeNameInScanResponse)
            .build()

        Log.d(TAG, "startAdvertising(includeNameInScanResp=$includeNameInScanResponse, adapterName=${adapter?.name})")
        bleAdvertiser.startAdvertising(settings, advData, scanResponse, advertiseCallback)
    }

    @SuppressLint("MissingPermission")
    fun stopBroadcast() {
        val pending = pendingStartResult
        pendingStartResult = null
        if (pending != null) {
            mainHandler.post { pending.success(false) }
        }
        try {
            advertiser?.stopAdvertising(advertiseCallback)
        } catch (_: Exception) {
        }
        try {
            gattServer?.clearServices()
            gattServer?.close()
        } catch (_: Exception) {
        }
        FtmsBroadcastForegroundService.stop(activity.applicationContext)
        gattServer = null
        rowerDataChar = null
        trainingStatusChar = null
        advertiser = null
        subscribedDevices.clear()
        statusSubscribedDevices.clear()
        isAdvertising = false
        emitStatus()
    }

    private fun getUniqueSubscribedCount(): Int {
        val addresses = HashSet<String>(subscribedDevices.keys)
        addresses.addAll(statusSubscribedDevices.keys)
        return addresses.size
    }

    @SuppressLint("MissingPermission")
    private fun notifyRowerData(bytes: ByteArray): Boolean {
        val server = gattServer ?: return false
        val char = rowerDataChar ?: return false
        if (subscribedDevices.isEmpty()) return false

        var sentAny = false
        for (device in subscribedDevices.values) {
            val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                server.notifyCharacteristicChanged(device, char, false, bytes) ==
                    BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                char.value = bytes
                @Suppress("DEPRECATION")
                server.notifyCharacteristicChanged(device, char, false)
            }
            if (ok) sentAny = true
        }
        return sentAny
    }

    @SuppressLint("MissingPermission")
    private fun notifyTrainingStatus(bytes: ByteArray): Boolean {
        val server = gattServer ?: return false
        val char = trainingStatusChar ?: return false
        @Suppress("DEPRECATION")
        char.value = bytes
        if (statusSubscribedDevices.isEmpty()) return false

        var sentAny = false
        for (device in statusSubscribedDevices.values) {
            val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                server.notifyCharacteristicChanged(device, char, false, bytes) ==
                    BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                server.notifyCharacteristicChanged(device, char, false)
            }
            if (ok) sentAny = true
        }
        return sentAny
    }

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings?) {
            Log.d(TAG, "onStartSuccess: advertising active")
            isAdvertising = true
            FtmsBroadcastForegroundService.start(activity.applicationContext)
            emitStatus()
            val pending = pendingStartResult
            pendingStartResult = null
            if (pending != null) {
                mainHandler.post { pending.success(true) }
            }
        }

        override fun onStartFailure(errorCode: Int) {
            Log.e(TAG, "onStartFailure: errorCode=$errorCode")
            isAdvertising = false
            emitStatus("Échec advertising BLE (code $errorCode)")
            val pending = pendingStartResult
            pendingStartResult = null
            if (pending != null) {
                mainHandler.post {
                    pending.error("ADVERTISE_FAILED", "Échec advertising BLE (code $errorCode)", null)
                }
            }
        }
    }

    private val gattServerCallback = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService) {
            Log.d(TAG, "onServiceAdded: uuid=${service.uuid}, status=$status")
            mainHandler.post {
                if (status == BluetoothGatt.GATT_SUCCESS) {
                    startAdvertisingNow()
                } else {
                    val pending = pendingStartResult
                    pendingStartResult = null
                    stopBroadcast()
                    pending?.error("GATT_SERVICE_ERROR", "Échec ajout service FTMS (status $status)", null)
                }
            }
        }

        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            Log.d(TAG, "onConnectionStateChange: device=${device.address}, status=$status, newState=$newState")
            if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                subscribedDevices.remove(device.address)
                statusSubscribedDevices.remove(device.address)
                emitStatus()
            }
        }

        @SuppressLint("MissingPermission")
        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic
        ) {
            if (characteristic.uuid == TRAINING_STATUS_CHAR_UUID) {
                val payload = lastTrainingStatusBytes
                val slice = if (offset >= payload.size) ByteArray(0) else payload.copyOfRange(offset, payload.size)
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, slice)
            } else {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, offset, null)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onDescriptorReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            descriptor: BluetoothGattDescriptor
        ) {
            if (descriptor.uuid == CCCD_UUID) {
                val isSub = when (descriptor.characteristic?.uuid) {
                    ROWER_DATA_CHAR_UUID -> subscribedDevices.containsKey(device.address)
                    TRAINING_STATUS_CHAR_UUID -> statusSubscribedDevices.containsKey(device.address)
                    else -> false
                }
                val value = if (isSub) {
                    BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                } else {
                    BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
                }
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
            } else {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, offset, null)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onDescriptorWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray?
        ) {
            if (descriptor.uuid == CCCD_UUID) {
                val enabled = value != null && value.isNotEmpty() &&
                    (value[0].toInt() and 0x03) != 0
                val charUuid = descriptor.characteristic?.uuid
                Log.d(TAG, "onDescriptorWriteRequest: device=${device.address}, char=$charUuid, enabled=$enabled")
                if (charUuid == ROWER_DATA_CHAR_UUID) {
                    if (enabled) {
                        subscribedDevices[device.address] = device
                    } else {
                        subscribedDevices.remove(device.address)
                    }
                    emitStatus()
                } else if (charUuid == TRAINING_STATUS_CHAR_UUID) {
                    if (enabled) {
                        statusSubscribedDevices[device.address] = device
                    } else {
                        statusSubscribedDevices.remove(device.address)
                    }
                    emitStatus()
                }
                if (responseNeeded) {
                    gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
                }
                if (enabled && charUuid == TRAINING_STATUS_CHAR_UUID) {
                    mainHandler.postDelayed({ notifyTrainingStatus(lastTrainingStatusBytes) }, 120L)
                }
            } else if (responseNeeded) {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, offset, null)
            }
        }

        @SuppressLint("MissingPermission")
        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray?
        ) {
            if (responseNeeded) {
                gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
            }
        }
    }

    private fun emitStatus(error: String? = null) {
        val payload = hashMapOf<String, Any?>(
            "isAdvertising" to isAdvertising,
            "subscribedCount" to getUniqueSubscribedCount(),
            "error" to error
        )
        mainHandler.post {
            eventSink?.success(payload)
        }
    }
}
