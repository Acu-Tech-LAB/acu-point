import Foundation

public struct SectionGeometry: Sendable {
    public let contours: [SectionContour]
    public let filledRegions: [SectionFilledRegion]
    public let fillIssues: [SectionFillIssue]

    public init(contours: [SectionContour], fillResult: SectionFillResult) {
        self.contours = contours
        self.filledRegions = fillResult.regions
        self.fillIssues = fillResult.issues
    }
}

public enum SectionRasterError: Error, Equatable, Sendable {
    case invalidResolution
    case invalidPose
    case invalidGeometry
}

/// One immutable raster result derived from the same physical plane and pose revision.
public struct ScanFrame: Sendable {
    public let probePose: ProbeContactPose
    public let scanFrameID: String
    public let datasetID: String
    public let datasetVersion: String
    public let poseRevision: Int
    public let widthMM: Double
    public let depthMM: Double
    public let widthPixels: Int
    public let depthPixels: Int
    public let structureIDByPixel: [String?]
    public let depthMMByPixel: [Double]
    public let unknownMask: [Bool]
    public let conflictMask: [Bool]

    public func scanPoint(x: Int, y: Int) -> SectionPoint2D? {
        guard (0..<widthPixels).contains(x), (0..<depthPixels).contains(y) else { return nil }
        return SectionPoint2D(
            uMM: -widthMM * 0.5 + (Double(x) + 0.5) * widthMM / Double(widthPixels),
            depthMM: (Double(y) + 0.5) * depthMM / Double(depthPixels)
        )
    }
}

public enum SectionRasterizer {
    private static let maximumPixelCount = 4_194_304

    public static func rasterize(
        geometry: SectionGeometry,
        pose: ProbeContactPose,
        widthPixels: Int,
        depthPixels: Int,
        overlapPriority: [String: Int] = [:]
    ) throws -> ScanFrame {
        guard widthPixels > 0, depthPixels > 0,
              widthPixels <= maximumPixelCount / depthPixels else { throw SectionRasterError.invalidResolution }
        guard let plane = ScanSectionPlane(pose: pose) else { throw SectionRasterError.invalidPose }
        guard geometry.filledRegions.allSatisfy({ region in
            region.vertices.allSatisfy { $0.uMM.isFinite && $0.depthMM.isFinite } &&
            region.triangleIndices.count.isMultiple(of: 3) &&
            region.triangleIndices.allSatisfy { (0..<region.vertices.count).contains($0) }
        }) else { throw SectionRasterError.invalidGeometry }

        let count = widthPixels * depthPixels
        var owners = [String?](repeating: nil, count: count)
        var conflicts = [Bool](repeating: false, count: count)
        var depthValues = [Double](repeating: 0, count: count)
        for y in 0..<depthPixels {
            let depth = (Double(y) + 0.5) * plane.depthMM / Double(depthPixels)
            for x in 0..<widthPixels {
                depthValues[y * widthPixels + x] = depth
            }
        }

        for region in geometry.filledRegions {
            for triangleOffset in stride(from: 0, to: region.triangleIndices.count, by: 3) {
                let a = region.vertices[region.triangleIndices[triangleOffset]]
                let b = region.vertices[region.triangleIndices[triangleOffset + 1]]
                let c = region.vertices[region.triangleIndices[triangleOffset + 2]]
                let uMin = min(a.uMM, b.uMM, c.uMM), uMax = max(a.uMM, b.uMM, c.uMM)
                let dMin = min(a.depthMM, b.depthMM, c.depthMM), dMax = max(a.depthMM, b.depthMM, c.depthMM)
                let halfWidth = plane.widthMM * 0.5
                guard uMax >= -halfWidth, uMin <= halfWidth, dMax >= 0, dMin <= plane.depthMM else { continue }
                let x0 = pixelIndex(max(uMin, -halfWidth), start: -halfWidth, extent: plane.widthMM, count: widthPixels)
                let x1 = pixelIndex(min(uMax, halfWidth), start: -halfWidth, extent: plane.widthMM, count: widthPixels)
                let y0 = pixelIndex(max(dMin, 0), start: 0, extent: plane.depthMM, count: depthPixels)
                let y1 = pixelIndex(min(dMax, plane.depthMM), start: 0, extent: plane.depthMM, count: depthPixels)
                guard x0 <= x1, y0 <= y1 else { continue }

                for y in y0...y1 {
                    for x in x0...x1 {
                        let point = SectionPoint2D(
                            uMM: -plane.widthMM * 0.5 + (Double(x) + 0.5) * plane.widthMM / Double(widthPixels),
                            depthMM: (Double(y) + 0.5) * plane.depthMM / Double(depthPixels)
                        )
                        guard pointInTriangle(point, a, b, c) else { continue }
                        let pixel = y * widthPixels + x
                        if conflicts[pixel] { continue }
                        if let owner = owners[pixel], owner != region.structureID {
                            // Explicit, caller-supplied priority only; equal/absent priority stays a conflict.
                            if let a = overlapPriority[owner], let b = overlapPriority[region.structureID], a != b {
                                if b > a { owners[pixel] = region.structureID }
                            } else {
                                owners[pixel] = nil
                                conflicts[pixel] = true
                            }
                        } else {
                            owners[pixel] = region.structureID
                        }
                    }
                }
            }
        }

        let unknown = owners.indices.map { owners[$0] == nil && !conflicts[$0] }
        return ScanFrame(
            probePose: pose,
            scanFrameID: pose.scanFrameID,
            datasetID: pose.datasetID,
            datasetVersion: pose.datasetVersion,
            poseRevision: pose.poseRevision,
            widthMM: plane.widthMM,
            depthMM: plane.depthMM,
            widthPixels: widthPixels,
            depthPixels: depthPixels,
            structureIDByPixel: owners,
            depthMMByPixel: depthValues,
            unknownMask: unknown,
            conflictMask: conflicts
        )
    }

    private static func pixelIndex(_ value: Double, start: Double, extent: Double, count: Int) -> Int {
        let scaled = floor((value - start) / extent * Double(count))
        return Int(max(0, min(Double(count - 1), scaled)))
    }

    private static func pointInTriangle(_ point: SectionPoint2D, _ a: SectionPoint2D, _ b: SectionPoint2D, _ c: SectionPoint2D) -> Bool {
        let area = cross(a, b, c)
        guard abs(area) > 1e-12 else { return false }
        let first = cross(a, b, point), second = cross(b, c, point), third = cross(c, a, point)
        return area > 0
            ? first >= -1e-12 && second >= -1e-12 && third >= -1e-12
            : first <= 1e-12 && second <= 1e-12 && third <= 1e-12
    }

    private static func cross(_ a: SectionPoint2D, _ b: SectionPoint2D, _ c: SectionPoint2D) -> Double {
        (b.uMM - a.uMM) * (c.depthMM - a.depthMM) - (b.depthMM - a.depthMM) * (c.uMM - a.uMM)
    }
}
