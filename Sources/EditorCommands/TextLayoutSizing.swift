import CoreText
import EditorCore
import Foundation

/// Content measurement used by the semantic layout pass for text nodes.
///
/// This only measures Core Text layout metrics; it does not rasterize or
/// inspect a canvas image. The renderer remains responsible for drawing text.
enum TextLayoutSizing {
    static func contentSize(for text: TextData, constrainedWidth: Double?) -> Size2D? {
        guard !text.content.isEmpty else { return nil }

        let font = CTFontCreateWithName(
            text.fontName as CFString,
            CGFloat(max(text.fontSize, 1)),
            nil
        )
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: text.kerning
        ]
        let attributed = NSAttributedString(string: text.content, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)

        let widthConstraint = constrainedWidth.map { max($0, 0.001) } ?? .greatestFiniteMagnitude
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attributed.length),
            nil,
            CGSize(width: widthConstraint, height: .greatestFiniteMagnitude),
            nil
        )

        let lines = text.content.split(separator: "\n", omittingEmptySubsequences: false)
        let widestExplicitLine = lines.map { line -> Double in
            let lineString = NSAttributedString(string: String(line), attributes: attributes)
            let ctLine = CTLineCreateWithAttributedString(lineString as CFAttributedString)
            return max(0, CTLineGetTypographicBounds(ctLine, nil, nil, nil))
        }.max() ?? 0

        let lineHeight = text.lineHeight ?? 0
        let minimumHeight = max(
            CGFloat(max(text.fontSize, 1)) + CGFloat(max(text.lineSpacing, 0)),
            CGFloat(lineHeight)
        )
        // Core Text's unconstrained suggestion can under-report paragraph
        // separators when the text is point-sized. The serialized paragraph
        // count is authoritative for explicit breaks, so reserve one line
        // height for every paragraph before returning the Fit height.
        let explicitLineHeight = CGFloat(max(minimumHeight, 1)) * CGFloat(lines.count)
        let measuredHeight = max(ceil(suggested.height), ceil(explicitLineHeight))
        let measuredWidth = constrainedWidth == nil
            ? max(ceil(suggested.width), ceil(widestExplicitLine))
            : widthConstraint

        guard measuredWidth.isFinite, measuredHeight.isFinite else { return nil }
        return Size2D(width: Double(measuredWidth), height: Double(measuredHeight))
    }
}
