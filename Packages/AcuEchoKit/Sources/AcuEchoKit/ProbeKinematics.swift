import Foundation

/// Probe placement independent of the camera: a contact on the real skin plus dial/tilt angles.
public struct ProbeState: Sendable, Equatable {
    public var contactMM: SIMD3<Double>
    /// Outward skin normal at the contact (smoothed, oriented from outside).
    public var outwardNormal: SIMD3<Double>
    /// Dial: 0° = short axis (transverse), 90° = long axis.
    public var rotationDegrees: Double
    /// Tilt of the beam about the lens (width) axis, contact point fixed.
    public var tiltDegrees: Double
    public var apertureMM: Double
    public var depthMM: Double

    public init(contactMM: SIMD3<Double>, outwardNormal: SIMD3<Double>, rotationDegrees: Double = 0, tiltDegrees: Double = 0, apertureMM: Double = 40, depthMM: Double = 40) {
        self.contactMM = contactMM
        self.outwardNormal = outwardNormal
        self.rotationDegrees = rotationDegrees
        self.tiltDegrees = tiltDegrees
        self.apertureMM = apertureMM
        self.depthMM = depthMM
    }
}

public struct ProbeAxes: Sendable, Equatable {
    public let width: SIMD3<Double>    // image left -> right
    public let lateral: SIMD3<Double>  // lens thickness direction (plane normal)
    public let depth: SIMD3<Double>    // into the body
}

public enum ProbeKinematics {
    /// Contact from outside: first skin hit along `direction` starting at `origin` (camera rays, step moves).
    public static func contactFromOutside(pack: AnatomyPack, origin: SIMD3<Double>, direction: SIMD3<Double>, maxDistance: Double = 5000) -> ProbeState? {
        guard let hit = pack.contactSurface.firstHit(ray: ContactRay(origin: origin, direction: direction), maximumDistance: maxDistance) else { return nil }
        let outward = pack.contactSurface.smoothedNormal(at: hit.position, hint: -direction)
        return ProbeState(contactMM: hit.position, outwardNormal: outward)
    }

    /// Contact from inside the body (preset landmarks): walk outward through the skin's inner and
    /// outer surfaces and keep the outermost surface of that skin layer.
    public static func contactFromInside(pack: AnatomyPack, landmark: SIMD3<Double>, outward: SIMD3<Double>) -> ProbeState? {
        let dir = outward / sqrt(dot(outward, outward))
        var origin = landmark
        var last: ContactHit?
        for _ in 0..<4 {
            guard let hit = pack.contactSurface.firstHit(ray: ContactRay(origin: origin, direction: dir), maximumDistance: last == nil ? 300 : 8) else { break }
            last = hit
            origin = hit.position + dir * 0.01
        }
        guard let last else { return nil }
        let normal = pack.contactSurface.smoothedNormal(at: last.position, hint: dir)
        return ProbeState(contactMM: last.position, outwardNormal: normal)
    }

    /// Probe on the skin closest to `point` (e.g. the centre of a searched structure), trying the anatomical
    /// directions and their diagonals around the local limb axis. Short axis by default.
    public static func contactNearest(pack: AnatomyPack, point: SIMD3<Double>) -> ProbeState? {
        let a = pack.anterior, l = pack.lateral
        let dirs: [SIMD3<Double>] = [a, -a, l, -l, unit(a + l), unit(a - l), unit(-a + l), unit(-a - l)]
        var best: (ProbeState, Double)?
        for d in dirs {
            guard let s = contactFromInside(pack: pack, landmark: point, outward: d) else { continue }
            let dist = sqrt(dot(s.contactMM - point, s.contactMM - point))
            if best == nil || dist < best!.1 { best = (s, dist) }
        }
        return best?.0
    }

    public static func preset(pack: AnatomyPack, _ preset: AnatomyPackManifest.Preset) -> ProbeState? {
        guard var state = contactFromInside(pack: pack, landmark: vec(preset.landmarkMM), outward: vec(preset.rayDirection)) else { return nil }
        state.rotationDegrees = preset.orientation == "long" ? 90 : 0
        if let d = preset.depthMM { state.depthMM = d }
        if let a = preset.apertureMM { state.apertureMM = a }
        return state
    }

    public static func axes(pack: AnatomyPack, state: ProbeState) -> ProbeAxes {
        let n = unit(state.outwardNormal)
        let d0 = -n
        // Short-axis width: tangent perpendicular to the limb axis, pointing laterally when possible.
        let limb = pack.limbAxis(near: state.contactMM)
        var w0 = cross(limb, n)
        if dot(w0, w0) < 1e-6 { w0 = cross(pack.anterior, n) }
        w0 = unit(w0)
        let lateralScore = dot(w0, pack.lateral)
        if abs(lateralScore) > 0.3 ? lateralScore < 0 : dot(w0, -pack.anterior) < 0 { w0 = -w0 }
        let theta = state.rotationDegrees * .pi / 180
        // 0° puts lateral on the image right; +90° turns the width axis distal so proximal is on the image
        // left (long-axis convention) on both sides of the body.
        var quarter = cross(d0, w0)
        if dot(quarter, limb) > 0 { quarter = -quarter }
        let w = unit(w0 * cos(theta) + quarter * sin(theta))
        let phi = state.tiltDegrees * .pi / 180
        let d = unit(d0 * cos(phi) + cross(w, d0) * sin(phi))
        return ProbeAxes(width: w, lateral: cross(d, w), depth: d)
    }

    public static func plane(pack: AnatomyPack, state: ProbeState) -> ScanSectionPlane {
        let a = axes(pack: pack, state: state)
        return ScanSectionPlane(originMM: state.contactMM, widthAxis: a.width, depthAxis: a.depth, widthMM: state.apertureMM, depthMM: state.depthMM)
    }

    public static func pose(pack: AnatomyPack, state: ProbeState, revision: Int) -> ProbeContactPose {
        let a = axes(pack: pack, state: state)
        return ProbeContactPose(
            datasetID: pack.id, datasetVersion: pack.version, coordinateFrameID: pack.manifest.coordinateFrameID,
            contactSurfaceStructureID: pack.manifest.contactSurfaceStructureID, contactState: .contacted,
            contactPointMM: arr(state.contactMM), widthAxis: arr(a.width), lateralAxis: arr(a.lateral), depthAxis: arr(a.depth),
            apertureWidthMM: state.apertureMM, scanDepthMM: state.depthMM, poseRevision: revision,
            scanFrameID: "\(pack.id)-\(pack.version)-r\(revision)")
    }

    /// Slide along the skin by `distanceMM` in world direction `direction` (projected onto the tangent plane).
    public static func step(pack: AnatomyPack, state: ProbeState, direction: SIMD3<Double>, distanceMM: Double) -> ProbeState? {
        let n = unit(state.outwardNormal)
        var t = direction - dot(direction, n) * n
        guard dot(t, t) > 1e-9 else { return nil }
        t = unit(t)
        let target = state.contactMM + t * distanceMM
        guard var next = contactFromOutside(pack: pack, origin: target + n * 30, direction: -n, maxDistance: 80) else { return nil }
        next.rotationDegrees = state.rotationDegrees
        next.tiltDegrees = state.tiltDegrees
        next.apertureMM = state.apertureMM
        next.depthMM = state.depthMM
        return next
    }

    /// Anatomical labels for the image's left and right edges.
    public static func edgeLabels(pack: AnatomyPack, axes: ProbeAxes, contactMM: SIMD3<Double>? = nil) -> (left: String, right: String) {
        let limb = contactMM.map { pack.limbAxis(near: $0) } ?? pack.superior
        let candidates: [(String, SIMD3<Double>)] = pack.isBilateral
            // trunk / head & neck: patient's right/left and head/foot sides instead of lateral/medial and proximal/distal
            ? [("右", pack.lateral), ("左", pack.medial), ("頭側", limb), ("尾側", -limb), ("前", pack.anterior), ("後", -pack.anterior)]
            : [("外側", pack.lateral), ("内側", pack.medial), ("近位", limb), ("遠位", -limb), ("前", pack.anterior), ("後", -pack.anterior)]
        func best(_ v: SIMD3<Double>) -> String { candidates.max { dot($0.1, v) < dot($1.1, v) }!.0 }
        return (best(-axes.width), best(axes.width))
    }
}

func unit(_ v: SIMD3<Double>) -> SIMD3<Double> { let l = sqrt(dot(v, v)); return l > 0 ? v / l : v }
func arr(_ v: SIMD3<Double>) -> [Double] { [v.x, v.y, v.z] }
private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
