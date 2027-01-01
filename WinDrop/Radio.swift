import CoreBluetooth

/// Waits for the PC over Bluetooth. iOS wakes the app when the PC appears, even if it was removed from memory,
/// but not after the user swiped it away.
///
/// The PC appears only while it shares something, and Windows changes its Bluetooth address now and then. So the app
/// looks for it in two ways at once: a scan for its service, and a standing request to connect to the last address.
final class Radio: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let offer = CBUUID(string: "B3A40001-5D1C-4E0E-9D57-2F6A1C7E8B10")
    private static let answer = CBUUID(string: "B3A40002-5D1C-4E0E-9D57-2F6A1C7E8B10")

    /// The PC to look for. Nil while there is none.
    private var service: CBUUID?
    private let offered: (Data) -> Void
    private let signalled: () -> Void
    /// The PC stopped sharing (true), or the connection broke.
    private let gone: (Bool) -> Void
    private let changed: () -> Void
    private let log: (String) -> Void
    private var central: CBCentralManager!
    private var pc: CBPeripheral?
    private var offerPlace: CBCharacteristic?
    private var answerPlace: CBCharacteristic?
    /// How the PC was noticed this time: scan, reconnect or service.
    private var way = "reconnect"
    private var emptyFinds = 0

    /// Everything runs on the main queue. Only one may ever be made: iOS refuses Bluetooth to a second one with the same name.
    init(service: UUID, offered: @escaping (Data) -> Void, signalled: @escaping () -> Void, gone: @escaping (Bool) -> Void, changed: @escaping () -> Void, log: @escaping (String) -> Void) {
        self.service = CBUUID(nsuuid: service)
        self.offered = offered
        self.signalled = signalled
        self.gone = gone
        self.changed = changed
        self.log = log
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "windrop", CBCentralManagerOptionShowPowerAlertKey: true])
    }

    /// Why the PC can't be noticed, in words for the person.
    var problem: Lack? {
        switch central.state {
        case .unauthorized: Lack(title: "Bluetooth Isn't Allowed", detail: "Your PC can't be noticed.", button: "Settings", link: "app-settings:")
        case .poweredOff: Lack(title: "Bluetooth Is Off", detail: "Turn it on in Control Center.")
        case .unsupported: Lack(title: "No Bluetooth", detail: "This device can't notice your PC.")
        default: nil
        }
    }

    var canAnswer: Bool { answerPlace != nil && pc?.state == .connected }

    func send(_ data: Data) {
        guard let pc, let answerPlace else { return }
        pc.writeValue(data, for: answerPlace, type: .withResponse)
    }

    /// Lets go of the PC and waits for the next share.
    func release() {
        emptyFinds = 0
        (offerPlace, answerPlace) = (nil, nil)
        if let pc, pc.state == .connected { central.cancelPeripheralConnection(pc) } else { wait() }
    }

    /// Looks for another PC from now on, or for the same one with a new key.
    func listen(for new: UUID) {
        service = CBUUID(nsuuid: new)
        release()
    }

    func stop() {
        service = nil
        (offerPlace, answerPlace) = (nil, nil)
        guard central.state == .poweredOn else { return }
        central.stopScan()
        if let pc { central.cancelPeripheralConnection(pc) }
    }

    private func wait() {
        guard let service, central.state == .poweredOn else { return }
        // Starting anew matters: iOS reports each device only once for every scan.
        central.stopScan()
        central.scanForPeripherals(withServices: [service])
        if pc == nil, let text = UserDefaults.standard.string(forKey: "pc"), let id = UUID(uuidString: text) {
            pc = central.retrievePeripherals(withIdentifiers: [id]).first
            pc?.delegate = self
        }
        if let pc, pc.state == .disconnected {
            way = "reconnect"
            central.connect(pc)     // has no time limit
        }
    }

    // MARK: Finding the PC

    func centralManager(_ central: CBCentralManager, willRestoreState state: [String: Any]) {
        log("iOS started the app again for Bluetooth")
        pc = (state[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first
        pc?.delegate = self
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        log("Bluetooth: \(problem?.title ?? "state \(central.state.rawValue)")")
        changed()
        (offerPlace, answerPlace) = (nil, nil)
        guard central.state == .poweredOn else { return }
        wait()
        if let pc, pc.state == .connected { look(pc) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard service != nil else { return }
        log("found by scan, signal \(rssi)")
        way = "scan"
        if found.identifier != pc?.identifier {
            if let pc { central.cancelPeripheralConnection(pc) }
            pc = found
            found.delegate = self
        }
        if found.state == .connected { look(found) } else { central.connect(found) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard service != nil, peripheral.identifier == pc?.identifier else { return central.cancelPeripheralConnection(peripheral) }
        log("connected by \(way)")
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: "pc")
        look(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == pc?.identifier else { return }
        log("connecting failed: \(error?.localizedDescription ?? "no reason")")
        wait()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == pc?.identifier else { return }
        log("disconnected")
        (offerPlace, answerPlace) = (nil, nil)
        gone(false)
        wait()
    }

    // MARK: Reading the offer

    private func look(_ pc: CBPeripheral) {
        if let service { pc.discoverServices([service]) }
    }

    /// The PC's program was started or ended while the connection stayed.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidated: [CBService]) {
        guard peripheral.identifier == pc?.identifier else { return }
        log("the PC's services changed")
        (offerPlace, answerPlace) = (nil, nil)
        way = "service"
        wait()
        look(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service, peripheral.identifier == pc?.identifier else { return }
        if let found = peripheral.services?.first(where: { $0.uuid == service }) {
            return peripheral.discoverCharacteristics([Self.offer, Self.answer], for: found)
        }
        log("connected, but the PC isn't sharing")
        gone(true)
        // The scan has just seen the service, so this list is old. A new connection reads it again.
        if way == "scan", emptyFinds < 3 {
            emptyFinds += 1
            central.cancelPeripheralConnection(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        // An answer about the PC that was looked for before.
        guard service.uuid == self.service, peripheral.identifier == pc?.identifier else { return }
        answerPlace = service.characteristics?.first { $0.uuid == Self.answer }
        guard let place = service.characteristics?.first(where: { $0.uuid == Self.offer }) else { return log("the offer is missing") }
        offerPlace = place
        emptyFinds = 0
        central.stopScan()
        peripheral.setNotifyValue(true, for: place)
        peripheral.readValue(for: place)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral.identifier == pc?.identifier, characteristic.uuid == Self.offer else { return }
        if let error { return log("reading failed: \(error.localizedDescription)") }
        guard let data = characteristic.value else { return }
        // Signals that keep the app awake have one byte, offers many.
        if data.count > 1 { offered(data) } else { signalled() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error { log("answering over Bluetooth failed: \(error.localizedDescription)") }
    }
}
