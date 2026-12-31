import UIKit
import Flutter
import CoreBluetooth
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var ftmsPeripheral: FtmsBlePeripheralManager?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }

    if let controller = window?.rootViewController as? FlutterViewController {
      let peripheral = FtmsBlePeripheralManager()
      ftmsPeripheral = peripheral

      let methodChannel = FlutterMethodChannel(
        name: "com.connectiq.rowerrace/ftms_broadcaster",
        binaryMessenger: controller.binaryMessenger
      )
      methodChannel.setMethodCallHandler(peripheral.handleMethodCall)

      let eventChannel = FlutterEventChannel(
        name: "com.connectiq.rowerrace/ftms_broadcaster_events",
        binaryMessenger: controller.binaryMessenger
      )
      eventChannel.setStreamHandler(peripheral)
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

class FtmsBlePeripheralManager: NSObject, CBPeripheralManagerDelegate, FlutterStreamHandler {
  private let ftmsServiceUUID = CBUUID(string: "1826")
  private let rowerDataCharUUID = CBUUID(string: "2AD1")
  private let trainingStatusCharUUID = CBUUID(string: "2AD3")
  private let controlPointCharUUID = CBUUID(string: "2AD9")

  private var peripheralManager: CBPeripheralManager?
  private var rowerDataChar: CBMutableCharacteristic?
  private var trainingStatusChar: CBMutableCharacteristic?
  private var subscribedCentrals: [CBCentral] = []
  private var statusSubscribedCentrals: [CBCentral] = []
  private var lastTrainingStatusData: Data = Data([0x00, 0x01, 0x00, 0x00, 0x00, 0x00])
  private var pendingTrainingStatusRetry: Data?
  private var eventSink: FlutterEventSink?

  private var isAdvertising = false
  private var pendingStartResult: FlutterResult?
  private var desiredDeviceName = "RowerRace FTMS"

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.eventSink = events
    emitStatus()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    self.eventSink = nil
    return nil
  }

  func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "startBroadcast":
      let args = call.arguments as? [String: Any]
      let name = (args?["deviceName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      desiredDeviceName = (name?.isEmpty == false) ? name! : "RowerRace FTMS"
      startBroadcast(result: result)
    case "stopBroadcast":
      stopBroadcast()
      result(nil)
    case "updateRowerData":
      guard let args = call.arguments as? [String: Any],
            let typedData = args["data"] as? FlutterStandardTypedData else {
        result(false)
        return
      }
      result(notifyRowerData(typedData.data))
    case "updateRaceStatus":
      guard let args = call.arguments as? [String: Any],
            let typedData = args["data"] as? FlutterStandardTypedData else {
        result(false)
        return
      }
      lastTrainingStatusData = typedData.data
      result(notifyTrainingStatus(typedData.data))
    case "getStatus":
      result([
        "isAdvertising": isAdvertising,
        "subscribedCount": uniqueSubscribedCount()
      ])
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startBroadcast(result: @escaping FlutterResult) {
    if peripheralManager == nil {
      pendingStartResult = result
      peripheralManager = CBPeripheralManager(delegate: self, queue: nil)
      return
    }
    guard let manager = peripheralManager else {
      result(false)
      return
    }
    if manager.state == .poweredOn {
      setupServiceAndAdvertise(manager: manager)
      result(true)
    } else if manager.state == .unknown || manager.state == .resetting {
      pendingStartResult = result
    } else {
      result(FlutterError(code: "BLE_UNAVAILABLE", message: "Bluetooth iOS indisponible", details: nil))
    }
  }

  private func setupServiceAndAdvertise(manager: CBPeripheralManager) {
    manager.stopAdvertising()
    manager.removeAllServices()
    subscribedCentrals.removeAll()
    statusSubscribedCentrals.removeAll()
    pendingTrainingStatusRetry = nil

    let dataChar = CBMutableCharacteristic(
      type: rowerDataCharUUID,
      properties: [.notify],
      value: nil,
      permissions: [.readable]
    )
    let statusChar = CBMutableCharacteristic(
      type: trainingStatusCharUUID,
      properties: [.read, .notify],
      value: nil,
      permissions: [.readable]
    )
    let ctrlChar = CBMutableCharacteristic(
      type: controlPointCharUUID,
      properties: [.write, .indicate],
      value: nil,
      permissions: [.writeable]
    )

    let service = CBMutableService(type: ftmsServiceUUID, primary: true)
    service.characteristics = [dataChar, statusChar, ctrlChar]
    rowerDataChar = dataChar
    trainingStatusChar = statusChar

    manager.add(service)
    manager.startAdvertising([
      CBAdvertisementDataServiceUUIDsKey: [ftmsServiceUUID],
      CBAdvertisementDataLocalNameKey: desiredDeviceName
    ])
  }

  private func stopBroadcast() {
    peripheralManager?.stopAdvertising()
    peripheralManager?.removeAllServices()
    subscribedCentrals.removeAll()
    statusSubscribedCentrals.removeAll()
    pendingTrainingStatusRetry = nil
    rowerDataChar = nil
    trainingStatusChar = nil
    isAdvertising = false
    emitStatus()
  }

  private func uniqueSubscribedCount() -> Int {
    var ids = Set(subscribedCentrals.map { $0.identifier })
    for c in statusSubscribedCentrals {
      ids.insert(c.identifier)
    }
    return ids.count
  }

  private func notifyRowerData(_ data: Data) -> Bool {
    guard let manager = peripheralManager,
          let char = rowerDataChar,
          !subscribedCentrals.isEmpty else {
      return false
    }
    return manager.updateValue(data, for: char, onSubscribedCentrals: subscribedCentrals)
  }

  private func notifyTrainingStatus(_ data: Data) -> Bool {
    guard let manager = peripheralManager,
          let char = trainingStatusChar,
          !statusSubscribedCentrals.isEmpty else {
      return false
    }
    let ok = manager.updateValue(data, for: char, onSubscribedCentrals: statusSubscribedCentrals)
    if !ok {
      pendingTrainingStatusRetry = data
    } else {
      pendingTrainingStatusRetry = nil
    }
    return ok
  }

  func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
    switch peripheral.state {
    case .poweredOn:
      if let pending = pendingStartResult {
        pendingStartResult = nil
        setupServiceAndAdvertise(manager: peripheral)
        pending(true)
      }
    case .unauthorized, .poweredOff, .unsupported:
      isAdvertising = false
      emitStatus(error: "Bluetooth iOS non autorisé ou désactivé")
      if let pending = pendingStartResult {
        pendingStartResult = nil
        pending(FlutterError(code: "BLE_UNAVAILABLE", message: "Bluetooth iOS non autorisé ou désactivé", details: nil))
      }
    default:
      break
    }
  }

  func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
    if let err = error {
      isAdvertising = false
      emitStatus(error: err.localizedDescription)
    } else {
      isAdvertising = true
      emitStatus()
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
    if request.characteristic.uuid == trainingStatusCharUUID {
      if request.offset > lastTrainingStatusData.count {
        peripheral.respond(to: request, withResult: .invalidOffset)
        return
      }
      request.value = lastTrainingStatusData.subdata(in: request.offset..<lastTrainingStatusData.count)
      peripheral.respond(to: request, withResult: .success)
    } else {
      peripheral.respond(to: request, withResult: .attributeNotFound)
    }
  }

  func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
    if let pending = pendingTrainingStatusRetry {
      _ = notifyTrainingStatus(pending)
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
    if characteristic.uuid == rowerDataCharUUID &&
       !subscribedCentrals.contains(where: { $0.identifier == central.identifier }) {
      subscribedCentrals.append(central)
      emitStatus()
    } else if characteristic.uuid == trainingStatusCharUUID &&
              !statusSubscribedCentrals.contains(where: { $0.identifier == central.identifier }) {
      statusSubscribedCentrals.append(central)
      emitStatus()
      _ = notifyTrainingStatus(lastTrainingStatusData)
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
    if characteristic.uuid == rowerDataCharUUID {
      subscribedCentrals.removeAll { $0.identifier == central.identifier }
      emitStatus()
    } else if characteristic.uuid == trainingStatusCharUUID {
      statusSubscribedCentrals.removeAll { $0.identifier == central.identifier }
      emitStatus()
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
    for req in requests {
      peripheral.respond(to: req, withResult: .success)
    }
  }

  private func emitStatus(error: String? = nil) {
    let payload: [String: Any?] = [
      "isAdvertising": isAdvertising,
      "subscribedCount": uniqueSubscribedCount(),
      "error": error
    ]
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(payload)
    }
  }
}
