enum ContactFrame {
    case lifted
    case ambiguous
    case contact(identifier: Int32, x: Float, y: Float, began: Bool)
}

struct TrackpadTracking {
    private enum Session {
        case armed
        case tracking(Int32)
        case cancelled
    }

    private let minimumY: Float
    private let controlCount: Int
    private var session = Session.armed
    private var observedLift = false
    private(set) var selection: Int?
    private(set) var position: Float?

    init(topFraction: Float, controlCount: Int) {
        minimumY = 1 - topFraction
        self.controlCount = controlCount
    }

    mutating func receive(_ frame: ContactFrame) {
        switch frame {
        case .lifted:
            observedLift = true
            session = .armed
            selection = nil
            position = nil
        case .ambiguous:
            cancel()
        case let .contact(identifier, x, y, began):
            guard (0...1).contains(x), (0...1).contains(y), controlCount > 0 else {
                cancel()
                return
            }
            switch session {
            case .armed:
                guard began || observedLift, y >= minimumY else {
                    cancel()
                    return
                }
                session = .tracking(identifier)
            case let .tracking(previousIdentifier):
                guard previousIdentifier == identifier else {
                    cancel()
                    return
                }
            case .cancelled:
                return
            }
            selection = min(Int(x * Float(controlCount)), controlCount - 1)
            position = x
        }
    }

    private mutating func cancel() {
        session = .cancelled
        observedLift = false
        selection = nil
        position = nil
    }
}
