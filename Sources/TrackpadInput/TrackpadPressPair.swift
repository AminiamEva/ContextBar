public struct TrackpadPressPair {
    private var number: Int64?
    public var isPaired: Bool { number != nil }

    public init() {}

    public mutating func begin(number: Int64) -> Bool {
        guard self.number == nil, number >= 0 else { return false }
        self.number = number
        return true
    }

    public func matches(number: Int64) -> Bool { self.number == number }

    public mutating func end(number: Int64) -> Bool {
        guard matches(number: number) else { return false }
        self.number = nil
        return true
    }
}
