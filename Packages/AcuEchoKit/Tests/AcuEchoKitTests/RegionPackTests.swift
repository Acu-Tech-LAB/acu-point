import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AcuEchoKit

private let root: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}()

private func writePNG(_ rgba: [UInt8], width: Int, height: Int, to url: URL) {
    let provider = CGDataProvider(data: Data(rgba) as CFData)!
    let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

@Suite(.serialized) struct RegionPackTests {
    static let pack: AnatomyPack = try! AnatomyPack.load(directory: root.appendingPathComponent("Content/AnatomyPacks/right_lower_leg"))

    /// ACUECHO_PACKS_DIR lets a check run on a copy of the packs (e.g. while a rebuild is writing Content/AnatomyPacks).
    static let packsDir: URL = ProcessInfo.processInfo.environment["ACUECHO_PACKS_DIR"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("Content/AnatomyPacks")
    static let packIDs: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: packsDir.path)) ?? []).filter { !$0.hasPrefix(".") && !$0.hasSuffix(".md") }.sorted()

    @Test(arguments: packIDs)
    func presetsTouchSkinAndProduceAnatomicalSections(packID: String) throws {
        let loadStart = Date()
        let pack = packID == "right_lower_leg" ? Self.pack : try AnatomyPack.load(directory: Self.packsDir.appendingPathComponent(packID))
        print("LOAD \(packID) \(String(format: "%.1f", Date().timeIntervalSince(loadStart))) s, \(pack.structures.count) structures")
        let outDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ACUECHO_RENDER_DIR"] ?? NSTemporaryDirectory())
        for preset in pack.manifest.presets {
            guard let state = ProbeKinematics.preset(pack: pack, preset) else {
                Issue.record("no skin contact for preset \(preset.id)")
                continue
            }
            let frame = SectionFrameBuilder.build(pack: pack, state: state, revision: 1)
            let names = frame.stats.map { pack.structures[$0.index].displayName }
            let edges = ProbeKinematics.edgeLabels(pack: pack, axes: frame.axes, contactMM: state.contactMM)
            let inside = Double(frame.insideBody.filter { $0 }.count) / Double(frame.insideBody.count)
            print("PRESET \(packID)/\(preset.id) \(String(format: "%.0f", frame.computeMilliseconds)) ms inside=\(String(format: "%.2f", inside)) edges=\(edges) overlap=\(frame.overlapResolvedCount) unpaired=\(frame.unpairedCrossingCount)")
            print("   ", names.joined(separator: ", "))
            #expect(inside > 0.5)
            #expect(!frame.stats.isEmpty)
            for mode in [SectionDisplayMode.echo, .color, .schematic] {
                let rgba = EchoRenderer.rgba(frame: frame, pack: pack, mode: mode)
                writePNG(rgba, width: frame.columns, height: frame.rows, to: outDir.appendingPathComponent("\(preset.id)_\(mode == .echo ? "echo" : mode == .color ? "color" : "schematic").png"))
            }
        }
    }

    @Test func stepMovesAlongSkinAndDialRotatesPlane() throws {
        let pack = Self.pack
        let start = try #require(ProbeKinematics.preset(pack: pack, pack.manifest.presets[0]))
        let moved = try #require(ProbeKinematics.step(pack: pack, state: start, direction: pack.superior, distanceMM: 20))
        #expect(abs((moved.contactMM - start.contactMM).z - 20) < 4)
        var rotated = start
        rotated.rotationDegrees = 90
        let a0 = ProbeKinematics.axes(pack: pack, state: start), a1 = ProbeKinematics.axes(pack: pack, state: rotated)
        #expect(abs(a0.width.z) < 0.3)
        #expect(abs(a1.width.z) > 0.8)
        let pose = ProbeKinematics.pose(pack: pack, state: rotated, revision: 2)
        #expect(ProbeContactPoseValidator.validate(pose).isEmpty)
    }
}
