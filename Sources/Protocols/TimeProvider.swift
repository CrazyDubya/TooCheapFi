import Foundation

/// Supplies the current time, so that time-dependent logic can be tested deterministically
public protocol TimeProvider {
    var now: Date { get }
}

/// Default implementation using system time
public struct SystemTimeProvider: TimeProvider {
    public init() {}
    public var now: Date { Date() }
}
