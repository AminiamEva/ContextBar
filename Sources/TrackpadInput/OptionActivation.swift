public struct OptionActivation {
    private var needsRelease = false
    public private(set) var isActive = false

    public init() {}

    public mutating func observe(optionHeld: Bool) -> Bool? {
        if !optionHeld {
            needsRelease = false
        }
        let next = optionHeld && !needsRelease
        guard next != isActive else { return nil }
        isActive = next
        return next
    }

    public mutating func reset(optionHeld: Bool) -> Bool? {
        needsRelease = optionHeld
        guard isActive else { return nil }
        isActive = false
        return false
    }
}
