import Foundation
import os

/// Signposts for Instruments plus one Console line per phase, so a device run can be read
/// in either tool: `subsystem:miyamotonao.acupoints category:Load`.
public enum LoadMetrics {
    private static let signposter = OSSignposter(subsystem: "miyamotonao.acupoints", category: "Load")
    private static let logger = Logger(subsystem: "miyamotonao.acupoints", category: "Load")
    private static let processStart = ContinuousClock.now

    public struct Span {
        fileprivate let name: StaticString
        fileprivate let state: OSSignpostIntervalState
        fileprivate let start: ContinuousClock.Instant
        public func end(_ detail: String = "") {
            LoadMetrics.signposter.endInterval(name, state)
            LoadMetrics.report("\(name)", since: start, detail: detail)
        }
    }

    /// Call first thing at launch; milestones are measured from here.
    public static func markProcessStart() { _ = processStart }

    public static func begin(_ name: StaticString) -> Span {
        Span(name: name, state: signposter.beginInterval(name), start: .now)
    }

    public static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let span = begin(name)
        defer { span.end() }
        return try body()
    }

    public static func milestone(_ name: StaticString) {
        signposter.emitEvent(name)
        report("\(name)", since: processStart, detail: "since launch")
    }

    private static func report(_ name: String, since start: ContinuousClock.Instant, detail: String) {
        let elapsed = start.duration(to: .now).components
        let ms = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
        logger.notice("\(name, privacy: .public): \(ms, format: .fixed(precision: 1), privacy: .public) ms \(detail, privacy: .public)")
    }
}
