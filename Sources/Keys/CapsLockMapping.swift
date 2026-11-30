import IOKit.hid

/// The HID usage map belongs to the keyboard. Keep the entries that Notch replaced, and leave other remaps intact.
enum CapsLockMapping {
    typealias Map = [[String: Int]]
    static let source = kIOHIDKeyboardModifierMappingSrcKey
    static let caps = 0x7_0000_0039
    static let hyper = [source: caps, kIOHIDKeyboardModifierMappingDstKey: 0x7_0000_006D]

    static func enabling(in map: Map) -> (updated: Map, original: Map)? {
        guard !map.contains(hyper) else { return nil }
        return (map.filter { $0[source] != caps } + [hyper], map.filter { $0[source] == caps })
    }

    static func restoring(_ original: Map, in map: Map) -> Map? {
        guard map.contains(hyper) else { return nil }
        let rest = map.filter { $0 != hyper }
        // Another utility may have supplied a new Caps Lock mapping since Notch started.
        return rest.contains { $0[source] == caps } ? rest : rest + original
    }
}
