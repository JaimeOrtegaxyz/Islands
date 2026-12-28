import AppKit
import IslandsCore

extension Notification.Name {
    static let settingsDidChange = Notification.Name("IslandsSettingsDidChange")
}

struct ModifierSet: OptionSet, Hashable {
    let rawValue: Int

    static let control = ModifierSet(rawValue: 1 << 0)
    static let option = ModifierSet(rawValue: 1 << 1)
    static let command = ModifierSet(rawValue: 1 << 2)
    static let shift = ModifierSet(rawValue: 1 << 3)

    static let orderedCases: [ModifierSet] = [.control, .option, .command, .shift]

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init(eventFlags: NSEvent.ModifierFlags) {
        var modifiers: ModifierSet = []
        let flags = eventFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control) {
            modifiers.insert(.control)
        }
        if flags.contains(.option) {
            modifiers.insert(.option)
        }
        if flags.contains(.command) {
            modifiers.insert(.command)
        }
        if flags.contains(.shift) {
            modifiers.insert(.shift)
        }
        self = modifiers
    }

    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) {
            flags.insert(.control)
        }
        if contains(.option) {
            flags.insert(.option)
        }
        if contains(.command) {
            flags.insert(.command)
        }
        if contains(.shift) {
            flags.insert(.shift)
        }
        return flags
    }

    var symbolString: String {
        guard !isEmpty else { return "None" }

        return Self.orderedCases.compactMap { modifier in
            guard contains(modifier) else { return nil }
            switch modifier {
            case .control: return "⌃"
            case .option: return "⌥"
            case .command: return "⌘"
            case .shift: return "⇧"
            default: return nil
            }
        }.joined()
    }

    var displayString: String {
        guard !isEmpty else { return "None" }

        return Self.orderedCases.compactMap { modifier in
            guard contains(modifier) else { return nil }
            switch modifier {
            case .control: return "Control"
            case .option: return "Option"
            case .command: return "Command"
            case .shift: return "Shift"
            default: return nil
            }
        }.joined(separator: " + ")
    }

    var isValidBaseShortcut: Bool {
        !isEmpty && rawValue != Self.all.rawValue
    }

    static var all: ModifierSet {
        [.control, .option, .command, .shift]
    }

    static func extraModifierOptions(excluding base: ModifierSet) -> [ModifierSet] {
        let available = orderedCases.filter { !base.contains($0) }
        guard !available.isEmpty else { return [] }

        var results: [ModifierSet] = []
        let combinations = 1 << available.count
        for rawMask in 1..<combinations {
            var option: ModifierSet = []
            for (index, modifier) in available.enumerated() where rawMask & (1 << index) != 0 {
                option.insert(modifier)
            }
            results.append(option)
        }

        return results.sorted {
            if $0.rawValue.nonzeroBitCount == $1.rawValue.nonzeroBitCount {
                return $0.rawValue < $1.rawValue
            }
            return $0.rawValue.nonzeroBitCount < $1.rawValue.nonzeroBitCount
        }
    }
}

struct AppSettingsSnapshot {
    var baseModifiers: ModifierSet
    var reverseCycleExtraModifiers: ModifierSet
    var centeredModeExtraModifiers: ModifierSet
    var snapProfile: SnapProfile
    var stackMarker: StackMarkerStyle
    var firstSnap: FirstSnap

    var reverseCycleModifiers: ModifierSet {
        baseModifiers.union(reverseCycleExtraModifiers)
    }

    var centeredModeModifiers: ModifierSet {
        baseModifiers.union(centeredModeExtraModifiers)
    }
}

final class SettingsStore {
    private enum Keys {
        static let baseModifiers = "baseModifiers"
        static let reverseCycleExtraModifiers = "reverseCycleExtraModifiers"
        static let centeredModeExtraModifiers = "centeredModeExtraModifiers"
        static let snapProfile = "snapProfile"
        static let stackMarker = "stackMarker"
        static let firstSnap = "firstSnap"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        registerDefaults()
        persist(snapshot)
    }

    var snapshot: AppSettingsSnapshot {
        let base = ModifierSet(rawValue: defaults.integer(forKey: Keys.baseModifiers))
        let reverse = ModifierSet(rawValue: defaults.integer(forKey: Keys.reverseCycleExtraModifiers))
        let centered = ModifierSet(rawValue: defaults.integer(forKey: Keys.centeredModeExtraModifiers))
        let snap = SnapProfile(rawValue: defaults.integer(forKey: Keys.snapProfile)) ?? .both
        let marker = StackMarkerStyle(rawValue: defaults.integer(forKey: Keys.stackMarker)) ?? .tabs
        let firstSnap = FirstSnap(rawValue: defaults.integer(forKey: Keys.firstSnap)) ?? .closest

        return normalizedSnapshot(
            baseModifiers: base,
            reverseCycleExtraModifiers: reverse,
            centeredModeExtraModifiers: centered,
            snapProfile: snap,
            stackMarker: marker,
            firstSnap: firstSnap
        )
    }

    func setBaseModifiers(_ modifiers: ModifierSet) {
        guard modifiers.isValidBaseShortcut else { return }
        var updated = snapshot
        updated.baseModifiers = modifiers
        persist(updated)
    }

    func setReverseCycleExtraModifiers(_ modifiers: ModifierSet) {
        var updated = snapshot
        updated.reverseCycleExtraModifiers = modifiers
        persist(updated)
    }

    func setCenteredModeExtraModifiers(_ modifiers: ModifierSet) {
        var updated = snapshot
        updated.centeredModeExtraModifiers = modifiers
        persist(updated)
    }

    func setSnapProfile(_ profile: SnapProfile) {
        var updated = snapshot
        updated.snapProfile = profile
        persist(updated)
    }

    func setStackMarker(_ style: StackMarkerStyle) {
        var updated = snapshot
        updated.stackMarker = style
        persist(updated)
    }

    func setFirstSnap(_ firstSnap: FirstSnap) {
        var updated = snapshot
        updated.firstSnap = firstSnap
        persist(updated)
    }

    func restoreDefaults() {
        persist(Self.defaultSnapshot)
    }

    private func registerDefaults() {
        defaults.register(defaults: [
            Keys.baseModifiers: Self.defaultSnapshot.baseModifiers.rawValue,
            Keys.reverseCycleExtraModifiers: Self.defaultSnapshot.reverseCycleExtraModifiers.rawValue,
            Keys.centeredModeExtraModifiers: Self.defaultSnapshot.centeredModeExtraModifiers.rawValue,
            Keys.snapProfile: Self.defaultSnapshot.snapProfile.rawValue,
            Keys.stackMarker: Self.defaultSnapshot.stackMarker.rawValue,
            Keys.firstSnap: Self.defaultSnapshot.firstSnap.rawValue,
        ])
    }

    private func persist(_ snapshot: AppSettingsSnapshot) {
        let normalized = normalizedSnapshot(
            baseModifiers: snapshot.baseModifiers,
            reverseCycleExtraModifiers: snapshot.reverseCycleExtraModifiers,
            centeredModeExtraModifiers: snapshot.centeredModeExtraModifiers,
            snapProfile: snapshot.snapProfile,
            stackMarker: snapshot.stackMarker,
            firstSnap: snapshot.firstSnap
        )

        defaults.set(normalized.baseModifiers.rawValue, forKey: Keys.baseModifiers)
        defaults.set(normalized.reverseCycleExtraModifiers.rawValue, forKey: Keys.reverseCycleExtraModifiers)
        defaults.set(normalized.centeredModeExtraModifiers.rawValue, forKey: Keys.centeredModeExtraModifiers)
        defaults.set(normalized.snapProfile.rawValue, forKey: Keys.snapProfile)
        defaults.set(normalized.stackMarker.rawValue, forKey: Keys.stackMarker)
        defaults.set(normalized.firstSnap.rawValue, forKey: Keys.firstSnap)

        NotificationCenter.default.post(name: .settingsDidChange, object: self)
    }

    private func normalizedSnapshot(
        baseModifiers: ModifierSet,
        reverseCycleExtraModifiers: ModifierSet,
        centeredModeExtraModifiers: ModifierSet,
        snapProfile: SnapProfile,
        stackMarker: StackMarkerStyle,
        firstSnap: FirstSnap
    ) -> AppSettingsSnapshot {
        // A stored value can carry bits this version doesn't know; on their own they would register
        // as no modifier at all, and take the bare arrow keys.
        let baseModifiers = baseModifiers.intersection(.all)
        let normalizedBase = baseModifiers.isValidBaseShortcut ? baseModifiers : Self.defaultSnapshot.baseModifiers
        let extraOptions = ModifierSet.extraModifierOptions(excluding: normalizedBase)

        let normalizedReverse = extraOptions.contains(reverseCycleExtraModifiers)
            ? reverseCycleExtraModifiers
            : Self.defaultReverseExtra(for: normalizedBase)

        let normalizedCentered = extraOptions.contains(centeredModeExtraModifiers)
            ? centeredModeExtraModifiers
            : Self.defaultCenteredExtra(for: normalizedBase)

        return AppSettingsSnapshot(
            baseModifiers: normalizedBase,
            reverseCycleExtraModifiers: normalizedReverse,
            centeredModeExtraModifiers: normalizedCentered,
            snapProfile: snapProfile,
            stackMarker: stackMarker,
            firstSnap: firstSnap
        )
    }

    private static let defaultSnapshot = AppSettingsSnapshot(
        baseModifiers: [.control, .option],
        reverseCycleExtraModifiers: [.shift],
        centeredModeExtraModifiers: [.command],
        snapProfile: .sixths,
        stackMarker: .tabs,
        firstSnap: .closest
    )

    private static func defaultReverseExtra(for base: ModifierSet) -> ModifierSet {
        let options = ModifierSet.extraModifierOptions(excluding: base)
        return options.first(where: { $0 == [.shift] })
            ?? options.first(where: { $0 == [.command] })
            ?? options.first
            ?? [.shift]
    }

    private static func defaultCenteredExtra(for base: ModifierSet) -> ModifierSet {
        let options = ModifierSet.extraModifierOptions(excluding: base)
        return options.first(where: { $0 == [.command] })
            ?? options.first(where: { $0 == [.shift] })
            ?? options.first
            ?? [.command]
    }
}
