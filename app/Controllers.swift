// Finds the two controllers, keeps them connected and reports their buttons.
import CoreBluetooth

/// Shown in the window.
struct ControllerState: Equatable {
    var status = "scanning"  // off, scanning, connecting, connected, locked, resetting, disconnected
    var battery: Int?
    var pressed: Set<String> = []
}

private final class Controller {
    let side: Side
    var state = ControllerState()
    var peripheral: CBPeripheral?
    var input: CBCharacteristic?  // where commands are written
    var waitingFor: Set<CBUUID> = []  // notifications not active yet
    var lastPress = Date.distantPast
    var timer: Timer?  // connection timeout, then regular reset of the left controller

    init(_ side: Side) { self.side = side }
}

final class Controllers: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let events = CBUUID(string: "00000002-19ca-4651-86e5-fa29dcdd09d1")
    private static let input = CBUUID(string: "00000003-19ca-4651-86e5-fa29dcdd09d1")
    private static let answers = CBUUID(string: "00000004-19ca-4651-86e5-fa29dcdd09d1")
    /// The left controller goes silent about 50 s after connecting, without a word: restart it before.
    private static let leftResetInterval: TimeInterval = 40

    var onChange: ((Side, ControllerState) -> Void)?
    var onPress: ((Side, String) -> Void)?
    var onRelease: ((Side, String) -> Void)?  // also when the controller is lost

    private let controllers = Side.allCases.map(Controller.init)
    private var central: CBCentralManager!
    private var rescan: Timer?

    func start() {
        central = CBCentralManager(delegate: self, queue: nil)
        // a scan reports each controller once, so start it again from time to time
        rescan = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.scan() }
        rescan?.tolerance = 1
    }

    func state(of side: Side) -> ControllerState { self[side].state }

    private subscript(side: Side) -> Controller { controllers.first { $0.side == side }! }
    private func controller(of peripheral: CBPeripheral) -> Controller? { controllers.first { $0.peripheral === peripheral } }

    private func set(_ controller: Controller, _ change: (inout ControllerState) -> Void) {
        let old = controller.state
        change(&controller.state)
        for button in old.pressed.subtracting(controller.state.pressed).sorted() { onRelease?(controller.side, button) }
        if old != controller.state { onChange?(controller.side, controller.state) }
    }

    // MARK: connection

    private func scan() {
        guard central.state == .poweredOn else { return }
        central.stopScan()
        if controllers.contains(where: { $0.peripheral == nil }) { central.scanForPeripherals(withServices: nil) }
    }

    /// Forget the connection, then look for the controller again. A restarted one can come back as another device.
    private func lose(_ controller: Controller, status: String) {
        controller.timer?.invalidate()
        if let peripheral = controller.peripheral {
            peripheral.delegate = nil
            if central.state == .poweredOn { central.cancelPeripheralConnection(peripheral) }
        }
        controller.peripheral = nil
        controller.input = nil
        set(controller) { $0.status = status; $0.pressed = [] }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.scan() }
        if status == "resetting" {  // shown as connected in the window, unless it does not come back
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                if controller.state.status == "resetting", controller.peripheral == nil {
                    self?.set(controller) { $0.status = "disconnected" }
                }
            }
        }
    }

    private func reset(_ controller: Controller) {
        guard let peripheral = controller.peripheral, let input = controller.input else { return }
        Log.write("\(controller.side): restart")
        controller.timer?.invalidate()
        set(controller) { $0.status = "resetting" }
        peripheral.writeValue(Frame.reset, for: input, type: .withoutResponse)
        // the connection often ends by itself before that
        controller.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            self?.lose(controller, status: "resetting")
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Log.write("bluetooth state \(central.state.rawValue)")
        for controller in controllers {
            if central.state == .poweredOn {
                set(controller) { $0.status = "scanning" }
            } else {
                lose(controller, status: "off")
            }
        }
        scan()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let side = Side(manufacturerData: data), self[side].peripheral == nil else { return }
        let controller = self[side]
        Log.write("\(side): found, connecting")
        controller.peripheral = peripheral
        peripheral.delegate = self
        if controller.state.status != "resetting" { set(controller) { $0.status = "connecting" } }
        central.connect(peripheral)
        controller.timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            Log.write("\(side): no answer")
            self?.lose(controller, status: "scanning")
        }
        if controllers.allSatisfy({ $0.peripheral != nil }) { central.stopScan() }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        ended(peripheral, error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        ended(peripheral, error)
    }

    private func ended(_ peripheral: CBPeripheral, _ error: Error?) {
        guard let controller = controller(of: peripheral) else { return }
        Log.write("\(controller.side): connection ended \(error?.localizedDescription ?? "")")
        lose(controller, status: controller.state.status == "resetting" ? "resetting" : "disconnected")
    }

    // MARK: session

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        peripheral.services?.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let controller = controller(of: peripheral), let found = service.characteristics,
              let input = found.first(where: { $0.uuid == Self.input }) else { return }
        controller.input = input
        let sources = found.filter { [Self.events, Self.answers].contains($0.uuid) }
        controller.waitingFor = Set(sources.map(\.uuid))
        sources.forEach { peripheral.setNotifyValue(true, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let controller = controller(of: peripheral), let input = controller.input else { return }
        if let error { Log.write("\(controller.side): \(error.localizedDescription)"); return }  // the timeout starts again
        guard controller.waitingFor.remove(characteristic.uuid) != nil, controller.waitingFor.isEmpty else { return }
        controller.side.greeting.forEach { peripheral.writeValue($0, for: input, type: .withoutResponse) }
        Log.write("\(controller.side): connected")
        set(controller) { $0.status = "connected" }
        controller.timer?.invalidate()
        if controller.side == .left { scheduleReset(controller, in: Self.leftResetInterval) }
    }

    private func scheduleReset(_ controller: Controller, in delay: TimeInterval) {
        controller.timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            // not while its buttons are in use, but soon enough for a button held since a long time
            if controller.lastPress.timeIntervalSinceNow > (controller.state.pressed.isEmpty ? -1.5 : -6) {
                self?.scheduleReset(controller, in: 1)
            } else {
                self?.reset(controller)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let controller = controller(of: peripheral), let data = characteristic.value,
              let frame = Frame(data, from: controller.side) else { return }
        switch frame {
        case .stopped:
            Log.write("\(controller.side): locked")
            set(controller) { $0.status = "locked" }
            if controller.side == .left { reset(controller) }
        case .battery(let level):
            set(controller) { $0.battery = level }
        case .buttons(let pressed):
            if !pressed.isEmpty { controller.lastPress = Date() }
            for button in pressed.subtracting(controller.state.pressed).sorted() { onPress?(controller.side, button) }
            set(controller) { $0.pressed = pressed }
        }
    }
}
