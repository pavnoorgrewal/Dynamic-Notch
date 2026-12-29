import AppKit
import AudioToolbox
import CoreAudio
import Darwin
import IOKit.ps
import SwiftUI

struct OutputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
    var transport: UInt32 = 0

    var symbol: String {
        if name.localizedCaseInsensitiveContains("AirPods") { return "airpods" }
        if name.localizedCaseInsensitiveContains("headphone") { return "headphones" }
        if name.localizedCaseInsensitiveContains("MacBook") { return "laptopcomputer" }
        if name.localizedCaseInsensitiveContains("iPhone") { return "iphone" }
        switch transport {
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "speaker.wave.2"
        default: return "hifispeaker"
        }
    }
}

struct SystemStats {
    struct Battery: Equatable {
        let percent: Int
        let charging: Bool
        let externalPower: Bool
    }

    let battery: Battery?
    let freeStorage: Int64?
    let memoryInUse: UInt64?
    let cpuTicks: CPUTicks?
    let network: NetworkTicks?

    static func read() -> SystemStats {
        let disk = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return SystemStats(battery: readBattery(), freeStorage: disk?.volumeAvailableCapacityForImportantUsage,
                           memoryInUse: usedMemory(), cpuTicks: CPUTicks.read(), network: NetworkTicks.read())
    }

    static func usedMemory() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(CPUTicks.host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return min(pages * UInt64(vm_kernel_page_size), ProcessInfo.processInfo.physicalMemory)
    }

    static func readBattery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return Battery(percent: min(100, max(0, Int((Double(current) / Double(maximum) * 100).rounded()))),
                           charging: details[kIOPSIsChargingKey] as? Bool == true,
                           externalPower: details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

struct NetworkTicks {
    let received: UInt64
    let sent: UInt64
    let uptime: TimeInterval

    static func read() -> Self? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var current: UnsafeMutablePointer<ifaddrs>? = interfaces
        while let entry = current {
            let value = entry.pointee
            current = value.ifa_next
            guard value.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  value.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let stats = value.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            received += UInt64(stats.ifi_ibytes)
            sent += UInt64(stats.ifi_obytes)
        }
        return Self(received: received, sent: sent, uptime: ProcessInfo.processInfo.systemUptime)
    }

    func speed(since old: Self) -> (received: Int64, sent: Int64)? {
        let elapsed = uptime - old.uptime
        guard elapsed > 0, sent >= old.sent, received >= old.received else { return nil }
        return (Int64(Double(received - old.received) / elapsed), Int64(Double(sent - old.sent) / elapsed))
    }
}

struct CPUTicks {
    static let host = mach_host_self()
    private let ticks: [UInt32]

    static func read() -> CPUTicks? {
        var stats = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = stats.cpu_ticks
        return CPUTicks(ticks: [ticks.0, ticks.1, ticks.2, ticks.3])
    }

    func usage(since previous: CPUTicks) -> Int? {
        let changes = zip(ticks, previous.ticks).map { UInt64($0 &- $1) }
        let total = changes.reduce(0, +)
        guard total > 0 else { return nil }
        return Int((Double(total - changes[Int(CPU_STATE_IDLE)]) / Double(total) * 100).rounded())
    }
}

enum AudioSettings {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func outputs() -> [OutputDevice] {
        var address = property(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        guard !devices.isEmpty else { return [] }
        let result = devices.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, $0.baseAddress!)
        }
        guard result == noErr else { return [] }
        return devices.prefix(Int(size) / MemoryLayout<AudioDeviceID>.stride).compactMap { id in
            var streamAddress = property(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streamAddress, 0, nil, &streamSize) == noErr,
                  streamSize > 0,
                  read(id, property(kAudioDevicePropertyDeviceIsAlive), initial: UInt32(0)) == 1,
                  read(id, property(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioDevicePropertyScopeOutput),
                       initial: UInt32(0)) == 1, let name = name(of: id) else { return nil }
            let transport = read(id, property(kAudioDevicePropertyTransportType), initial: UInt32(0)) ?? 0
            return OutputDevice(id: id, name: name, transport: transport)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func currentOutput() -> AudioDeviceID {
        read(system, property(kAudioHardwarePropertyDefaultOutputDevice), initial: AudioDeviceID(0)) ?? 0
    }

    @discardableResult static func select(_ id: AudioDeviceID) -> Bool {
        write(system, property(kAudioHardwarePropertyDefaultOutputDevice), value: id)
    }

    static func volume(on id: AudioDeviceID) -> Double? {
        guard let address = volumeAddress(for: id),
              let volume = read(id, address, initial: Float32(0)), volume.isFinite else { return nil }
        return Double(min(1, max(0, volume)))
    }

    @discardableResult static func setVolume(_ value: Double, on id: AudioDeviceID) -> Bool {
        guard value.isFinite, let address = volumeAddress(for: id) else { return false }
        return write(id, address, value: Float32(min(1, max(0, value))))
    }

    private static let outputMute = property(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)

    static func muted(on id: AudioDeviceID) -> Bool? {
        guard isSettable(outputMute, on: id) else { return nil }
        return read(id, outputMute, initial: UInt32(0)).map { $0 != 0 }
    }

    static func setMuted(_ muted: Bool, on id: AudioDeviceID) -> Bool {
        write(id, outputMute, value: UInt32(muted ? 1 : 0))
    }

    /// Listen only while the picker is visible. Rebind device-specific properties on route changes.
    static func changes(for selected: AudioDeviceID) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let listener: AudioObjectPropertyListenerBlock = { _, _ in continuation.yield(()) }
            let queue = DispatchQueue.main
            var properties = [(system, property(kAudioHardwarePropertyDevices)),
                              (system, property(kAudioHardwarePropertyDefaultOutputDevice))]
            if selected != 0 {
                properties += [(selected, outputVolume), (selected, mainVolume), (selected, outputMute),
                               (selected, property(kAudioDevicePropertyDeviceIsAlive))]
            }
            let observed = properties.filter { id, address in
                var address = address
                return AudioObjectAddPropertyListenerBlock(id, &address, queue, listener) == noErr
            }
            continuation.onTermination = { _ in
                for (id, var address) in observed {
                    AudioObjectRemovePropertyListenerBlock(id, &address, queue, listener)
                }
            }
            continuation.yield(())
        }
    }

    private static var outputVolume: AudioObjectPropertyAddress {
        property(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    }

    private static var mainVolume: AudioObjectPropertyAddress {
        property(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput)
    }

    private static func volumeAddress(for device: AudioDeviceID) -> AudioObjectPropertyAddress? {
        [outputVolume, mainVolume].first { isSettable($0, on: device) }
    }

    private static func isSettable(_ property: AudioObjectPropertyAddress, on device: AudioDeviceID) -> Bool {
        guard device != 0 else { return false }
        var address = property
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private static func name(of id: AudioDeviceID) -> String? {
        var address = property(kAudioObjectPropertyName)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        let result = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, UnsafeMutableRawPointer($0))
        }
        return result == noErr ? value?.takeRetainedValue() as String? : nil
    }

    private static func property(_ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: T) -> T? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!)
        }
        return result == noErr ? value : nil
    }

    private static func write<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, value: T) -> Bool {
        var address = address
        var value = value
        return withUnsafeBytes(of: &value) {
            AudioObjectSetPropertyData(object, &address, 0, nil, UInt32($0.count), $0.baseAddress!) == noErr
        }
    }
}

struct SystemView: View {
    let showsCamera: Bool
    let showsWeather: Bool
    let open: (NotchDetail) -> Void
    @State private var stats: SystemStats?
    @State private var cpu: Int?
    @State private var network: (received: Int64, sent: Int64)?
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: NotchDesign.widgetSpacing) {
            VStack(alignment: .leading, spacing: 10) {
                if let battery = stats?.battery {
                    measure("Battery", symbol: battery.charging ? "bolt.fill" : "battery.75percent",
                            percent: battery.percent, color: battery.percent <= 20 && !battery.externalPower ? NotchDesign.timer : NotchDesign.system)
                }
                if let cpu {
                    measure("CPU load", symbol: "cpu", percent: cpu,
                            color: cpu > 85 ? NotchDesign.calendar : accent)
                } else {
                    metric("CPU load", value: "—", icon: "cpu")
                }
                if let free = stats?.freeStorage {
                    metric("Free storage", value: bytes(free), icon: "internaldrive")
                }
                if let used = stats?.memoryInUse {
                    metric("Memory in use", value: bytes(Int64(used)), icon: "memorychip")
                }
                if let network {
                    metric("Network ↓ / ↑", value: "\(bytes(network.received))/s · \(bytes(network.sent))/s", icon: "network")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dynamicNotchCard()

            VStack(spacing: 7) {
                shortcut("Sound Output", symbol: "speaker.wave.2", detail: .systemSound)
                if showsWeather { shortcut("Weather", symbol: "cloud.sun", detail: .systemWeather) }
                shortcut("Apps", symbol: "square.grid.2x2", detail: .systemApps)
                if showsCamera { shortcut("Camera", symbol: "camera", detail: .systemCamera) }
            }
            .frame(width: 130)
        }
        .task {
            while !Task.isCancelled {
                let next = await Task.detached(priority: .utility) { SystemStats.read() }.value
                guard !Task.isCancelled else { return }
                if let previous = stats?.cpuTicks { cpu = next.cpuTicks?.usage(since: previous) }
                if let previous = stats?.network { network = next.network?.speed(since: previous) }
                stats = next
                do { try await Task.sleep(for: .seconds(2)) }
                catch { return }
            }
        }
    }

    private func measure(_ name: String, symbol: String, percent: Int, color: Color) -> some View {
        VStack(spacing: 4) {
            metric(name, value: "\(percent)%", icon: symbol)
                .accessibilityHidden(true)
            GeometryReader { geometry in
                Capsule().fill(.white.opacity(0.10))
                    .overlay(alignment: .leading) {
                        Capsule().fill(color)
                            .frame(width: geometry.size.width * Double(max(0, min(100, percent))) / 100)
                    }
            }
            .frame(height: 4)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: percent)
            .accessibilityLabel(name)
            .accessibilityValue("\(percent) percent")
        }
    }

    private func shortcut(_ name: String, symbol: String, detail: NotchDetail) -> some View {
        Button { open(detail) } label: {
            Label(name, systemImage: symbol)
                .font(NotchDesign.caption)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .padding(.horizontal, 10)
                .notchGlass(in: Capsule(), interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(NotchButtonStyle(radius: 16))
    }

    private func metric(_ name: String, value: String, icon: String) -> some View {
        HStack {
            Label(name, systemImage: icon).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(NotchDesign.reading)
        }
        .font(NotchDesign.caption)
    }

    private func bytes(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}
