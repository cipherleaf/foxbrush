// Talks to macOS: trackpad touches, volume, screen and keyboard brightness, media keys.
// Touches and brightness use private Apple frameworks, so a macOS update can break them.
import AppKit
import CoreAudio
import AudioToolbox

private func symbol<T>(_ framework: String, _ name: String, as type: T.Type) -> T? {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/\(framework).framework/\(framework)", RTLD_LAZY),
          let sym = dlsym(handle, name) else { return nil }
    return unsafeBitCast(sym, to: type)
}

// MARK: - Trackpad

private typealias ContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

enum Trackpad {
    static var onFrame: (([Finger], Double) -> Void)?
    private static var devices: [UnsafeMutableRawPointer] = []

    /// Returns the number of trackpads being watched.
    static func start() -> Int {
        typealias List = @convention(c) () -> Unmanaged<CFArray>?
        typealias Register = @convention(c) (UnsafeMutableRawPointer, ContactCallback) -> Void
        typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
        let lib = "MultitouchSupport"
        guard let list = symbol(lib, "MTDeviceCreateList", as: List.self),
              let register = symbol(lib, "MTRegisterContactFrameCallback", as: Register.self),
              let run = symbol(lib, "MTDeviceStart", as: Start.self),
              let array = list()?.takeRetainedValue() else { return 0 }
        _ = Unmanaged.passRetained(array)   // keeps the devices alive
        for i in 0..<CFArrayGetCount(array) {
            let device = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(array, i)!)
            register(device) { _, touches, count, time, _ in
                var fingers: [Finger] = []
                for i in 0..<Int(count) {
                    // Each touch record is 96 bytes: id at 16, state at 20, normalized x/y at 32/36.
                    let t = touches! + i * 96
                    let state = t.load(fromByteOffset: 20, as: Int32.self)
                    guard state == 3 || state == 4 else { continue }
                    fingers.append(Finger(id: Int(t.load(fromByteOffset: 16, as: Int32.self)),
                                          x: Double(t.load(fromByteOffset: 32, as: Float.self)),
                                          y: Double(t.load(fromByteOffset: 36, as: Float.self))))
                }
                DispatchQueue.main.async { Trackpad.onFrame?(fingers, time) }
                return 0
            }
            run(device, 0)
            devices.append(device)
        }
        return devices.count
    }
}

// MARK: - Volume

enum Volume {
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static var device: AudioDeviceID {
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }
    static var level: Float? {
        get {
            var v = Float32(0), size = UInt32(4), a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr ? v : nil
        }
        set {
            guard var v = newValue else { return }
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v)
        }
    }
    static var muted: Bool {
        get {
            var v = UInt32(0), size = UInt32(4), a = address(kAudioDevicePropertyMute)
            AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v)
            return v != 0
        }
        set {
            var v = UInt32(newValue ? 1 : 0), a = address(kAudioDevicePropertyMute)
            AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v)
        }
    }
}

// MARK: - Screen brightness

enum Screen {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let get = symbol("DisplayServices", "DisplayServicesGetBrightness", as: Get.self)
    private static let set = symbol("DisplayServices", "DisplayServicesSetBrightness", as: Set.self)

    private static var display: CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }
    static var level: Float? {
        get {
            var v: Float = 0
            return get?(display, &v) == 0 ? v : nil
        }
        set { if let v = newValue { _ = set?(display, v) } }
    }
}

// MARK: - Keyboard backlight

@objc private protocol KeyboardClient {
    func copyKeyboardBacklightIDs() -> NSArray?
    func brightnessForKeyboard(_ id: UInt64) -> Float
    func setBrightness(_ value: Float, forKeyboard id: UInt64) -> Bool
}

enum Keyboard {
    private static let client: KeyboardClient? = {
        guard Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load() == true,
              let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return unsafeBitCast(type.init(), to: KeyboardClient.self)
    }()
    private static var id: UInt64? { (client?.copyKeyboardBacklightIDs()?.firstObject as? NSNumber)?.uint64Value }

    static var level: Float? {
        get { id.flatMap { client?.brightnessForKeyboard($0) } }
        set { if let v = newValue, let id { _ = client?.setBrightness(v, forKeyboard: id) } }
    }
}

// MARK: - Keys (needs Accessibility permission)

enum Keys {
    static func playPause() {
        for state in [0xA, 0xB] {   // key down, key up
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                               modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: (16 << 16) | (state << 8), data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
    /// Left or right arrow, which YouTube and most players use to seek.
    static func seek(_ direction: Int) {
        for down in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: direction > 0 ? 124 : 123, keyDown: down)?.post(tap: .cghidEventTap)
        }
    }
}
