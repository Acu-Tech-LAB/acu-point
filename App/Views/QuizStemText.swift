import SwiftUI

/// Colours the words of a question that say where to look: point names in orange, and words that match
/// a coloured mark on the 3D body (the scale's blue reference, a lit structure) in that mark's colour.
/// Only the question is coloured, never the choices, so nothing here points at an answer.
enum QuizStemStyle {
    static let point = Color(red: 0.86, green: 0.33, blue: 0.0)
    /// A darker shade of the teal a lit muscle or nerve takes on the body, so the word and the 3D match.
    static let structure = Color(red: 0.0, green: 0.55, blue: 0.46)

    struct Cue {
        let text: String
        let color: Color
    }

    /// `pointNames` are matched longest first so 「足三里」 is not cut into 「三里」.
    static func attributed(_ stem: String, pointNames: [String], cues: [Cue] = []) -> AttributedString {
        var result = AttributedString(stem)
        var taken: [Range<String.Index>] = []
        func mark(_ word: String, _ color: Color) {
            guard !word.isEmpty else { return }
            var start = stem.startIndex
            while let found = stem.range(of: word, range: start..<stem.endIndex) {
                start = found.upperBound
                guard !taken.contains(where: { $0.overlaps(found) }),
                      let lower = AttributedString.Index(found.lowerBound, within: result),
                      let upper = AttributedString.Index(found.upperBound, within: result) else { continue }
                taken.append(found)
                result[lower..<upper].foregroundColor = color
                result[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        // Cues first: a reference such as 「神門」 is both a point and the scale's start, and the scale wins.
        for cue in cues.sorted(by: { $0.text.count > $1.text.count }) { mark(cue.text, cue.color) }
        mark("「？」", point)
        for name in Set(pointNames).sorted(by: { $0.count > $1.count }) where name.count >= 2 { mark(name, point) }
        return result
    }
}
