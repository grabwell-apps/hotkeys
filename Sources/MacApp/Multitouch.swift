import Foundation
import HotkeyCore

/// Finger positions from trackpads and the Magic Mouse (M12).
///
/// macOS has no public way to read raw touches, so this uses Apple's private MultitouchSupport framework, which the
/// user accepted for M12. It is loaded at run time: if a macOS update removes or changes it, gestures stop and the
/// Trackpad settings say so; nothing else in the app depends on it. The finger record layout below is the one
/// documented by open-source projects that read the same framework; it is read field by field from bytes.
final class Multitouch {
    static let shared = Multitouch()

    typealias DeviceRef = UnsafeMutableRawPointer
    typealias FrameCallback = @convention(c) (DeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (DeviceRef, FrameCallback) -> Void
    private typealias Start = @convention(c) (DeviceRef, Int32) -> Int32
    private typealias Stop = @convention(c) (DeviceRef) -> Int32
    private typealias IsBuiltIn = @convention(c) (DeviceRef) -> Bool
    private typealias FamilyID = @convention(c) (DeviceRef, UnsafeMutablePointer<Int32>) -> Int32

    private var createList: CreateList?
    private var register: Register?
    private var unregister: Register?
    private var startDevice: Start?
    private var stopDevice: Stop?
    private var isBuiltIn: IsBuiltIn?
    private var familyID: FamilyID?
    private var list: CFArray?
    /// Device pointer → (our number, kind). Written before devices start, only read afterwards.
    private var kinds: [Int: (Int, TouchDeviceKind)] = [:]
    private(set) var running = false
    private(set) var devices: [TouchDeviceKind] = []
    /// Called on the main thread with every frame.
    var onFrame: ((TouchFrame) -> Void)?

    /// Whether the framework could be loaded and has what we use.
    private(set) lazy var available: Bool = load()

    private func load() -> Bool {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW) else { return false }
        func sym<T>(_ name: String, _: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: T.self) } }
        createList = sym("MTDeviceCreateList", CreateList.self)
        register = sym("MTRegisterContactFrameCallback", Register.self)
        unregister = sym("MTUnregisterContactFrameCallback", Register.self)
        startDevice = sym("MTDeviceStart", Start.self)
        stopDevice = sym("MTDeviceStop", Stop.self)
        isBuiltIn = sym("MTDeviceIsBuiltIn", IsBuiltIn.self)
        familyID = sym("MTDeviceGetFamilyID", FamilyID.self)
        return createList != nil && register != nil && startDevice != nil && stopDevice != nil
    }

    /// Family numbers the devices report (hypothesis from public sources: Magic Mouse 112–113, Magic Trackpad 128–130).
    private func kind(_ d: DeviceRef) -> TouchDeviceKind {
        var fam: Int32 = 0
        _ = familyID?(d, &fam)
        if [112, 113].contains(fam) { return .magicMouse }
        if isBuiltIn?(d) == true { return .builtIn }
        if (128...130).contains(fam) { return .magicTrackpad }
        return .other
    }

    /// How many surfaces are connected now (to notice one being added or removed).
    func deviceCount() -> Int {
        guard available, let l = createList?()?.takeRetainedValue() else { return 0 }
        return CFArrayGetCount(l)
    }

    @discardableResult
    func start() -> Bool {
        guard !running, available, let create = createList, let reg = register, let st = startDevice,
              let l = create()?.takeRetainedValue() else { return running }
        list = l
        var table: [Int: (Int, TouchDeviceKind)] = [:]
        var refs: [DeviceRef] = []
        for i in 0..<CFArrayGetCount(l) {
            guard let raw = CFArrayGetValueAtIndex(l, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: raw)
            table[Int(bitPattern: d)] = (i, kind(d))
            refs.append(d)
        }
        // The table is complete before any device starts calling back from its own thread.
        kinds = table
        devices = refs.compactMap { table[Int(bitPattern: $0)]?.1 }
        for d in refs {
            reg(d, multitouchFrame)
            _ = st(d, 0)
        }
        running = true
        return true
    }

    func stop() {
        guard running, let l = list else { running = false; return }
        for i in 0..<CFArrayGetCount(l) {
            guard let raw = CFArrayGetValueAtIndex(l, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: raw)
            unregister?(d, multitouchFrame)
            _ = stopDevice?(d)
        }
        list = nil
        running = false
    }

    /// On the framework's own thread: copy the fingers out, then go to the main thread.
    fileprivate func received(_ device: DeviceRef?, _ data: UnsafeMutableRawPointer?, _ count: Int32, _ time: Double) {
        guard let data, let device else { return }
        let (num, kind) = kinds[Int(bitPattern: device)] ?? (0, .other)
        var touches: [Touch] = []
        let stride = 96
        for i in 0..<Int(max(0, min(count, 20))) {
            let p = UnsafeRawPointer(data).advanced(by: i * stride)
            let state = p.load(fromByteOffset: 20, as: Int32.self)
            // 3 making contact, 4 touching, 5 breaking contact; hovering and leaving don't count.
            guard (3...5).contains(state) else { continue }
            let id = Int(p.load(fromByteOffset: 16, as: Int32.self))
            let x = Double(p.load(fromByteOffset: 32, as: Float.self))
            let y = Double(p.load(fromByteOffset: 36, as: Float.self))
            let total = Double(p.load(fromByteOffset: 48, as: Float.self))
            let major = Double(p.load(fromByteOffset: 60, as: Float.self))
            // The framework's y grows upwards; ours grows downwards, like the screen.
            touches.append(Touch(id: id, x: min(max(x, 0), 1), y: 1 - min(max(y, 0), 1), size: major, pressure: total))
        }
        let frame = TouchFrame(device: num, kind: kind, time: ProcessInfo.processInfo.systemUptime, touches: touches)
        DispatchQueue.main.async { [weak self] in self?.onFrame?(frame) }
    }
}

private let multitouchFrame: Multitouch.FrameCallback = { device, data, count, time, _ in
    Multitouch.shared.received(device, data, count, time)
    return 0
}
