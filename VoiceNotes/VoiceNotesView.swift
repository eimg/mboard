import SwiftUI
import UIKit

private extension View {
    @ViewBuilder func recorderScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

struct VoiceNotesView: View {
    @ObservedObject var session: RecordingSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.timeZone) private var timeZone
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showingInformation = false
    @State private var showingAbout = false
    @State private var confirmingClear = false
    @State private var clearFailed = false
    @State private var calendarStart: HistoryDatePicker.Start?
    @State private var pendingTranscript: UUID?
    @State private var visibleHistory = HistoryViewport()
    @ScaledMetric(relativeTo: .title3) private var transcriptLineSpacing: CGFloat = 12
    @State private var expandedTranslations: [UUID: TranslationTarget] = [:]
    @AppStorage("notes.translation.lastSuccessfulTarget", store: translationDefaults)
    private var preferredTarget = TranslationTarget.english

    private static let translationDefaults: UserDefaults = {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIPTS"] {
            let suite = "com.eimg.mboard.test.voiceNotes"
            let defaults = UserDefaults(suiteName: suite)!
            if fixture != "reload" { defaults.removePersistentDomain(forName: suite) }
            return defaults
        }
        #endif
        return .standard
    }()

    private var defaultTarget: TranslationTarget {
        if #available(iOS 18, *) { return preferredTarget }
        return .english
    }

    @State private var transcriptToDelete: SavedTranscript?
    private let blue = Color(uiColor: .systemBlue)

    private var listBackground: Color {
        let hasHistory = session.unsaved != nil || !session.entries.isEmpty
        return Color(uiColor: hasHistory && !showingDictation ? .systemGroupedBackground : .systemBackground)
    }

    var body: some View {
        let previous = session.unsaved == nil ? session.entries.dropFirst() : session.entries[...]
        let days = showingDictation ? [] : TranscriptDay.grouped(previous, calendar: historyCalendar)
        var savedDates = Set(days.map(\.date))
        if !showingDictation, let latest = session.entries.first {
            savedDates.insert(historyCalendar.startOfDay(for: latest.created))
        }
        let hasCalendar = savedDates.count >= HistoryDatePicker.minimumSavedDays
        return recorder(days: days, savedDates: savedDates)
            .recorderScrollEdge()
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if hasCalendar {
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
            .alert("History could not be cleared. Try again.", isPresented: $clearFailed) {
                Button("OK", role: .cancel) {}
            }
            .alert("Clear all history?", isPresented: $confirmingClear) {
                Button("Clear History", role: .destructive) {
                    do {
                        try session.clearHistory()
                        expandedTranslations.removeAll()
                    }
                    catch { clearFailed = true }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes every saved transcript and translation on this device.")
            }
            .sheet(isPresented: $showingInformation) { AppInformation() }
            .sheet(isPresented: $showingAbout) { AboutMSpeech() }
    }

    private var settingsMenu: some View {
        Menu {
            Button { showingAbout = true } label: {
                Label("About MSpeech", systemImage: "waveform")
            }.accessibilityIdentifier("aboutMSpeech")
            Button { showingInformation = true } label: {
                Label(AppInformation.title, systemImage: "info.circle")
            }.accessibilityIdentifier("appInformation")
            Button(role: .destructive) { confirmingClear = true } label: {
                Label("Clear History…", systemImage: "trash")
            }
            .disabled(session.entries.isEmpty)
            .accessibilityIdentifier("clearHistory")
        } label: {
            Label("MSpeech Lite Settings", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("voiceNotesSettings")
        .disabled(session.phase != .ready)
    }

    private func recorder(days: [TranscriptDay], savedDates: Set<Date>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if session.entries.isEmpty && session.unsaved == nil && !showingDictation {
                GeometryReader { geometry in
                    ScrollView {
                    VStack(spacing: 16) {
                        Spacer(minLength: 24)
                        dictationControl(compact: false)
                            .padding(.top, 34)
                        Spacer(minLength: 24)
                    }.frame(maxWidth: .infinity)
                    .frame(minHeight: geometry.size.height)
                    }
                }
            } else {
                transcriptContent(days: days, savedDates: savedDates)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        recordingControls
                    }
            }
        }.frame(maxWidth: 640, maxHeight: .infinity)
        .frame(maxWidth: .infinity).tint(blue)
        .background(listBackground.ignoresSafeArea())
        .overlay(alignment: .top) {
            ZStack {
                if let notice = session.notice {
                    RecorderToast(notice: notice) { session.dismissNotice(notice.id) }
                        .id(notice.id)
                        .transition(reduceMotion ? .opacity : .offset(y: -12).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.22), value: session.notice?.id)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            session.refreshPermission()
        }
        .alert(item: $transcriptToDelete) { entry in
            Alert(title: Text("Delete transcript?"),
                  message: Text("This deletes the transcript, all its versions and their translations."),
                  primaryButton: .destructive(Text("Delete")) {
                      session.delete(entry)
                      expandedTranslations[entry.id] = nil
                  },
                  secondaryButton: .cancel())
        }
        .onDisappear { session.backgrounded() }
        // Deleting the latest note also changes the first ID. Never read the previous note aloud.
        .onChange(of: session.entries.count) { [previous = session.entries.count] count in
            guard count > previous, UIApplication.shared.applicationState == .active,
                  let latest = session.entries.first else { return }
            UIAccessibility.post(notification: .announcement, argument: latest.text)
        }
    }

    @ViewBuilder private func transcriptContent(days: [TranscriptDay], savedDates: Set<Date>) -> some View {
        if showingDictation {
            ScrollViewReader { scroll in
                ScrollView {
                    Text(session.draft).font(.title3).lineSpacing(transcriptLineSpacing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.top, 24)
                        .padding(.bottom, 12)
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
        dictationControl(compact: true)
            // Preserve the history inset without tinting the translucent calendar behind a date.
            .opacity(calendarStart == nil ? 1 : 0)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, horizontalSizeClass == .compact && verticalSizeClass != .compact ? 24 : 12)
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
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(listBackground)
                            .listSectionSeparator(.hidden)
                            .listRowInsets(EdgeInsets())
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("historyDay-\(Int(day.date.timeIntervalSince1970))")
                    }
                }
            }.listStyle(.plain)
            .scrollContentBackground(.hidden)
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
        let displayedText = entry.displayedText
        let selection = $expandedTranslations[entry.id]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                let timestamp = Text(entry.created, format: historyFormat(date: latest ? .abbreviated : .omitted, time: .shortened))
                    .font(.footnote)
                Group {
                    if entry.alternatives.isEmpty {
                        timestamp
                    } else {
                        let model = Text(verbatim: alternate?.model.name ?? "Freococo").font(.caption)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 5) { timestamp; Text("·"); model }.fixedSize()
                            VStack(alignment: .leading, spacing: 2) { timestamp; model }
                        }
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if saved {
                    TranslationToggle(selection: selection, defaultTarget: defaultTarget)
                }
                CopyTranscriptButton(text: displayedText, inReader: false)
                    .id(alternate?.model)
                if saved {
                    Menu {
                        if !entry.alternatives.isEmpty {
                            Picker("စာသား ရွေးရန်", selection: Binding(get: { alternate?.model }, set: { choice in
                                session.selectModel(choice, for: entry.id)
                            })) {
                                Text("Freococo").tag(nil as SpeechModel?)
                                ForEach(entry.alternatives, id: \.model.repositoryID) { result in
                                    Text(verbatim: result.model.name).tag(Optional(result.model))
                                }
                            }.pickerStyle(.inline)
                        }
                        ShareLink(item: displayedText)
                        Button(role: .destructive) { transcriptToDelete = entry } label: {
                            Label("Delete", systemImage: "trash")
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
            TranscriptBody(session: session, entry: entry, saved: saved, latest: latest, selection: selection,
                           preferredTarget: $preferredTarget, defaultTarget: defaultTarget)
            if !saved {
                Divider().padding(.top, 8)
                Text("စာကို မသိမ်းနိုင်သေးပါ။ ကူးယူထားပါ သို့မဟုတ် ပြန်သိမ်းပါ။")
                    .font(.callout).foregroundStyle(.secondary)
                    .lineSpacing(transcriptLineSpacing / 2)
                    .fixedSize(horizontal: false, vertical: true)
                Button("ပြန်သိမ်းရန်") { session.saveResult() }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("retrySaveTranscript")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .listRowInsets(EdgeInsets(top: latest ? 16 : 6, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var label: String {
        switch session.phase {
        case .ready: return "တို့ပြီး ပြောပါ"
        case .requesting: return "မိုက်ခရိုဖုန်း ဖွင့်နေသည်…"
        case .recording: return "နားထောင်နေသည်…"
        case .transcribing: return "စာပြောင်းနေသည်…"
        }
    }

    private func dictationControl(compact: Bool) -> some View {
        let diameter: CGFloat = compact ? 64 : 112
        let ring: CGFloat = compact ? 8 : 13
        let listening = session.phase == .recording
        let busy = session.phase == .requesting || session.phase == .transcribing
        return Button {
            if listening { session.stop() } else { Task { await session.record() } }
        } label: {
            VStack(spacing: 24) {
                glyph(busy: busy, listening: listening)
                    .font(.system(size: compact ? 26 : 44, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: diameter, height: diameter)
                    .background(blue, in: Circle())
                    .padding(ring)
                    .background(blue.opacity(0.10), in: Circle())
                    .padding(ring)
                    .background(blue.opacity(0.06), in: Circle())
                    .contentShape(Circle())
                if !compact {
                    Text(label).font(.title2.bold()).foregroundStyle(.primary)
                }
            }
        }
        .buttonStyle(.plain)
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

private struct RecorderToast: View {
    let notice: RecordingSession.Notice
    let dismiss: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .callout) private var lineSpacing: CGFloat = 6

    private var icon: String {
        switch notice.kind {
        case .microphone: return "mic.slash.fill"
        case .permission: return "lock.fill"
        case .history: return "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(.blue)
                .frame(width: 26, height: 44)
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                message.fixedSize(horizontal: false, vertical: true)
                ScrollView { message }
            }
            if notice.kind == .permission {
                Button(action: dismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("ပိတ်ရန်")
                .accessibilityIdentifier("dismissRecorderNotice")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, notice.kind == .permission ? 6 : 20)
        .padding(.vertical, 6)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            if reduceTransparency {
                shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
                    .shadow(color: .black.opacity(0.14), radius: 9, y: 3)
            } else if #available(iOS 26, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                shape.fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.12), radius: 9, y: 3)
            }
        }
        .frame(maxWidth: 480)
        .task {
            UIAccessibility.post(notification: .announcement, argument: notice.text)
            guard notice.kind != .permission else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            dismiss()
        }
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(notice.text)
                .font(.callout)
                .lineSpacing(lineSpacing)
                .padding(.vertical, 6)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("recorderNotice")
            if notice.kind == .permission {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text("ဆက်တင် ဖွင့်ရန်").font(.callout.weight(.semibold)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("recorderSettings")
            }
        }
    }
}

private struct PreviewOverflow: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = nextValue() || value
    }
}

struct NoteText: View {
    let text: String
    let preview: Bool
    private let limit = 5

    var body: some View {
        Text(verbatim: text)
            .lineLimit(preview ? limit : nil)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if preview {
                    // Measure just one more line at the same width, font and line spacing.
                    GeometryReader { previewSize in
                        Text(verbatim: text)
                            .lineLimit(limit + 1)
                            .fixedSize(horizontal: false, vertical: true)
                            .background {
                                GeometryReader { probe in
                                    Color.clear.preference(key: PreviewOverflow.self,
                                                           value: probe.size.height > previewSize.size.height + 0.5)
                                }
                            }
                            .hidden()
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}

private struct TranscriptBody: View {
    let session: RecordingSession
    let entry: SavedTranscript
    let saved: Bool
    let latest: Bool
    @Binding var selection: TranslationTarget?
    @Binding var preferredTarget: TranslationTarget
    let defaultTarget: TranslationTarget
    @ScaledMetric(relativeTo: .title3) private var leading: CGFloat = 12
    @State private var truncated = false
    @State private var reading = false
    @State private var transient = NoteTranslationState()
    @State private var pendingPreference: TranslationTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            content(preview: true)
            if truncated {
                Button { reading = true } label: {
                    Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("expandTranscript")
            }
        }
        .onPreferenceChange(PreviewOverflow.self) { truncated = $0 }
        .sheet(isPresented: $reading) {
            NavigationStack {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            content(preview: false)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 24)
                    }
                    .onChange(of: selection != nil) { visible in
                        if visible { scroll.scrollTo("translationStart", anchor: .top) }
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    SheetCloseItem(identifier: "closeTranscript") { reading = false }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        if saved {
                            TranslationToggle(selection: $selection, defaultTarget: defaultTarget, inReader: true)
                        }
                        CopyTranscriptButton(text: entry.displayedText, inReader: true)
                            .accessibilityIdentifier("copyFullTranscript")
                    }
                }
            }
            .presentationDragIndicator(.visible)
        }
    }

    // Cached-to-cached switches also complete immediately, even though both have a result.
    private func completedSelection(for request: NoteTranslationRequest) -> TranslationTarget? {
        let key = request.cacheKey
        return entry.translations[key] != nil || transient.unsaved[key] != nil ? request.target : nil
    }

    @ViewBuilder private func content(preview: Bool) -> some View {
        NoteText(text: entry.displayedText, preview: preview)
            .accessibilityIdentifier(preview ? "transcript" : "fullTranscript")
            .font(preview && latest ? .title2.weight(.medium) : .body)
            .lineSpacing(leading)
            .padding(.vertical, leading / 2)
        if saved, let selection {
            let request = NoteTranslationRequest(entry, target: selection)
            Divider().padding(.top, 8).id("translationStart")
            NoteTranslationResult(session: session, request: request, translations: entry.translations,
                                  preview: preview, active: !preview || !reading, transient: $transient) { language in
                pendingPreference = language
                self.selection = language
            }
            .id(request.cacheKey)
            .task(id: completedSelection(for: request)) {
                guard pendingPreference == selection, completedSelection(for: request) != nil else { return }
                preferredTarget = selection
                pendingPreference = nil
            }
        }
    }
}

struct CopyTranscriptButton: View {
    let text: String
    let inReader: Bool
    var translationLanguage: String?
    @State private var copied = false

    var body: some View {
        let label = translationLanguage.map { "Copy \($0) translation" } ?? (inReader ? "Copy transcript" : "စာကို ကူးယူရန်")
        let confirmation = inReader || translationLanguage != nil ? "Copied" : "ကူးယူပြီးပါပြီ"
        TranscriptActionButton(symbol: copied ? "checkmark" : "doc.on.doc",
                               label: copied ? confirmation : label, highlighted: copied) {
            UIPasteboard.general.string = text
            copied = true
        }
        .frame(width: 44, height: 44)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { copied = false }
        }
    }
}

/// Plain system buttons keep the whole 44-point cell tappable.
struct TranscriptActionButton: UIViewRepresentable {
    let symbol: String
    let label: String
    let highlighted: Bool
    let action: () -> Void

    final class Coordinator {
        var perform: () -> Void = {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setPreferredSymbolConfiguration(.init(pointSize: 16, weight: .medium), forImageIn: .normal)
        let handler: UIActionHandler = { [weak coordinator = context.coordinator] _ in coordinator?.perform() }
        button.addAction(UIAction(handler: handler), for: .primaryActionTriggered)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.perform = action
        button.tintColor = highlighted ? .systemBlue : .secondaryLabel
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = label
    }
}

/// A short history of microphone levels; updating this view does not redraw transcript history.
struct RecordingFeedback: View {
    let readLevel: () -> CGFloat
    let reduceMotion: Bool
    private static let restingHeights: [CGFloat] = [4, 9, 6, 14, 7, 10, 4]
    @State private var levels = Array(repeating: CGFloat.zero, count: Self.restingHeights.count)

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: "waveform")
            } else {
                HStack(spacing: 2) {
                    ForEach(levels.indices, id: \.self) { index in
                        let base = Self.restingHeights[index]
                        Capsule().frame(width: 2.5, height: base + levels[index] * (22 - base))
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
