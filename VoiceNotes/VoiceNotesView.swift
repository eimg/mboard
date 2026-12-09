import SwiftUI
import UIKit

struct VoiceNotesView: View {
    @ObservedObject private var raj = ModelAssets.raj
    @ObservedObject private var nara = ModelAssets.nara
    @StateObject private var keyboard = KeyboardDictation.shared
    @ObservedObject var session: RecordingSession
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.timeZone) private var timeZone
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showingInformation = false
    @State private var showingModels = false
    @State private var confirmingClear = false
    @State private var clearFailed = false
    @State private var calendarStart: HistoryDatePicker.Start?
    @State private var pendingTranscript: UUID?
    @State private var visibleHistory = HistoryViewport()
    @ScaledMetric(relativeTo: .title3) private var transcriptLineSpacing: CGFloat = 12
    @ScaledMetric(relativeTo: .footnote) private var refinementSpacing: CGFloat = 10
    @ScaledMetric(relativeTo: .caption) private var modelCaptionTopPadding: CGFloat = 8
    @ScaledMetric(relativeTo: .subheadline) private var bannerTitleLeading: CGFloat = 8
    @ScaledMetric(relativeTo: .footnote) private var bannerInstructionLeading: CGFloat = 7
    @State private var transcriptToDelete: SavedTranscript?
    @State private var copied: UUID?
    private let blue = Color(uiColor: .systemBlue)
    private let listBackground = Color(uiColor: .systemBackground)

    var body: some View {
        let previous = session.unsaved == nil ? session.entries.dropFirst() : session.entries[...]
        let days = showingDictation ? [] : TranscriptDay.grouped(previous, calendar: historyCalendar)
        var savedDates = Set(days.map(\.date))
        if !showingDictation, let latest = session.entries.first {
            savedDates.insert(historyCalendar.startOfDay(for: latest.created))
        }
        return NavigationStack {
            recorder(days: days, savedDates: savedDates)
                .navigationTitle("Voice Notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button { showingInformation = true } label: {
                            Image(systemName: "info")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 7, height: 14)
                        }
                        .accessibilityLabel(AppInformation.title)
                        .accessibilityIdentifier("appInformation")
                        .disabled(session.phase != .ready)
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        if savedDates.count >= HistoryDatePicker.minimumSavedDays {
                            Button {
                                guard let newest = savedDates.max() else { return }
                                let day = visibleHistory.topDay().flatMap { savedDates.contains($0) ? $0 : nil } ?? newest
                                calendarStart = .init(day: day)
                            } label: {
                                Label("ရက်စွဲအလိုက် ရှာရန်", systemImage: "calendar")
                            }
                            .accessibilityIdentifier("historyCalendar")
                            .disabled(session.phase != .ready)
                        }
                        settingsMenu
                    }
                }
        }
        .alert("History could not be cleared. Try again.", isPresented: $clearFailed) {
            Button("OK", role: .cancel) {}
        }
        .alert("Clear all history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) {
                do { try session.clearHistory() }
                catch { clearFailed = true }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes every saved transcript on this device.")
        }
        .sheet(isPresented: $showingInformation) { AppInformation() }
        .sheet(isPresented: $showingModels) { SpeechModels(session: session) }
    }

    private var settingsMenu: some View {
        Menu {
            Button { showingModels = true } label: {
                Label("Speech Models", systemImage: "waveform")
            }.accessibilityIdentifier("speechModels")
            Button(role: .destructive) { confirmingClear = true } label: {
                Label("Clear History…", systemImage: "trash")
            }
            .disabled(session.entries.isEmpty)
            .accessibilityIdentifier("clearHistory")
        } label: {
            Label("Voice Notes Settings", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("voiceNotesSettings")
        .disabled(session.phase != .ready)
    }

    private func recorder(days: [TranscriptDay], savedDates: Set<Date>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if keyboard.active {
                keyboardSessionBanner.padding(.horizontal, 20).padding(.bottom, 8)
            }
            if session.entries.isEmpty && session.unsaved == nil && !showingDictation {
                GeometryReader { geometry in
                    ScrollView {
                    VStack(spacing: 16) {
                        Spacer(minLength: 24)
                        dictationControl(compact: false)
                            .padding(.top, 34)
                        feedback
                        Spacer(minLength: 24)
                    }.frame(maxWidth: .infinity)
                    .frame(minHeight: geometry.size.height)
                    }
                }
            } else {
                if #available(iOS 26.0, *) {
                    transcriptContent(days: days, savedDates: savedDates)
                        .safeAreaBar(edge: .bottom, spacing: 0) {
                            recordingControls
                                .background {
                                    // Keep history from competing with the mic and the floating tab bar.
                                    listBackground
                                        .ignoresSafeArea(edges: .bottom)
                                        .overlay(alignment: .top) {
                                            LinearGradient(colors: [.clear, listBackground],
                                                           startPoint: .top, endPoint: .bottom)
                                                .frame(height: 20)
                                                .offset(y: -20)
                                        }
                                }
                        }
                } else {
                    transcriptContent(days: days, savedDates: savedDates)
                    recordingControls
                }
            }
        }.frame(maxWidth: 640, maxHeight: .infinity)
        .frame(maxWidth: .infinity).tint(blue)
        .alert(item: $transcriptToDelete) { entry in
            Alert(title: Text("Delete transcript?"),
                  message: Text("This deletes this transcript and all its saved versions."),
                  primaryButton: .destructive(Text("Delete")) { session.delete(entry) },
                  secondaryButton: .cancel())
        }
        .onDisappear { session.backgrounded() }
        .onChange(of: session.message) { if let text = $0 { UIAccessibility.post(notification: .announcement, argument: text) } }
        .onChange(of: session.entries.first?.id) { _ in
            if let text = session.entries.first?.text { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }

    @ViewBuilder private func transcriptContent(days: [TranscriptDay], savedDates: Set<Date>) -> some View {
        if showingDictation {
            ScrollViewReader { scroll in
                ScrollView {
                    Text(session.draft).font(.title3).lineSpacing(transcriptLineSpacing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                        .accessibilityIdentifier("liveTranscript")
                    Color.clear.frame(height: 1).id("draftEnd").accessibilityHidden(true)
                }
                .onChange(of: session.draft) { _ in scroll.scrollTo("draftEnd", anchor: .bottom) }
            }
            .frame(maxHeight: .infinity)
        } else {
            history(days: days, savedDates: savedDates)
        }
    }

    private var recordingControls: some View {
        VStack(spacing: 12) {
            feedback
            dictationControl(compact: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, horizontalSizeClass == .compact && verticalSizeClass != .compact ? 24 : 12)
    }

    private var keyboardSessionBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    bannerIcon
                    bannerCopy
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    bannerIcon
                    bannerCopy
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button { keyboard.end() } label: {
                Label("မိုက်ပိတ်ရန်", systemImage: "mic.slash.fill")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityHint("MBoard တွင် အသံဖြင့် စာရိုက်ခြင်းကို ရပ်ပါမည်။")
            .accessibilityIdentifier("endKeyboardSession")
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var bannerIcon: some View {
        Image(systemName: "mic.circle.fill")
            .symbolRenderingMode(.hierarchical)
            .font(.title2)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }

    private var bannerCopy: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Back Tap ဖြင့် အသံရေးနေသည်")
                .font(.subheadline.weight(.semibold))
                .lineSpacing(bannerTitleLeading)
                .padding(.vertical, bannerTitleLeading / 2)
            Text("စာရေးနေရာသို့ ပြန်သွား၍ ဆက်ပြောပါ။ မိုက်ပိတ်ရန် Back Tap ထပ်လုပ်ပါ။")
                .font(.footnote).foregroundStyle(.secondary)
                .lineSpacing(bannerInstructionLeading)
                .padding(.vertical, bannerInstructionLeading / 2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func dictationControl(compact: Bool) -> some View {
        if !compact {
            recordButton(compact: false).buttonStyle(.plain)
        } else if #available(iOS 26.0, *) {
            recordButton(compact: true)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
        } else {
            recordButton(compact: true)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
        }
    }

    private var showingDictation: Bool {
        session.phase == .recording || session.phase == .transcribing
    }

    private func history(days: [TranscriptDay], savedDates: Set<Date>) -> some View {
        let latest = session.unsaved ?? session.entries.first
        return ScrollViewReader { proxy in
            List {
                if let latest {
                    row(latest, saved: session.unsaved == nil, latest: true)
                        .background(dayTracker(historyCalendar.startOfDay(for: latest.created), enabled: savedDates.count >= HistoryDatePicker.minimumSavedDays))
                        .id(latest.id)
                        .listRowSeparator(.hidden)
                }
                ForEach(days) { day in
                    Section {
                        ForEach(day.entries) { entry in
                            row(entry, saved: true)
                                .background(dayTracker(day.date, enabled: savedDates.count >= HistoryDatePicker.minimumSavedDays))
                                .id(entry.id)
                        }
                    } header: {
                        Text(day.date, format: historyFormat(date: .long, time: .omitted))
                            .padding(.horizontal, 24)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(listBackground)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(Color(uiColor: .separator)).frame(height: 1 / displayScale)
                            }
                            .listRowInsets(EdgeInsets())
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("historyDay-\(Int(day.date.timeIntervalSince1970))")
                    }
                }
            }.listStyle(.plain)
            .background(HistoryPositionMarker(viewport: visibleHistory, day: nil))
            .sheet(item: $calendarStart, onDismiss: {
                if let target = pendingTranscript {
                    pendingTranscript = nil
                    proxy.scrollTo(target, anchor: .top)
                }
            }) { start in
                HistoryDatePicker(dates: savedDates, calendar: historyCalendar, initial: start.day) { date in
                    let target: UUID?
                    if session.unsaved == nil, let latest, historyCalendar.isDate(latest.created, inSameDayAs: date) {
                        target = latest.id
                    } else {
                        target = days.first { $0.date == date }?.entries.first?.id
                    }
                    pendingTranscript = target
                    calendarStart = nil
                }
                .presentationDragIndicator(.visible)
            }
        }
    }

    @ViewBuilder private func dayTracker(_ date: Date, enabled: Bool) -> some View {
        if enabled { HistoryPositionMarker(viewport: visibleHistory, day: date) }
    }

    private var historyCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func historyFormat(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> Date.FormatStyle {
        Date.FormatStyle(date: date, time: time, locale: Locale(identifier: "my_MM"),
                         calendar: historyCalendar, timeZone: timeZone)
    }

    private func row(_ entry: SavedTranscript, saved: Bool, latest: Bool = false) -> some View {
        let alternate = entry.selectedAlternative
        let displayedText = alternate?.text ?? entry.text
        let available = (raj.enabled || nara.enabled) ? session.availableModels(for: entry) : []
        let refining = session.refiningModel(entry.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                Text(entry.created, format: historyFormat(date: latest ? .abbreviated : .omitted, time: .shortened))
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                TranscriptActionButton(symbol: copied == entry.id ? "checkmark" : "doc.on.doc",
                                       label: copied == entry.id ? "ကူးယူပြီးပါပြီ" : "စာကို ကူးယူရန်") {
                    UIPasteboard.general.string = displayedText
                    copied = entry.id
                }
                .frame(width: 44, height: 44)
                .task(id: copied) {
                    guard copied == entry.id else { return }
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    if !Task.isCancelled, copied == entry.id { copied = nil }
                }
                if saved || !entry.alternatives.isEmpty || !available.isEmpty {
                    Menu {
                        Section("စာသား ရွေးရန်") {
                            Picker("စာသား ရွေးရန်", selection: Binding(get: { alternate?.model }, set: { choice in
                                session.selectModel(choice, for: entry.id)
                                copied = nil
                            })) {
                                Text("Freococo").tag(nil as SpeechModel?)
                                ForEach(entry.alternatives, id: \.model.repositoryID) { result in
                                    Text(verbatim: result.model.name).tag(Optional(result.model))
                                }
                            }.pickerStyle(.inline)
                        }
                        if !available.isEmpty {
                            Section {
                                ForEach(available, id: \.repositoryID) { model in
                                    Button { session.refine(entry.id, with: model) { copied = nil } } label: {
                                        Label(model.name, systemImage: "waveform")
                                    }
                                }
                            }
                        }
                        ShareLink(item: displayedText)
                        if saved {
                            Button(role: .destructive) { transcriptToDelete = entry } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .accessibilityLabel("နောက်ထပ် လုပ်ဆောင်ချက်များ")
                    .accessibilityIdentifier("transcriptActions")
                }
            }
            if let model = refining {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("\(model.name) ဖြင့် ပြန်စစ်နေသည်…")
                        .font(.footnote).foregroundStyle(.secondary)
                        .lineSpacing(refinementSpacing / 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, refinementSpacing)
            }
            Text(verbatim: displayedText).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled).accessibilityIdentifier("transcript")
                .font(latest ? .title2.weight(.medium) : .body).lineSpacing(transcriptLineSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !entry.alternatives.isEmpty {
                Text(verbatim: alternate?.model.name ?? "Freococo")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, modelCaptionTopPadding)
            }
        }.padding(.bottom, 12)
    }

    @ViewBuilder private var feedback: some View {
        if let message = session.message {
            Text(message).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
            if session.needsSettings {
                Button("ဆက်တင် ဖွင့်ရန်") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            if session.unsaved != nil { Button("ပြန်သိမ်းရန်") { session.saveResult() } }
        }
    }

    private var label: String {
        switch session.phase {
        case .ready: return "တို့ပြီး ပြောပါ"
        case .requesting: return "မိုက်ခရိုဖုန်း ဖွင့်နေသည်…"
        case .recording: return "နားထောင်နေသည်…"
        case .transcribing: return "စာပြောင်းနေသည်…"
        }
    }

    private func recordButton(compact: Bool) -> some View {
        let listening = session.phase == .recording
        let busy = session.phase == .requesting || session.phase == .transcribing
        return Button {
            if listening { session.stop() } else { Task { await session.record() } }
        } label: {
            if compact {
                HStack(spacing: 10) {
                    glyph(busy: busy, listening: listening).font(.title3)
                    Text(label).font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
            } else {
                VStack(spacing: 24) {
                    ZStack {
                        Circle().fill(blue.opacity(0.06)).frame(width: 164, height: 164)
                        Circle().fill(blue.opacity(0.10)).frame(width: 138, height: 138)
                        Circle().fill(blue).frame(width: 112, height: 112)
                        glyph(busy: busy, listening: listening).font(.system(size: 44, weight: .medium)).foregroundStyle(.white)
                    }
                    Text(label).font(.title2.bold()).foregroundStyle(.primary)
                }
            }
        }
        .disabled(busy || session.unsaved != nil)
        .accessibilityIdentifier("record")
        .accessibilityLabel(listening ? "အသံသွင်းခြင်း ရပ်ရန်" : label)
    }

    @ViewBuilder private func glyph(busy: Bool, listening: Bool) -> some View {
        if busy { ProgressView().tint(.white) }
        else if listening { RecordingFeedback(readLevel: session.takeMeterLevel, reduceMotion: reduceMotion) }
        else { Image(systemName: "mic.fill") }
    }
}

/// Plain system buttons keep the whole 44-point cell tappable.
private struct TranscriptActionButton: UIViewRepresentable {
    let symbol: String
    let label: String
    let action: () -> Void

    final class Coordinator {
        var perform: () -> Void = {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.tintColor = .systemBlue
        button.setPreferredSymbolConfiguration(.init(pointSize: 16, weight: .medium), forImageIn: .normal)
        let handler: UIActionHandler = { [weak coordinator = context.coordinator] _ in coordinator?.perform() }
        button.addAction(UIAction(handler: handler), for: .primaryActionTriggered)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.perform = action
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = label
    }
}

/// A short history of microphone levels; updating this view does not redraw transcript history.
struct RecordingFeedback: View {
    let readLevel: () -> CGFloat
    let reduceMotion: Bool
    @State private var levels = Array(repeating: CGFloat.zero, count: 7)

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: "waveform")
            } else {
                HStack(spacing: 2) {
                    ForEach(levels.indices, id: \.self) { index in
                        Capsule().frame(width: 2.5, height: 4 + levels[index] * 17)
                    }
                }
                .task {
                    while !Task.isCancelled {
                        let next = readLevel()
                        withAnimation(.linear(duration: 0.09)) {
                            levels.removeFirst()
                            levels.append(next)
                        }
                        do { try await Task.sleep(nanoseconds: 90_000_000) }
                        catch { return }
                    }
                }
            }
        }
        .frame(width: 30, height: 22)
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
