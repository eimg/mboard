import UIKit

/// A scrolling display meter. Its gain and decay never affect captured audio.
struct SpeechWaveform {
    enum Style { case toolbar, panel }
    private let size: CGSize
    private let interval: TimeInterval
    private var levels: [CGFloat]
    private var phraseID: UUID?
    private var lastSampleTime: TimeInterval = 0

    init(style: Style = .toolbar) {
        size = style == .panel ? CGSize(width: 132, height: 42) : CGSize(width: 32, height: 24)
        interval = style == .panel ? 0.08 : 0.1
        levels = Array(repeating: 0, count: style == .panel ? 29 : 13)
    }

    mutating func image(phrase: UUID?, rms: Float) -> UIImage {
        // Expand conversational levels and leave the noise floor quiet.
        let fraction = rms > 0 ? min(1, max(0, (20 * log10(rms) + 55) / 37)) : 0
        return draw(phrase: phrase, sample: CGFloat(pow(fraction, 0.8)))
    }

    mutating func image(phrase: UUID?, level: Int) -> UIImage {
        // MSpeech publishes levels on an eight-step scale.
        draw(phrase: phrase, sample: min(1, CGFloat(max(0, level)) / 6))
    }

    private mutating func draw(phrase: UUID?, sample: CGFloat) -> UIImage {
        let now = ProcessInfo.processInfo.systemUptime
        if phrase != phraseID || lastSampleTime == 0 {
            phraseID = phrase
            levels = Array(repeating: 0, count: levels.count)
            lastSampleTime = now
        }
        // Keep short peaks within each interval. Extra UI updates must not
        // speed up the trace or erase a peak before it scrolls into view.
        let elapsed = Int((now - lastSampleTime) / interval)
        let steps = min(levels.count, elapsed)
        let last = levels.count - 1
        if steps > 0 {
            let previous = levels[last]
            levels.removeFirst(steps)
            levels.append(contentsOf: repeatElement(previous, count: steps))
            levels[last] *= 0.58
            lastSampleTime += Double(elapsed) * interval
        }
        levels[last] = max(levels[last], (sample * 24).rounded() / 24)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let pitch = size.width / CGFloat(levels.count)
            let trace = UIBezierPath()
            trace.lineWidth = pitch * 0.62
            trace.lineCapStyle = .round
            for (index, value) in levels.enumerated() {
                let position = CGFloat(index) / CGFloat(last)
                let taper = 0.84 + 0.16 * sin(.pi * position)
                let halfHeight = 0.4 + value * taper * (size.height / 2 - trace.lineWidth / 2 - 0.5)
                let x = (CGFloat(index) + 0.5) * pitch
                trace.move(to: CGPoint(x: x, y: size.height / 2 - halfHeight))
                trace.addLine(to: CGPoint(x: x, y: size.height / 2 + halfHeight))
            }
            trace.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }
}
