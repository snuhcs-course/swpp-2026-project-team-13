import SwiftUI

/// The beat unit of a tempo mark, engraved like a score: the bundled MuseScore Leland
/// notehead (memory-glyphs-v1, 8 units per staff space), an up-stem of 3.5 spaces on the
/// notehead's right side and an augmentation dot beside the notehead. No per-question image.
struct TempoNoteGlyph: View {
    let beatUnit: String
    var height: CGFloat
    var color: Color = SolfegeTheme.ink

    // Glyph units: the notehead is centred on the origin and y grows downwards.
    private static let top: CGFloat = -29.6, bottom: CGFloat = 4.3, left: CGFloat = -5.2
    private static let stemWidth: CGFloat = 0.96     // Leland stemThickness 0.12 sp
    private static let stemRight: CGFloat = 5.2      // notehead's right edge
    private static let stemFoot: CGFloat = -1.1      // where the stem meets the notehead
    private static let dot = CGRect(x: 8.4, y: -2.1, width: 3.4, height: 3.4)

    var dotted: Bool { beatUnit.hasPrefix("dotted_") }
    var hollow: Bool { beatUnit == "half" || beatUnit == "dotted_half" }
    private var right: CGFloat { dotted ? Self.dot.maxX : Self.stemRight }
    private var scale: CGFloat { height / (Self.bottom - Self.top) }
    /// Distance from the bottom of the frame to the text baseline the notehead sits on.
    var baselineOffset: CGFloat { 3 * height / 25 }

    var body: some View {
        let scale = scale
        Canvas { context, _ in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -Self.left, y: -Self.top)
            MemoryGlyphInk.draw(hollow ? "note-half" : "note-quarter", at: .zero, in: context, color: color)
            context.fill(Path(CGRect(x: Self.stemRight - Self.stemWidth, y: Self.top,
                                     width: Self.stemWidth, height: Self.stemFoot - Self.top)), with: .color(color))
            if dotted { context.fill(Path(ellipseIn: Self.dot), with: .color(color)) }
        }
        .frame(width: (right - Self.left) * scale, height: height)
        .accessibilityHidden(true)
    }

    static func spokenName(_ beatUnit: String) -> String {
        ["dotted_half": "점2분음표", "half": "2분음표", "dotted_quarter": "점4분음표"][beatUnit] ?? "4분음표"
    }
}
