import UIKit

/// Recent microphone levels, sized for either the toolbar or the Pro panel.
struct SpeechWaveform {
    enum Style { case toolbar, panel }
    private let scale: CGFloat
    private let interval: TimeInterval
    private var levels: [Int]
    private var phraseID: UUID?
    private var lastSampleTime: TimeInterval = 0

    init(style: Style = .toolbar) {
        scale = style == .panel ? 2 : 1
        interval = style == .panel ? 0.09 : 0.15
        levels = Array(repeating: 0, count: style == .panel ? 27 : 13)
    }

    mutating func image(phrase: UUID?, level: Int) -> UIImage {
        let now = ProcessInfo.processInfo.systemUptime
        let sample = min(8, max(0, level))
        if phrase != phraseID || lastSampleTime == 0 {
            phraseID = phrase
            levels = Array(repeating: sample, count: levels.count)
            lastSampleTime = now
        } else {
            // State updates are irregular. Fill elapsed intervals with the last
            // observed level so extra UI refreshes cannot speed up the trace.
            let steps = min(levels.count, Int((now - lastSampleTime) / interval))
            if steps > 0 {
                let previous = levels[levels.count - 1]
                levels.removeFirst(steps)
                levels.append(contentsOf: repeatElement(previous, count: steps))
                lastSampleTime = now
            }
            levels[levels.count - 1] = sample
        }
        let size = CGSize(width: CGFloat(levels.count * 2) * scale, height: 18 * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let trace = UIBezierPath()
            trace.lineWidth = 0.9 * scale
            trace.lineCapStyle = .round
            for (index, value) in levels.enumerated() {
                let position = CGFloat(index) / CGFloat(levels.count - 1)
                let taper = 0.45 + 0.55 * sin(.pi * position)
                let halfHeight = (0.25 + CGFloat(value) * taper) * scale
                let x = CGFloat(index * 2 + 1) * scale
                trace.move(to: CGPoint(x: x, y: size.height / 2 - halfHeight))
                trace.addLine(to: CGPoint(x: x, y: size.height / 2 + halfHeight))
            }
            trace.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }
}
