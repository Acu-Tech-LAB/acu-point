import Foundation

/// One contiguous interval in the current model section, never a clinical needling depth.
public struct SectionLearningInterval: Identifiable, Sendable {
    public let id: String
    public let structureIndex: Int?
    public let startDepthMM: Double
    public let endDepthMM: Double
    /// `structure`, `unclassified`, `outside`, or `boundary`.
    public let classification: String
}

/// A sampled centre-column observation of exactly one immutable section revision.
public struct SectionLearningProfileResult: Sendable {
    public let revision: Int
    public let column: Int
    /// Actual horizontal offset of the sampled pixel centre from the scan centre.
    public let columnOffsetMM: Double
    public let intervals: [SectionLearningInterval]
    /// Outline intervals remain independent of filled owners, including sheet geometry.
    public let boundaryIntervals: [SectionLearningInterval]
}

public enum SectionLearningProfile {
    /// Samples the column nearest u = 0; an even column count deterministically uses the left one.
    /// These are one-pixel-wide model observations along the current probe depth axis. They do not
    /// assert textbook layer order, completeness of anatomy, or a safe/appropriate needling depth.
    /// Empty model space inside the body stays unclassified; it is never inferred to be fat/fascia.
    public static func analyze(frame: SectionFrame) -> SectionLearningProfileResult {
        let column = max(0, (frame.columns - 1) / 2)
        let offset = frame.columns > 0 ? (Double(column) + 0.5 - Double(frame.columns) / 2) * frame.mmPerPixel : 0
        guard frame.columns > 0, frame.rows > 0,
              frame.mmPerPixel.isFinite, frame.mmPerPixel > 0,
              frame.rows <= Int.max / frame.columns else {
            return .init(revision: frame.revision, column: column, columnOffsetMM: offset,
                         intervals: [], boundaryIntervals: [])
        }
        let pixelCount = frame.rows * frame.columns
        guard frame.owner.count == pixelCount, frame.insideBody.count == pixelCount,
              frame.line.count == pixelCount else {
            return .init(revision: frame.revision, column: column, columnOffsetMM: offset,
                         intervals: [], boundaryIntervals: [])
        }

        func interval(start: Int, end: Int, structure: Int?, classification: String) -> SectionLearningInterval {
            .init(id: "r\(frame.revision)-c\(column)-\(classification)-\(start)-\(end)-\(structure.map(String.init) ?? "none")",
                  structureIndex: structure, startDepthMM: Double(start) * frame.mmPerPixel,
                  endDepthMM: Double(end) * frame.mmPerPixel, classification: classification)
        }

        func sample(_ row: Int) -> (Int?, String) {
            let p = row * frame.columns + column
            if frame.owner[p] >= 0 { return (Int(frame.owner[p]), "structure") }
            return (nil, frame.insideBody[p] ? "unclassified" : "outside")
        }

        var intervals: [SectionLearningInterval] = []
        var start = 0
        var current = sample(0)
        for row in 1..<frame.rows {
            let next = sample(row)
            if next.0 != current.0 || next.1 != current.1 {
                intervals.append(interval(start: start, end: row, structure: current.0, classification: current.1))
                current = next
                start = row
            }
        }
        intervals.append(interval(start: start, end: frame.rows, structure: current.0, classification: current.1))

        var boundaries: [SectionLearningInterval] = []
        var boundaryStart = 0
        var boundaryOwner = frame.line[column]
        for row in 1...frame.rows {
            let next: Int32 = row == frame.rows ? -1 : frame.line[row * frame.columns + column]
            if next != boundaryOwner {
                if boundaryOwner >= 0 {
                    boundaries.append(interval(start: boundaryStart, end: row,
                                               structure: Int(boundaryOwner), classification: "boundary"))
                }
                boundaryOwner = next
                boundaryStart = row
            }
        }
        return .init(revision: frame.revision, column: column, columnOffsetMM: offset,
                     intervals: intervals, boundaryIntervals: boundaries)
    }
}
