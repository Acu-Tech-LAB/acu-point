import Foundation

public enum SectionDisplayMode: String, CaseIterable, Sendable, Identifiable {
    case echo = "エコー"
    case color = "カラー"
    case labeled = "ラベル付き"
    case schematic = "模式"
    public var id: String { rawValue }
}

/// Renders a SectionFrame. Everything is derived from the frame's geometry and explicit tissue kinds:
/// no structure is created; texture is drawn only inside regions the model already contains (D-1).
public enum EchoRenderer {
    public struct Settings: Sendable, Equatable {
        public var gain: Double = 1.0
        public init(gain: Double = 1.0) { self.gain = gain }
    }

    public static func rgba(frame: SectionFrame, pack: AnatomyPack, mode: SectionDisplayMode, settings: Settings = .init(), highlight: Int? = nil) -> [UInt8] {
        mode == .schematic
            ? schematic(frame: frame, pack: pack, highlight: highlight)
            : echo(frame: frame, pack: pack, settings: settings, highlight: highlight, colorized: mode == .color)
    }

    /// Muscle palette for colour mode: distinct hues that avoid nerve yellow, artery red and vein blue.
    public static let musclePalette: [(Double, Double, Double)] = [
        (1.00, 0.55, 0.15), // orange
        (0.25, 0.78, 0.38), // green
        (0.64, 0.38, 0.92), // purple
        (0.00, 0.76, 0.72), // turquoise
        (0.93, 0.38, 0.76), // pink
        (0.62, 0.84, 0.22), // yellow-green
        (0.70, 0.45, 0.25), // brown
        (0.76, 0.66, 1.00), // lavender
    ]

    /// Assigns each muscle in the frame a palette colour so that muscles touching in the section differ.
    /// Each structure has a fixed preferred colour (stable while the probe moves); it only shifts when a
    /// neighbour already uses it.
    public static func muscleColors(frame: SectionFrame, pack: AnatomyPack) -> [Int: Int] {
        let w = frame.columns, h = frame.rows
        let structures = pack.structures
        func isMuscle(_ i: Int32) -> Bool { i >= 0 && structures[Int(i)].tissue == .muscle }
        var neighbours: [Int: Set<Int>] = [:]
        var present = Set<Int>()
        // Muscles closer than ~1.5 mm in the section count as touching (outlines and thin fascial gaps between them).
        let reach = max(2, Int((1.5 / frame.mmPerPixel).rounded()))
        let offsets = [(reach, 0), (0, reach), (reach, reach), (reach, -reach), (reach / 2, 0), (0, reach / 2), (reach / 2, reach / 2), (reach / 2, -reach / 2)]
        for y in 0..<h {
            for x in 0..<w {
                let a = frame.owner[y * w + x]
                guard isMuscle(a) else { continue }
                present.insert(Int(a))
                for (dx, dy) in offsets {
                    let nx = x + dx, ny = y + dy
                    guard (0..<w).contains(nx), (0..<h).contains(ny) else { continue }
                    let b = frame.owner[ny * w + nx]
                    if isMuscle(b) && b != a {
                        neighbours[Int(a), default: []].insert(Int(b))
                        neighbours[Int(b), default: []].insert(Int(a))
                    }
                }
            }
        }
        var colour: [Int: Int] = [:]
        let n = musclePalette.count
        // Most-connected first, ties by index: deterministic greedy colouring.
        for s in present.sorted(by: { (neighbours[$0]?.count ?? 0, -$0) > (neighbours[$1]?.count ?? 0, -$1) }) {
            let used = Set((neighbours[s] ?? []).compactMap { colour[$0] })
            let preferred = (s &* 2654435761) % n
            colour[s] = (0..<n).map { (preferred + $0) % n }.first { !used.contains($0) } ?? preferred
        }
        return colour
    }

    /// Colour mode: the echo image with muscle / artery / vein / nerve tinted; every other tissue stays grey.
    public static func colorTint(_ t: TissueKind) -> (Double, Double, Double)? {
        switch t {
        case .muscle: return (1.0, 0.55, 0.15)   // orange
        case .artery: return (0.92, 0.16, 0.18)  // red
        case .vein: return (0.20, 0.36, 0.92)    // blue
        case .nerve: return (0.98, 0.85, 0.15)   // yellow
        default: return nil
        }
    }

    // MARK: Echo

    private static func baseLevel(_ t: TissueKind?) -> Double {
        switch t {
        case nil: return 0.30 // inside skin, not a modelled structure: subcutaneous / unclassified soft tissue
        case .skin: return 0.80
        case .muscle: return 0.24
        case .tendon: return 0.62
        case .fascia: return 0.60
        case .cartilage: return 0.05
        case .bone: return 0.12
        case .artery, .vein: return 0.015
        case .fluid: return 0.012
        case .organ: return 0.34
        case .air: return 0.05
        case .nerve: return 0.50
        case .unknown: return 0.30
        }
    }

    private static func outlineLevel(_ t: TissueKind) -> Double {
        switch t {
        case .skin: return 0.95
        case .muscle, .fascia, .tendon: return 0.72
        case .artery, .vein: return 0.62
        case .nerve: return 0.80
        case .bone: return 1.0
        case .cartilage: return 0.5
        case .organ: return 0.62
        case .fluid: return 0.35
        case .air: return 0.9
        case .unknown: return 0.5
        }
    }

    static func echo(frame: SectionFrame, pack: AnatomyPack, settings: Settings, highlight: Int?, colorized: Bool = false) -> [UInt8] {
        let w = frame.columns, h = frame.rows, mm = frame.mmPerPixel
        let structures = pack.structures
        var value = [Double](repeating: 0, count: w * h)
        var inShadow = [Bool](repeating: false, count: w * h)
        // fibre direction per structure, in-plane components only matter for the texture
        for y in 0..<h {
            for x in 0..<w {
                let p = y * w + x
                guard frame.insideBody[p] else { continue }
                let o = Int(frame.owner[p])
                let tissue: TissueKind? = o >= 0 ? structures[o].tissue : nil
                var v = baseLevel(tissue)
                let world = frame.worldPoint(x: x, y: y)
                switch tissue {
                case .muscle?, .tendon?:
                    let axis = structures[o].principalAxis
                    let along = dot3(world, axis)
                    let across = world - axis * along
                    let n = valueNoise(across / 0.35 + axis * (along / 2.8), seed: UInt64(o))
                    v *= tissue == .muscle ? (0.35 + 1.5 * n * n) : (0.7 + 0.6 * n)
                case .nerve?:
                    let n = valueNoise(world / 0.45, seed: 77)
                    v = n > 0.62 ? 0.18 : v * (0.8 + 0.4 * n) // hypoechoic fascicles in bright epineurium
                case .artery?, .vein?, .fluid?:
                    v *= 0.5 + valueNoise(world / 0.6, seed: 5)
                case .organ?:
                    // parenchyma: fine homogeneous speckle with weak large-scale mottling
                    let n = valueNoise(world / 0.4, seed: 21), m = valueNoise(world / 3.5, seed: 22)
                    v *= (0.55 + 0.9 * n) * (0.85 + 0.3 * m)
                case .air?:
                    v *= 0.5 + valueNoise(world / 0.5, seed: 23)
                case .bone?, .cartilage?, .skin?:
                    v *= 0.7 + 0.6 * valueNoise(world / 0.4, seed: 9)
                default:
                    let n = valueNoise(world / 0.5, seed: 1)
                    let septa = valueNoise(world / 2.2, seed: 2)
                    v *= 0.45 + 1.1 * n
                    if septa > 0.72 { v += 0.18 } // brighter connective strands inside fat
                }
                let l = Int(frame.line[p])
                if l >= 0 { v = max(v, outlineLevel(structures[l].tissue)) }
                value[p] = v
            }
        }
        // per-scanline physics derived from geometry: bone surface + shadow, fluid enhancement, attenuation
        for x in 0..<w {
            var shadowed = false
            var cortexRemaining = 0
            var airInterface: Double? = nil
            var airBrightRemaining = 0
            var lumenRun = 0.0
            var enhancement = 0.0
            var enhancementDepth = 0.0
            for y in 0..<h {
                let p = y * w + x
                let depth = (Double(y) + 0.5) * mm
                let o = Int(frame.owner[p])
                let l = Int(frame.line[p])
                let isBone = (o >= 0 && structures[o].tissue == .bone) || (l >= 0 && structures[l].tissue == .bone && o >= 0 && structures[o].tissue == .bone)
                if !shadowed && isBone {
                    shadowed = true
                    cortexRemaining = Int(0.7 / mm)
                }
                if cortexRemaining > 0 {
                    value[p] = 0.95 + 0.05 * valueNoise(frame.worldPoint(x: x, y: y) / 0.3, seed: 3)
                    cortexRemaining -= 1
                } else if shadowed {
                    value[p] *= 0.05
                    inShadow[p] = true
                }
                let isAirPixel = o >= 0 && structures[o].tissue == .air
                if isAirPixel && airInterface == nil && !shadowed {
                    airInterface = depth
                    airBrightRemaining = Int(0.9 / mm)
                }
                if let d0 = airInterface, !shadowed {
                    // Lung/airway: bright pleural/air interface, then reverberation (A-lines at multiples of the interface
                    // depth) over a dark, noisy field. Computed from the section geometry, not stored.
                    if airBrightRemaining > 0 {
                        value[p] = 0.95
                        airBrightRemaining -= 1
                    } else {
                        let base = max(d0, 4.0)
                        let k = (depth / base).rounded()
                        if k >= 2 && abs(depth - k * base) < 0.6 {
                            value[p] = 0.30 * exp(-0.4 * (k - 2))
                        } else {
                            value[p] = 0.03 + 0.05 * valueNoise(frame.worldPoint(x: x, y: y) / 0.5, seed: 31)
                        }
                    }
                }
                let isFluid = o >= 0 && (structures[o].tissue == .artery || structures[o].tissue == .vein || structures[o].tissue == .fluid)
                if isFluid {
                    lumenRun += mm
                } else if lumenRun > 0 {
                    enhancement = min(0.7, lumenRun / 6.0)
                    enhancementDepth = depth
                    lumenRun = 0
                }
                if enhancement > 0 && !isFluid {
                    value[p] *= 1 + enhancement * exp(-(depth - enhancementDepth) / 8.0)
                }
                value[p] *= settings.gain * exp(-0.012 * depth)
            }
        }
        let muscleColour = colorized ? muscleColors(frame: frame, pack: pack) : [:]
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for p in 0..<(w * h) {
            let lum = max(0, min(1, pow(max(0, value[p]), 0.85)))
            let g = UInt8(lum * 255)
            var r = g, gg = g, b = g
            if colorized, frame.insideBody[p] {
                let o = Int(frame.owner[p]), l = Int(frame.line[p])
                let idx = o >= 0 ? o : l
                if o >= 0, structures[o].tissue == .bone {
                    r = 255; gg = 255; b = 255 // colour mode: bone cross-section shown solid white
                } else if idx >= 0, var tint = colorTint(structures[idx].tissue) {
                    let t = structures[idx].tissue
                    if t == .muscle, let c = muscleColour[idx] { tint = musclePalette[c] }
                    // Vessels are anechoic in echo, so they get a steady fill to stay visible; muscle and nerve
                    // keep the echo texture as brightness.
                    var k = (t == .artery || t == .vein) ? 0.72 + 0.28 * lum : min(1, 0.35 + 1.3 * lum)
                    if inShadow[p] { k *= 0.12 } // behind bone the echo is dark; keep the tint dim too
                    r = UInt8(min(255, tint.0 * k * 255)); gg = UInt8(min(255, tint.1 * k * 255)); b = UInt8(min(255, tint.2 * k * 255))
                }
            }
            if let highlight, frame.owner[p] == Int32(highlight) || (frame.owner[p] < 0 && frame.line[p] == Int32(highlight)) {
                r = UInt8(min(255, Double(g) * 0.6)); gg = UInt8(min(255, Double(g) * 0.8 + 70)); b = UInt8(min(255, Double(g) * 0.8 + 80))
            }
            out[p * 4] = r; out[p * 4 + 1] = gg; out[p * 4 + 2] = b; out[p * 4 + 3] = 255
        }
        return out
    }

    // MARK: Schematic

    public static func schematicColor(_ t: TissueKind?) -> (UInt8, UInt8, UInt8) {
        switch t {
        case nil: return (236, 206, 150)
        case .skin: return (226, 150, 110)
        case .muscle: return (150, 40, 36)
        case .tendon: return (214, 226, 236)
        case .fascia: return (170, 200, 222)
        case .cartilage: return (190, 226, 222)
        case .bone: return (236, 228, 205)
        case .organ: return (214, 160, 130)
        case .air: return (176, 208, 236)
        case .fluid: return (150, 214, 232)
        case .artery: return (226, 36, 48)
        case .vein: return (52, 84, 206)
        case .nerve: return (245, 214, 70)
        case .unknown: return (150, 150, 150)
        }
    }

    static func schematic(frame: SectionFrame, pack: AnatomyPack, highlight: Int?) -> [UInt8] {
        let w = frame.columns, h = frame.rows
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for p in 0..<(w * h) {
            var rgb: (UInt8, UInt8, UInt8) = (10, 12, 16)
            if frame.insideBody[p] {
                let o = Int(frame.owner[p])
                rgb = schematicColor(o >= 0 ? pack.structures[o].tissue : nil)
                let l = Int(frame.line[p])
                if l >= 0 {
                    if pack.structures[l].geometryKind == "sheet" { rgb = schematicColor(.fascia) }
                    else { rgb = (UInt8(Double(rgb.0) * 0.55), UInt8(Double(rgb.1) * 0.55), UInt8(Double(rgb.2) * 0.55)) }
                }
                if let highlight, Int(frame.owner[p]) != highlight, !(frame.owner[p] < 0 && Int(frame.line[p]) == highlight) {
                    rgb = (UInt8(Double(rgb.0) * 0.45), UInt8(Double(rgb.1) * 0.45), UInt8(Double(rgb.2) * 0.45))
                }
            }
            out[p * 4] = rgb.0; out[p * 4 + 1] = rgb.1; out[p * 4 + 2] = rgb.2; out[p * 4 + 3] = 255
        }
        return out
    }
}

// MARK: deterministic, anatomy-anchored value noise

@inline(__always) private func dot3(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

@inline(__always) private func hash(_ x: Int64, _ y: Int64, _ z: Int64, _ seed: UInt64) -> Double {
    var h = UInt64(bitPattern: x &* 73856093) ^ UInt64(bitPattern: y &* 19349663) ^ UInt64(bitPattern: z &* 83492791) ^ (seed &* 0x9E3779B97F4A7C15)
    h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33; h = h &* 0xc4ceb9fe1a85ec53; h ^= h >> 33
    return Double(h & 0xFFFFFF) / Double(0xFFFFFF)
}

/// Trilinear value noise in [0, 1] on the integer lattice of `p` (callers scale p to set feature size).
func valueNoise(_ p: SIMD3<Double>, seed: UInt64) -> Double {
    let fx = floor(p.x), fy = floor(p.y), fz = floor(p.z)
    let ix = Int64(fx), iy = Int64(fy), iz = Int64(fz)
    let tx = p.x - fx, ty = p.y - fy, tz = p.z - fz
    let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty), sz = tz * tz * (3 - 2 * tz)
    func c(_ dx: Int64, _ dy: Int64, _ dz: Int64) -> Double { hash(ix + dx, iy + dy, iz + dz, seed) }
    let x00 = c(0, 0, 0) + (c(1, 0, 0) - c(0, 0, 0)) * sx
    let x10 = c(0, 1, 0) + (c(1, 1, 0) - c(0, 1, 0)) * sx
    let x01 = c(0, 0, 1) + (c(1, 0, 1) - c(0, 0, 1)) * sx
    let x11 = c(0, 1, 1) + (c(1, 1, 1) - c(0, 1, 1)) * sx
    let y0 = x00 + (x10 - x00) * sy, y1 = x01 + (x11 - x01) * sy
    return y0 + (y1 - y0) * sz
}
