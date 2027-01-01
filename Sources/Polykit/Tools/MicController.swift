import AppKit
import CoreAudio

/// Keeps the default input device on the one the user picked, and controls its mute and volume.
@MainActor
final class MicController {
    struct Device {
        let id: AudioObjectID
        let uid: String
        let name: String
    }

    private(set) var devices: [Device] = []
    private(set) var appsUsingMic: [String] = []
    var onChange: (() -> Void)?

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var observed = Set<AudioObjectID>()
    private var lastLock = -Double.infinity
    private var timer: Timer?

    var lockedUID: String? {
        get { UserDefaults.standard.string(forKey: "lockedMicUID") }
        set { UserDefaults.standard.set(newValue, forKey: "lockedMicUID"); refresh() }
    }

    var lockedName: String? { UserDefaults.standard.string(forKey: "lockedMicName") }

    var current: Device? {
        let id: AudioObjectID = read(system, address(kAudioHardwarePropertyDefaultInputDevice), 0)
        return devices.first { $0.id == id }
    }

    var isWaitingForLockedDevice: Bool {
        guard let uid = lockedUID else { return false }
        return !devices.contains { $0.uid == uid }
    }

    func start() {
        listenToSystem()
        // When coreaudiod restarts, every other listener is gone and has to be added again.
        var restarted = address(kAudioHardwarePropertyServiceRestarted)
        AudioObjectAddPropertyListenerBlock(system, &restarted, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.observed = []
                self?.listenToSystem()
                self?.scheduleRefresh()
            }
        }
        // Listeners do the work. The slow timer catches what macOS doesn't announce, such as an app
        // that was already playing sound joining a microphone that was already in use.
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh()
    }

    private func listenToSystem() {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice,
                         kAudioHardwarePropertyProcessObjectList] {
            listen(system, address(selector))
        }
    }

    func lock(_ device: Device) {
        UserDefaults.standard.set(device.name, forKey: "lockedMicName")
        lockedUID = device.uid
    }

    func refresh() {
        let deviceIDs = ids(system, address(kAudioHardwarePropertyDevices))
        let processIDs = ids(system, address(kAudioHardwarePropertyProcessObjectList))
        devices = inputDevices(deviceIDs)
        if let uid = lockedUID, let target = devices.first(where: { $0.uid == uid }), current?.id != target.id {
            // At most two writes a second, so another app that also sets the input can't cause a tight loop.
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastLock >= 0.5 {
                lastLock = now
                write(system, address(kAudioHardwarePropertyDefaultInputDevice), target.id)
            } else {
                scheduleRefresh(after: lastLock + 0.5 - now)
            }
        }
        for device in devices where !observed.contains(device.id) {
            listen(device.id, input(kAudioDevicePropertyMute))
            for element in 0...2 { listen(device.id, input(kAudioDevicePropertyVolumeScalar, UInt32(element))) }
            listen(device.id, address(kAudioDevicePropertyDeviceIsRunningSomewhere))
        }
        // IsRunningInput sends no notifications, IsRunning does.
        for id in processIDs where !observed.contains(id) { listen(id, address(kAudioProcessPropertyIsRunning)) }
        // Forget only objects that are gone. A device that briefly has no input keeps its listeners.
        observed.formUnion(devices.map(\.id) + processIDs)
        observed.formIntersection(deviceIDs + processIDs)
        appsUsingMic = findAppsUsingMic(processIDs)
        onChange?()
    }

    // MARK: Mute and volume

    var isMuted: Bool {
        guard let id = current?.id else { return false }
        if canSet(id, input(kAudioDevicePropertyMute)) {
            return read(id, input(kAudioDevicePropertyMute), UInt32(0)) != 0
        }
        return canChangeVolume && volume == 0
    }

    /// Returns the new state, or nil when this microphone can't be muted.
    func toggleMute() -> Bool? {
        guard let device = current else { return nil }
        let target = !isMuted
        let mute = input(kAudioDevicePropertyMute)
        if canSet(device.id, mute) {
            write(device.id, mute, UInt32(target ? 1 : 0))
        } else if canChangeVolume {
            let key = "volumeBeforeMute." + device.uid
            if target {
                UserDefaults.standard.set(volume, forKey: key)
                volume = 0
            } else {
                let saved = UserDefaults.standard.float(forKey: key)
                volume = saved > 0 ? saved : 0.7
            }
        } else {
            return nil
        }
        // Some drivers apply the change a moment after the write returns.
        for _ in 0..<10 where isMuted != target { usleep(20_000) }
        let result = isMuted
        onChange?()
        return result == target ? result : nil
    }

    private var volumeAddresses: [AudioObjectPropertyAddress] {
        guard let id = current?.id else { return [] }
        let main = input(kAudioDevicePropertyVolumeScalar)
        if canSet(id, main) { return [main] }
        return [1, 2].map { input(kAudioDevicePropertyVolumeScalar, $0) }.filter { canSet(id, $0) }
    }

    var canChangeVolume: Bool { !volumeAddresses.isEmpty }

    var volume: Float {
        get {
            // The loudest channel, so a microphone with one live channel never counts as muted.
            guard let id = current?.id else { return 0 }
            return volumeAddresses.map { read(id, $0, Float(0)) }.max() ?? 0
        }
        set {
            guard let id = current?.id else { return }
            for addr in volumeAddresses { write(id, addr, newValue) }
        }
    }

    // MARK: Lookup

    private func inputDevices(_ all: [AudioObjectID]) -> [Device] {
        all.compactMap { id in
            guard !ids(id, input(kAudioDevicePropertyStreams)).isEmpty,
                  read(id, input(kAudioDevicePropertyDeviceCanBeDefaultDevice), UInt32(1)) != 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName),
                  !uid.hasPrefix("CADefaultDeviceAggregate") else { return nil }
            return Device(id: id, uid: uid, name: name)
        }
    }

    private func findAppsUsingMic(_ processes: [AudioObjectID]) -> [String] {
        var names: [String] = []
        for process in processes {
            guard read(process, address(kAudioProcessPropertyIsRunningInput), UInt32(0)) != 0 else { continue }
            let bundle = string(process, kAudioProcessPropertyBundleID) ?? ""
            // "Hey Siri" listens all the time; showing it would make the alert useless.
            if bundle.hasPrefix("com.apple.CoreSpeech") || bundle.hasPrefix("com.apple.corespeech") { continue }
            let pid: pid_t = read(process, address(kAudioProcessPropertyPID), 0)
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? (bundle.isEmpty ? "Unknown app" : bundle)
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    // MARK: CoreAudio helpers

    private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func input(_ selector: AudioObjectPropertySelector, _ element: UInt32 = 0) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeInput, mElement: element)
    }

    private func listen(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) {
        var addr = addr
        guard AudioObjectHasProperty(id, &addr) else { return }
        AudioObjectAddPropertyListenerBlock(id, &addr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
    }

    private var refreshPending = false
    private func scheduleRefresh(after delay: Double = 0.05) {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.refreshPending = false
            self?.refresh()
        }
    }

    private func canSet(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var addr = addr
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &addr)
            && AudioObjectIsPropertySettable(id, &addr, &settable) == noErr && settable.boolValue
    }

    private func read<T: BitwiseCopyable>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ fallback: T) -> T {
        var addr = addr
        var value = fallback
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : fallback
    }

    private func write<T: BitwiseCopyable>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) {
        var addr = addr
        var value = value
        AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }

    private func ids(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var addr = addr
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
