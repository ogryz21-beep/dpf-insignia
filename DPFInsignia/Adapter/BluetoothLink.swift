import Combine
import CoreBluetooth
import Foundation

/// Połączenie Bluetooth z adapterem Vgate.
///
/// Po pierwszym udanym połączeniu aplikacja pamięta adapter i zostawia w systemie
/// stałą prośbę „połącz, gdy się pojawi”. iOS spełnia ją także wtedy, gdy aplikacja
/// jest w tle, a nawet gdy system wcześniej ją zamknął, żeby zwolnić pamięć.
@MainActor
final class BluetoothLink: NSObject, ObservableObject, ELMTransport {

    enum Event: Equatable { case off, noPermission, unsupported, searching, connecting, ready, lost }

    struct Adapter: Identifiable, Equatable {
        let id: UUID
        let name: String
        let looksLikeOBD: Bool
    }

    var onEvent: ((Event) -> Void)?
    var onReceive: ((String) -> Void)?

    @Published private(set) var found: [Adapter] = []
    @Published private(set) var currentName: String?

    private struct Channel {
        let notify: CBCharacteristic
        let write: CBCharacteristic
        let rank: Int
    }

    private static let restoreKey = "dpf-monitor-central"
    private static let savedAdapterKey = "adapterID"
    private static let savedNameKey = "adapterName"

    // Znane kanały adapterów Vgate i podobnych.
    private static let vgateService = CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2")
    private static let shortService = CBUUID(string: "18F0")
    private static let otherServices = [CBUUID(string: "FFF0"), CBUUID(string: "FFE0")]
    private static let ignoredServices = ["1800", "1801", "180A", "180F"].map { CBUUID(string: $0) }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var seen: [UUID: CBPeripheral] = [:]
    private var channels: [Channel] = []
    private var channelIndex = 0
    private var servicesLeft = 0
    private var wanted = false

    var savedID: UUID? {
        UserDefaults.standard.string(forKey: Self.savedAdapterKey).flatMap(UUID.init(uuidString:))
    }

    // MARK: - Sterowanie

    func start() {
        wanted = true
        if let central {
            if central.state == .poweredOn { connectOrSearch() }
            return
        }
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreKey]
        )
    }

    func stop() {
        wanted = false
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        reset()
    }

    /// Zapamiętuje adapter dopiero wtedy, gdy naprawdę odpowiedział jak ELM327.
    func rememberCurrent() {
        guard let peripheral else { return }
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.savedAdapterKey)
        UserDefaults.standard.set(currentName, forKey: Self.savedNameKey)
        central?.stopScan()
    }

    /// Zapomina adapter i szuka od nowa.
    func forgetAndSearch() {
        UserDefaults.standard.removeObject(forKey: Self.savedAdapterKey)
        UserDefaults.standard.removeObject(forKey: Self.savedNameKey)
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        reset()
        found = []
        start()
    }

    func connect(to adapter: Adapter) {
        guard let chosen = seen[adapter.id] else { return }
        if let peripheral, peripheral.identifier != chosen.identifier {
            central?.cancelPeripheralConnection(peripheral)
        }
        reset()
        connect(chosen)
    }

    private func reset() {
        peripheral = nil
        channels = []
        channelIndex = 0
        currentName = nil
    }

    private func connectOrSearch() {
        guard wanted, let central, central.state == .poweredOn else { return }
        if let peripheral {
            // Odzyskane po ponownym uruchomieniu aplikacji przez system.
            if peripheral.state == .connected {
                peripheral.discoverServices(nil)
            } else {
                connect(peripheral)
            }
            return
        }
        if let savedID, let known = central.retrievePeripherals(withIdentifiers: [savedID]).first {
            connect(known)
            return
        }
        onEvent?(.searching)
        central.scanForPeripherals(withServices: nil, options: nil)
    }

    private func connect(_ target: CBPeripheral) {
        peripheral = target
        target.delegate = self
        currentName = target.name ?? UserDefaults.standard.string(forKey: Self.savedNameKey)
        onEvent?(.connecting)
        // Ta prośba nie wygasa: iOS połączy się, gdy tylko adapter będzie w zasięgu.
        central?.connect(target, options: nil)
    }

    private static func looksLikeOBD(name: String, services: [CBUUID]) -> Bool {
        let lower = name.lowercased()
        let hints = ["vlink", "v-link", "vgate", "icar", "obd", "elm327"]
        return hints.contains { lower.contains($0) }
            || services.contains(vgateService)
            || services.contains(shortService)
    }

    // MARK: - Kanał do rozmowy

    func send(_ text: String) {
        guard let peripheral, channels.indices.contains(channelIndex) else { return }
        let target = channels[channelIndex].write
        let type: CBCharacteristicWriteType = target.properties.contains(.write) ? .withResponse : .withoutResponse
        let size = max(20, peripheral.maximumWriteValueLength(for: type))
        var rest = Data(text.utf8)
        while !rest.isEmpty {
            peripheral.writeValue(Data(rest.prefix(size)), for: target, type: type)
            rest = Data(rest.dropFirst(size))
        }
    }

    func useNextChannel() -> Bool {
        guard let peripheral, channelIndex + 1 < channels.count else { return false }
        peripheral.setNotifyValue(false, for: channels[channelIndex].notify)
        channelIndex += 1
        openChannel()
        return true
    }

    private func openChannel() {
        guard let peripheral, channels.indices.contains(channelIndex) else { return }
        let notify = channels[channelIndex].notify
        if notify.isNotifying {
            onEvent?(.ready)
        } else {
            peripheral.setNotifyValue(true, for: notify)
        }
    }

    private func findChannels(in peripheral: CBPeripheral) {
        var list: [Channel] = []
        for service in peripheral.services ?? [] where !Self.ignoredServices.contains(service.uuid) {
            let all = service.characteristics ?? []
            let listeners = all.filter { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
            let writers = all.filter { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
            for listener in listeners {
                // Najlepiej osobna cecha do pisania, a gdy jej nie ma, ta sama.
                guard let writer = writers.first(where: { $0.uuid != listener.uuid })
                        ?? writers.first(where: { $0.uuid == listener.uuid }) else { continue }
                let rank: Int
                if service.uuid == Self.vgateService {
                    rank = 0
                } else if service.uuid == Self.shortService {
                    rank = 1
                } else if Self.otherServices.contains(service.uuid) {
                    rank = 2
                } else {
                    rank = 3
                }
                list.append(Channel(notify: listener, write: writer, rank: rank))
            }
        }
        channels = list.sorted { $0.rank < $1.rank }
        channelIndex = 0
        openChannel()
    }

    // MARK: - Zdarzenia z systemu

    private func stateChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn: connectOrSearch()
        case .poweredOff: onEvent?(.off)
        case .unauthorized: onEvent?(.noPermission)
        case .unsupported: onEvent?(.unsupported)
        default: break
        }
    }

    private func discovered(_ target: CBPeripheral, advertisement: [String: Any]) {
        let name = (advertisement[CBAdvertisementDataLocalNameKey] as? String) ?? target.name ?? ""
        let services = (advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let match = Self.looksLikeOBD(name: name, services: services)
        guard match || !name.isEmpty else { return }

        seen[target.identifier] = target
        let adapter = Adapter(id: target.identifier, name: name.isEmpty ? "Adapter OBD" : name, looksLikeOBD: match)
        if let index = found.firstIndex(where: { $0.id == adapter.id }) {
            if found[index] != adapter { found[index] = adapter }
        } else {
            found.append(adapter)
        }
        if match, peripheral == nil {
            connect(target)
            currentName = adapter.name
        }
    }

    private func lost(_ target: CBPeripheral) {
        guard target.identifier == peripheral?.identifier else { return }
        channels = []
        channelIndex = 0
        onEvent?(.lost)
        guard wanted else { return }
        if savedID == target.identifier {
            connect(target)
        } else {
            // Nieznany adapter rozłączył się przed rozmową, więc szukamy dalej.
            reset()
            connectOrSearch()
        }
    }
}

// MARK: - CoreBluetooth (wszystkie wywołania przychodzą w kolejce głównej)

extension BluetoothLink: CBCentralManagerDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated { stateChanged(state) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            guard let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }
            restored.delegate = self
            peripheral = restored
            currentName = restored.name
            wanted = true
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated { discovered(peripheral, advertisement: advertisementData) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { lost(peripheral) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { lost(peripheral) }
    }
}

extension BluetoothLink: CBPeripheralDelegate {

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            let services = peripheral.services ?? []
            servicesLeft = services.count
            for service in services { peripheral.discoverCharacteristics(nil, for: service) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            servicesLeft -= 1
            if servicesLeft == 0 { findChannels(in: peripheral) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard channels.indices.contains(channelIndex),
                  channels[channelIndex].notify.uuid == characteristic.uuid else { return }
            if characteristic.isNotifying {
                onEvent?(.ready)
            } else if error != nil {
                _ = useNextChannel()
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        let text = String(decoding: value, as: UTF8.self)
        MainActor.assumeIsolated { onReceive?(text) }
    }
}
