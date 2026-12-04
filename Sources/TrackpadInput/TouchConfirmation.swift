public struct TouchConfirmation {
    private var consumedContact = false
    public private(set) var isReady = false

    public init() {}

    public mutating func updateContact(present: Bool) {
        if !present { consumedContact = false }
        isReady = present && !consumedContact
    }

    public mutating func confirm() -> Bool {
        guard isReady else { return false }
        isReady = false
        consumedContact = true
        return true
    }
}
