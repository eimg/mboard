import UIKit

/// Recent MSpeech microphone levels for the toolbar recording control.
struct SpeechWaveform {
    private var levels = Array(repeating: 0, count: 13)
    private var phraseID: UUID?
    private var lastSampleTime: TimeInterval = 0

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
            let steps = min(levels.count, Int((now - lastSampleTime) / 0.15))
            if steps > 0 {
                let previous = levels[levels.count - 1]
                levels.removeFirst(steps)
                levels.append(contentsOf: repeatElement(previous, count: steps))
                lastSampleTime = now
            }
            levels[levels.count - 1] = sample
        }
        let size = CGSize(width: 26, height: 18)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let trace = UIBezierPath()
            trace.lineWidth = 0.9
            trace.lineCapStyle = .round
            for (index, value) in levels.enumerated() {
                let position = CGFloat(index) / CGFloat(levels.count - 1)
                let taper = 0.45 + 0.55 * sin(.pi * position)
                let halfHeight = 0.25 + CGFloat(value) * taper
                let x = CGFloat(index * 2 + 1)
                trace.move(to: CGPoint(x: x, y: size.height / 2 - halfHeight))
                trace.addLine(to: CGPoint(x: x, y: size.height / 2 + halfHeight))
            }
            trace.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }
}
