import SwiftUI
import UIKit

struct HistoryDatePicker: View {
    static let minimumSavedDays = 7

    struct Start: Identifiable {
        let day: Date
        var id: Date { day }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let dates: Set<Date>
    let calendar: Calendar
    let select: (Date) -> Void
    @State private var month: Date
    private let months: [Date]
    private let locale = Locale(identifier: "my_MM")
    private let weekdays = ["နွေ", "လာ", "ဂါ", "ဟူး", "ကြာ", "သော", "နေ"]
    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7)

    init(dates: Set<Date>, calendar: Calendar, initial: Date, select: @escaping (Date) -> Void) {
        self.dates = dates
        self.calendar = calendar
        self.select = select
        months = Set(dates.compactMap { calendar.dateInterval(of: .month, for: $0)?.start }).sorted()
        _month = State(initialValue: calendar.dateInterval(of: .month, for: initial)?.start ?? initial)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    monthControls
                    if dynamicTypeSize.isAccessibilitySize {
                        // Seven columns leave too little room for large Burmese numerals.
                        ForEach(savedDays, id: \.self) { date in
                            Divider()
                            dayButton(number: calendar.component(.day, from: date), date: date)
                        }
                    } else {
                        monthGrid
                    }
                }.frame(maxWidth: 480).padding(.horizontal).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
            }
            .navigationTitle("ရက်စွဲ ရွေးရန်")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                SheetCloseItem(identifier: "closeHistoryCalendar", label: "ပိတ်ရန်") { dismiss() }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(500), .large])
    }

    private var savedDays: [Date] {
        (calendar.range(of: .day, in: .month, for: month) ?? 1..<1)
            .compactMap { Self.localDay($0, in: month, calendar: calendar) }
            .filter(dates.contains)
    }

    private var monthGrid: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(weekdays, id: \.self) { weekday in
                Text(verbatim: weekday)
                    .font(.custom("MyanmarSangamMN", size: 15, relativeTo: .subheadline))
                    .foregroundStyle(.secondary).padding(.vertical, 6)
            }
            ForEach(0..<(calendar.component(.weekday, from: month) - 1), id: \.self) { _ in
                Color.clear.accessibilityHidden(true)
            }
            ForEach(calendar.range(of: .day, in: .month, for: month) ?? 1..<1, id: \.self) { number in
                if let date = Self.localDay(number, in: month, calendar: calendar) {
                    dayButton(number: number, date: date)
                } else {
                    Color.clear.accessibilityHidden(true)
                }
            }
        }
    }

    static func localDay(_ number: Int, in month: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month], from: month)
        components.day = number
        guard let date = calendar.date(from: components), calendar.component(.day, from: date) == number else { return nil }
        return calendar.startOfDay(for: date)
    }

    private func monthName(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .year().month(.wide))
    }

    private var monthControls: some View {
        HStack {
            Menu {
                ForEach(months.reversed(), id: \.self) { date in
                    Button(monthName(date)) { month = date }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: monthName(month)).font(.headline)
                        .burmeseLineSpacing(relativeTo: .headline)
                    Image(systemName: "chevron.down").font(.caption)
                }.frame(minHeight: 44)
            }
            Spacer()
            monthArrow("chevron.left", label: "ယခင်လ", target: months.last { $0 < month })
                .accessibilityIdentifier("previousHistoryMonth")
            monthArrow("chevron.right", label: "နောက်လ", target: months.first { $0 > month })
        }
    }

    private func monthArrow(_ symbol: String, label: String, target: Date?) -> some View {
        Button {
            if let target { month = target }
        } label: {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label).disabled(target == nil)
    }

    private func dayButton(number: Int, date: Date) -> some View {
        let saved = dates.contains(date)
        return Button { select(date) } label: {
            let day = Text(verbatim: number.formatted(.number.locale(locale)))
                .font(.custom("MyanmarSangamMN", size: 20, relativeTo: .body))
            if dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 16) {
                    day.foregroundStyle(.tint)
                    Text(verbatim: date.formatted(Date.FormatStyle(locale: locale, calendar: calendar,
                                                                  timeZone: calendar.timeZone).weekday(.wide)))
                        .burmeseLineSpacing()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            } else {
                VStack(spacing: 1) {
                    day.lineLimit(1).minimumScaleFactor(0.65)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 3)
                    Circle().fill(saved ? Color.accentColor : .clear).frame(width: 5, height: 5)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(saved ? Color.primary : Color(uiColor: .tertiaryLabel))
        .disabled(!saved)
        .accessibilityLabel(date.formatted(Date.FormatStyle(date: .complete, time: .omitted,
            locale: locale, calendar: calendar, timeZone: calendar.timeZone)))
        .accessibilityIdentifier("calendarDay-\(Int(date.timeIntervalSince1970))")
    }
}

// Sample the visible row positions only when the user opens the calendar.
// List recycles its row views, so membership is weak and coordinates are read on demand.
@MainActor final class HistoryViewport {
    weak var boundsView: UIView?
    let rows = NSHashTable<HistoryPositionMarker.Marker>.weakObjects()

    func topDay() -> Date? {
        guard let boundsView, let window = boundsView.window else { return nil }
        var topY = CGFloat.infinity
        var day: Date?
        for row in rows.allObjects where row.window === window {
            let frame = row.convert(row.bounds, to: boundsView)
            if frame.intersects(boundsView.bounds), frame.minY < topY {
                topY = frame.minY
                day = row.day
            }
        }
        return day
    }
}

struct HistoryPositionMarker: UIViewRepresentable {
    let viewport: HistoryViewport
    let day: Date?

    final class Marker: UIView {
        var day: Date?
    }

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.accessibilityElementsHidden = true
        if day == nil { viewport.boundsView = marker } else { viewport.rows.add(marker) }
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) { marker.day = day }
}
