import AVFoundation
import SwiftUI

struct SavedAudioView: View {
    static let title = "သိမ်းထားသောအသံများ"
    var closeMenu: (() -> Void)? = nil
    @Environment(\.calendar) private var calendar
    @ObservedObject private var library = SavedAudioLibrary.shared
    @StateObject private var speech = NoteSpeech()
    @State private var calendarStart: HistoryDatePicker.Start?
    @State private var deleting: [SavedAudio] = []
    @State private var managingVoices = false
    private enum Action { case play, share }
    @State private var request: (id: UUID, action: Action)?
    @State private var sharing: SavedAudio?

    var body: some View {
        let groups = Dictionary(grouping: library.items) { calendar.startOfDay(for: $0.created) }
        let days = groups.keys.sorted(by: >)
        SpeechMenuPage(identifier: "closeSavedAudio", closeMenu: closeMenu) {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if library.items.isEmpty {
                            empty
                        }
                        ForEach(days, id: \.self) { date in
                            Text(date.formatted(date: .long, time: .omitted))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.top, 8).id(date)
                            ForEach(groups[date, default: []]) { item in
                                card(item)
                            }
                        }
                    }.padding().frame(maxWidth: 760).frame(maxWidth: .infinity)
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle(Self.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        if days.count >= HistoryDatePicker.minimumSavedDays, let newest = days.first {
                            Button { calendarStart = .init(day: newest) } label: {
                                Label("ရက်စွဲအလိုက် ရှာရန်", systemImage: "calendar")
                            }
                        }
                        Menu {
                            Button { managingVoices = true } label: {
                                Label("Manage Voices", systemImage: "speaker.wave.2")
                            }
                            Divider()
                            Button(role: .destructive) { deleting = library.items } label: {
                                Label("Clear Saved Audio", systemImage: "trash")
                            }.disabled(library.items.isEmpty)
                        } label: { Label("More", systemImage: "ellipsis") }
                        .menuOrder(.fixed)
                        .accessibilityIdentifier("savedAudioOptions")
                    }
                }
                .navigationDestination(isPresented: $managingVoices) {
                    ReadingVoicesView().toolbar {
                        if let closeMenu {
                            SheetCloseItem(identifier: "closeSavedVoices", placement: .navigationBarTrailing,
                                           action: closeMenu)
                        }
                    }
                }
                .sheet(item: $calendarStart) { start in
                    HistoryDatePicker(dates: Set(days), calendar: calendar, initial: start.day) { day in
                        calendarStart = nil
                        scroll.scrollTo(day, anchor: .top)
                    }
                }
            }
        }
        .onAppear { library.refresh() }
        .onDisappear(perform: interrupt)
        .onReceive(NotificationCenter.default.publisher(for: .willStartKeyboardDictation)) { _ in interrupt() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in interrupt() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                interrupt()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                interrupt()
            }
        }
        .onChange(of: request.flatMap { library.files[$0.id] }) { file in
            if let request, file != nil, let item = library.items.first(where: { $0.id == request.id }) {
                perform(item, action: request.action)
            }
        }
        .onChange(of: request.flatMap { library.failures[$0.id] }) { failure in
            if failure != nil { cancelRequest() }
        }
        .sheet(item: $sharing) { item in
            if let file = library.files[item.id] { AudioShareSheet(file: file.url) }
        }
        .onChange(of: managingVoices) { if $0 { interrupt() } }
        .onChange(of: calendarStart?.day) { if $0 != nil { cancelRequest() } }
        .onChange(of: deleting.isEmpty) { if !$0 { cancelRequest() } }
        .alert(deleting.count == 1 ? "Delete saved audio?" : "Clear saved audio?",
               isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
               presenting: deleting) { entries in
            Button("Delete", role: .destructive) {
                if case let .savedAudio(id) = speech.source, entries.contains(where: { $0.id == id }) {
                    speech.close()
                }
                library.delete(entries)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This permanently deletes the saved text and audio. Voice notes will stay.") }
        .alert(library.notice ?? "", isPresented: Binding(get: { library.notice != nil },
                                                          set: { if !$0 { library.notice = nil } })) {
            Button("OK") { library.notice = nil }
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.circle").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("No Saved Audio").font(.headline)
            Text("ကီးဘုတ် သို့မဟုတ် MSpeech Lite မှ အသံထွက်ဖတ်ရန် စာကို ဖွင့်ပြီး သိမ်းရန် ခလုတ်ကို နှိပ်ပါ။")
                .burmeseLineSpacing().foregroundStyle(.secondary)
            Label("Save Audio", systemImage: "arrow.down.to.line").font(.subheadline)
        }
        .multilineTextAlignment(.center).padding(.top, 64).padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }

    private func cancelRequest() {
        if let request { library.cancelPriority(request.id) }
        request = nil
    }

    private func interrupt() {
        cancelRequest()
        speech.close()
    }

    private func perform(_ item: SavedAudio, action: Action) {
        interrupt()
        guard let file = library.files[item.id] else {
            if case .missingVoice = library.failures[item.id] {
                managingVoices = true
                return
            }
            request = (item.id, action)
            library.prepare(item.id)
            return
        }
        switch action {
        case .share: sharing = item
        case .play: speech.playFile(file.url, source: .savedAudio(item.id))
        }
    }

    @ViewBuilder private func status(_ item: SavedAudio) -> some View {
        if library.failures[item.id] == nil {
            HStack(spacing: 6) {
                if let file = library.files[item.id] {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                    Text("Ready").accessibilityIdentifier("savedAudioReady")
                    Text("· " + SavedTranscript.elapsed(file.duration)).monospacedDigit().foregroundStyle(.secondary)
                } else if library.rendering == item.id {
                    ProgressView().controlSize(.small).tint(.accentColor).accessibilityHidden(true)
                    Text("Preparing…").accessibilityIdentifier("savedAudioPreparing")
                } else {
                    Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text("Waiting").accessibilityIdentifier("savedAudioWaiting")
                }
            }
            .font(.footnote.weight(.medium))
            .frame(minHeight: 20)
        }
    }

    private func card(_ item: SavedAudio) -> some View {
        let active = speech.source == .savedAudio(item.id)
        let waiting = request?.id == item.id
        return VStack(alignment: .leading, spacing: 6) {
            SavedReadingText(text: item.text)
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.voice.name + " · " + String(format: "%g×", item.speed))
                    Text(item.created, style: .time)
                }
                .font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !active || speech.original == nil {
                    TranscriptActionButton(symbol: waiting ? "xmark.circle" : "waveform.circle.fill",
                                           label: waiting ? "Cancel request" : "Play saved audio", highlighted: true) {
                        if waiting { cancelRequest() } else { perform(item, action: .play) }
                    }.frame(width: 44, height: 44).accessibilityIdentifier("playSavedAudio")
                }
                CopyTranscriptButton(text: item.text, inReader: false)
                Menu {
                    Button { perform(item, action: .share) } label: {
                        Label("Share Audio", systemImage: "square.and.arrow.up")
                    }
                    ShareLink(item: item.text) { Label("Share Text", systemImage: "text.quote") }
                    Divider()
                    Button(role: .destructive) { deleting = [item] } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .menuOrder(.fixed)
                .foregroundStyle(.secondary).accessibilityLabel("More").accessibilityIdentifier("savedAudioMenu")
            }
            status(item)
            if active, let original = speech.original {
                OriginalPlaybackControls(playback: original).environmentObject(speech)
            } else if active, let error = speech.playbackError {
                Text(error).font(.footnote)
            } else if let error = library.failures[item.id] {
                switch error {
                case .missingVoice(let voice):
                    Label("Download \(voice.name) in Manage Voices to prepare this audio.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Manage Voices") { managingVoices = true }
                case .generation:
                    Label("Couldn’t prepare audio.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Retry") { cancelRequest(); library.prepare(item.id) }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savedAudioCard")
    }
}

private struct SavedReadingText: View {
    let text: String
    @State private var expanded = false
    var body: some View {
        Button { expanded.toggle() } label: {
            Text(verbatim: text).font(.title3).burmeseLineSpacing(relativeTo: .title3)
                .multilineTextAlignment(.leading).lineLimit(expanded ? nil : 5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.plain).accessibilityHint(expanded ? "Collapse" : "Expand")
    }
}

private struct AudioShareSheet: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
