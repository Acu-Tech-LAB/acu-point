import AcuPointKit
import Foundation

struct MeridianStudioExport: Decodable {
    struct Model: Decodable { let name: String?; let hash: String?; let body: String }
    struct Acupoint: Decodable {
        let id: String; let pairId: String?; let name: String; let code: String
        let meridianId: String; let meridianName: String; let sequence: Int
        let side: String; let color: String; let size: Int
        let position: [Double]; let normal: [Double]
    }
    let format: String
    let version: Int
    let model: Model
    let acupoints: [Acupoint]
}

enum MeridianStudioImport {
    private static let knownModelHashes: Set<String> = [
        "1d52c883c830ff9bc53d146fe8fd199569735a6921569a401b0e05ded4825018",
        "07a207b8310e99d3a366c669fdeccc5d00f49af9a3f1137048f9fcffa8d869e9"
    ]

    static func decode(_ data: Data) throws -> MeridianStudioExport? {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == "acupuncture-3d" else { return nil }
        let document = try JSONDecoder().decode(MeridianStudioExport.self, from: data)
        guard [2, 3].contains(document.version),
              !document.acupoints.isEmpty,
              document.acupoints.allSatisfy({ $0.position.count == 3 && $0.normal.count == 3 && $0.position.allSatisfy(\.isFinite) && $0.normal.allSatisfy(\.isFinite) }) else {
            throw ImportError.invalidDocument
        }
        return document
    }

    static func treatmentPoint(_ point: MeridianStudioExport.Acupoint, model: MeridianStudioExport.Model, version: Int, now: String) -> TreatmentPoint {
        let knownModel = model.hash.map { knownModelHashes.contains($0.lowercased()) } ?? false
        let position: Point3DMM? = knownModel ? mapToBodyParts(point.position) : nil
        var attributes: [String: String] = [
            "importFormat": "acupuncture-3d-v\(version)",
            "code": point.code,
            "meridianID": point.meridianId,
            "side": point.side,
            "sourceModelName": model.name ?? "unknown",
            "sourceModelHash": model.hash ?? "unbound",
            "sourceBody": model.body,
            "sourcePosition": point.position.map { String($0) }.joined(separator: ","),
            "sourceNormal": point.normal.map { String($0) }.joined(separator: ","),
            "positionMapped": knownModel ? "true" : "false"
        ]
        if let position {
            attributes["packID"] = packID(for: point, mapped: position)
        }
        let mappingNote = knownModel
            ? "Meridian Studio既定モデル座標をBodyParts3D座標へ変換。人体差を含むため未校正。"
            : "Meridian Studio書き出しを取り込み。元モデルの同一性を確認できないため、元座標を保存しAcu-Points上の位置には変換していません。"
        return TreatmentPoint(name: "\(point.code) \(point.name)", category: "Meridian Studio取込",
            notes: "\(mappingNote) \(point.meridianName) · \(point.side)", createdAt: now, updatedAt: now,
            positionMM: position, customAttributes: attributes, reviewStatus: .unreviewed,
            provenance: DataProvenance(sourceURL: "https://github.com/eb-barry/acupuncture-3d-authoring",
                author: "user-imported Meridian Studio document", version: "v\(version)",
                file: model.name ?? "model-bound JSON", license: "user-supplied annotation; source model attribution retained",
                retrievedAt: now))
    }

    private static func mapToBodyParts(_ p: [Double]) -> Point3DMM {
        // Meridian Studio's bundled GLBs are framed to 1.75 m, Y-up, anterior +Z.
        // Map that normalized whole-body frame to Acu-Echo's BodyParts3D skin bounds.
        let millimetersPerMeter = 1719.39 / 1.75
        return Point3DMM(x: p[0] * millimetersPerMeter - 0.16,
                         y: -p[2] * millimetersPerMeter - 108.685,
                         z: p[1] * millimetersPerMeter - 78.11)
    }

    private static func packID(for point: MeridianStudioExport.Acupoint, mapped: Point3DMM) -> String {
        if point.side == "midline" {
            if mapped.z > 1450 { return "head_neck" }
            return mapped.z > 1250 ? "thorax_back" : "abdomen_pelvis"
        }
        let side = point.side == "right" ? "right" : "left"
        if mapped.z > 1500 { return "head_neck" }
        if abs(mapped.x) > 170 && mapped.z < 1450 { return "\(side)_upper_limb" }
        if mapped.z > 1250 { return "thorax_back" }
        if mapped.z > 820 { return "abdomen_pelvis" }
        return "\(side)_lower_leg"
    }

    enum ImportError: Error { case invalidDocument }
}
