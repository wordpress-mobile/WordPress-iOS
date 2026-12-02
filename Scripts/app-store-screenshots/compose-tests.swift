import CoreText
import Foundation

// Compiled with compose.swift's types by test-compose.sh, which runs it against the committed headlines.

let headlinesRoot = URL(filePath: CommandLine.arguments[1])
let canvases = [
    CGSize(width: 1320, height: 2868), // iPhone 18 Pro Max
    CGSize(width: 2064, height: 2752) // iPad Pro 13-inch (M5)
]
var failures: [String] = []

func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
    if !condition {
        failures.append(message())
    }
}

/// The lines of a headline as the compositor draws them: every feature headline of a locale at the
/// size they share, in the balanced column.
func composedLines(locale: String, canvas: CGSize) -> [(index: Int, text: NSString, lines: [CTLine])] {
    var missing: [String] = []
    let headlines = Headlines(folder: headlinesRoot.appending(path: locale), indices: [1, 2, 3, 4], missing: &missing)!
    let layout = Layout.forScreenshot(of: canvas).layout
    let headlineLayout = HeadlineLayout(
        typeface: Typeface(language: locale),
        width: layout.px(layout.headlineWidth),
        maxSize: layout.px(layout.headlineSizes.upperBound),
        minSize: layout.px(layout.headlineSizes.lowerBound),
        maxLines: 2
    )
    let features = headlines.features.sorted { $0.key < $1.key }
    let size = features.map { headlineLayout.largestSize($0.value.feature, $0.value.headline) ?? headlineLayout.minSize }
        .min()!
    return features.map { index, feature in
        let text = headlineLayout.set(feature.feature, feature.headline, size: size)
        return (index, text.text.string as NSString, text.lines(width: headlineLayout.balancedWidth(text)))
    }
}

// Japanese and Chinese break only between phrases.
for locale in ["ja", "zh-Hans", "zh-Hant"] {
    for canvas in canvases {
        for (index, text, lines) in composedLines(locale: locale, canvas: canvas) {
            for line in lines.dropLast() {
                let range = CTLineGetStringRange(line)
                let end = range.location + range.length
                let lineText = text.substring(with: NSRange(location: range.location, length: range.length))
                    .replacingOccurrences(of: "\u{2060}", with: "")
                let splitsPhrase = text.character(at: end - 1) == 0x2060
                    || (end < text.length && text.character(at: end) == 0x2060)
                expect(
                    !splitsPhrase,
                    "\(locale) \(Int(canvas.width))px screenshot \(index): line \"\(lineText)\" ends inside a phrase"
                )
            }
        }
    }
}

if failures.isEmpty {
    print("Compositor tests passed")
} else {
    print(failures.map { "FAIL: \($0)" }.joined(separator: "\n"))
    exit(1)
}
