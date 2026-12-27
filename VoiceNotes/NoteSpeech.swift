import AVFoundation
import Combine
import SwiftUI

/// A single renderer for the entire screen, including sheets.
@MainActor
final class NoteSpeech: ObservableObject {
    enum Source: Equatable {
        case reader
        case savedAudio(UUID)
        case note(UUID)
        case editor(UUID)
        case translation(UUID, String)
    }

    let voice: ReadAloud
    @Published private(set) var source: Source?

    @Published private(set) var original: OriginalPlayback?
    @Published private(set) var paragraph: Int?
    @Published private(set) var playbackError: String?

    func replay(_ entry: SavedTranscript, url: URL, at time: TimeInterval? = nil, editing: Bool = false) {
        guard Self.canPlay, let recording = entry.recording else { return }
        let target: Source = editing ? .editor(entry.id) : .note(entry.id)
        if source == target, let original {
            if let time { original.seek(time, resume: true) }
            else { original.togglePause() }
            return
        }
        playFile(url, source: target, paragraphs: recording.paragraphs, at: time)
    }

    func playFile(_ url: URL, source target: Source, paragraphs: [TimeInterval] = [], at time: TimeInterval? = nil) {
        guard Self.canPlay else { return }
        leaveSource()
        source = target
        do {
            let playback = try OriginalPlayback(url: url, paragraphs: paragraphs, owner: self)
            original = playback
            try playback.start(at: time ?? 0)
        } catch {
            playbackFailed()
        }
    }

    fileprivate func highlight(_ index: Int?) {
        if paragraph != index { paragraph = index }
    }

    fileprivate func playbackFailed() {
        original?.stop()
        original = nil
        paragraph = nil
        if case .savedAudio = source { playbackError = "Couldn’t play saved audio." }
        else { playbackError = "Couldn’t play the recording." }
    }

    private var listening: AnyCancellable?

    init() {
        voice = ReadAloud()
        listening = voice.$active.combineLatest($original).sink { active, original in
            SavedAudioLibrary.shared.setListening(active || original != nil)
        }
    }

    static var canPlay: Bool {
        RecordingSession.shared.phase == .ready && !KeyboardDictation.shared.active && !KeyboardDictation.shared.starting
    }

    func play(_ text: String, from source: Source, target: String? = nil) {
        guard Self.canPlay else { return }
        if self.source == source && voice.active {
            voice.togglePause()
            return
        }
        if self.source != source || original != nil || playbackError != nil { leaveSource() }
        self.source = source
        voice.start(text, limit: .reader, savedNote: source != .reader, target: target ?? (source == .reader ? nil : "my"), current: { [weak self] in
            self?.source == source && Self.canPlay
        }, prepare: {})
    }

    // A navigation change must stop playback and forget the previous text.
    // The same app renderer can still serve the next source until idle expiry.
    func leaveSource() {
        guard source != nil else { return }
        // File playback never uses the model. Its completion must neither
        // unload it nor extend the idle timer from the last synthesized read.
        if original == nil && playbackError == nil { voice.stop(discardReplay: true) }
        resetSource()
    }

    func close() {
        // There can still be a warm renderer between sources.
        voice.close()
        resetSource()
    }

    private func resetSource() {
        original?.stop()
        original = nil
        paragraph = nil
        playbackError = nil
        source = nil
    }

    func stopReader(discardReplay: Bool = false) {
        if source == .reader { voice.stop(discardReplay: discardReplay) }
        else { leaveSource() }
    }

    func stopNote(_ id: UUID) {
        if source == .note(id) || source == .editor(id) { leaveSource() }
        else { stopTranslation(id) }
    }

    func stopTranslation(_ id: UUID) {
        if case let .translation(note, _) = source, note == id { leaveSource() }
    }
}

@MainActor
final class OriginalPlayback: NSObject, ObservableObject, AVAudioPlayerDelegate {
    // AVAudioPlayer.play() may activate the audio session synchronously.
    // Keep player commands in tap order, separate from main-actor UI state.
    private let commands = DispatchQueue(label: "MSpeech.OriginalPlayback", qos: .userInitiated)
    private let player: AVAudioPlayer
    private let paragraphs: [TimeInterval]
    private weak var owner: NoteSpeech?
    private var timer: Task<Void, Never>?
    private var ownsSession = false
    @Published private(set) var paused = false
    @Published private(set) var position: TimeInterval = 0
    @Published var rate: Float = 1 {
        didSet { commands.async { [player, rate] in player.rate = rate } }
    }
    let duration: TimeInterval

    init(url: URL, paragraphs: [TimeInterval], owner: NoteSpeech) throws {
        player = try AVAudioPlayer(contentsOf: url)
        duration = player.duration
        self.paragraphs = paragraphs
        self.owner = owner
        super.init()
        player.delegate = self
        player.enableRate = true
    }

    func start(at time: TimeInterval) throws {
        let audio = AVAudioSession.sharedInstance()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: audio)
        center.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: audio)
        try audio.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
        ownsSession = true
        seek(time)
        play()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self else { return }
                if !self.paused { await self.update() }
            }
        }
    }

    private func play() {
        commands.async { [weak self, player] in
            if !player.play() {
                Task { @MainActor in self?.owner?.playbackFailed() }
            }
        }
    }

    private func update() async {
        let previous = position
        let time: TimeInterval = await withCheckedContinuation { continuation in
            commands.async { [player] in continuation.resume(returning: player.currentTime) }
        }
        guard !Task.isCancelled, !paused, previous == position else { return }
        position = time
        highlightPosition()
    }

    private func highlightPosition() {
        owner?.highlight(paragraphs.lastIndex { $0 <= position + 0.02 })
    }

    func seek(_ time: TimeInterval, resume: Bool = false) {
        position = min(max(0, duration - 0.01), max(0, time))
        commands.async { [player, position] in player.currentTime = position }
        highlightPosition()
        if resume && paused { togglePause() }
    }

    func togglePause() {
        paused.toggle()
        if paused { commands.async { [player] in player.pause() } }
        else { play() }
    }

    func stop() {
        timer?.cancel()
        NotificationCenter.default.removeObserver(self)
        // Finish any queued playback before handing audio back to the mic.
        commands.sync {
            player.delegate = nil
            player.stop()
        }
        owner = nil
        guard ownsSession else { return }
        ownsSession = false
        let audio = AVAudioSession.sharedInstance()
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            audio.deactivate(options: [.notifyOthersOnDeactivation]) { _, _ in }
            return
        }
        #endif
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
    }

    @objc nonisolated private func interrupted() {
        Task { @MainActor in owner?.close() }
    }

    @objc nonisolated private func routeChanged(_ note: Notification) {
        if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            interrupted()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if flag { owner?.leaveSource() } else { owner?.playbackFailed() }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in owner?.playbackFailed() }
    }
}

struct NoteListenButton: View {
    @EnvironmentObject private var speech: NoteSpeech
    let entry: SavedTranscript
    let session: RecordingSession
    var inReader = false

    var body: some View {
        let failed = speech.source == .note(entry.id) && speech.playbackError != nil
        if entry.recording != nil && !failed {
            TranscriptActionButton(symbol: "waveform.circle.fill", label: "Play original recording",
                                   highlighted: speech.source == .note(entry.id) && speech.original != nil) {
                speech.replay(entry, url: session.recordingURL(entry.id))
            }
            .frame(width: 44, height: 44)
            .accessibilityIdentifier(inReader ? "playFullOriginal" : "playOriginal")
        } else {
            NoteSpeaker(source: .note(entry.id), text: entry.displayedText)
        }
    }
}

struct OriginalPlaybackControls: View {
    @EnvironmentObject private var speech: NoteSpeech
    @ObservedObject var playback: OriginalPlayback
    @State private var scrubbing: TimeInterval?

    private var positionLabel: String {
        if case .savedAudio = speech.source { return "Saved audio position" }
        return "Original recording position"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(SavedTranscript.elapsed(scrubbing ?? playback.position))
                Slider(value: Binding(get: { scrubbing ?? playback.position }, set: { scrubbing = $0 }),
                       in: 0...playback.duration, onEditingChanged: { editing in
                    if !editing, let value = scrubbing { playback.seek(value); scrubbing = nil }
                })
                .accessibilityLabel(positionLabel)
                .accessibilityValue(SavedTranscript.elapsed(playback.position))
                .accessibilityAdjustableAction { direction in
                    playback.seek(playback.position + (direction == .increment ? 10 : -10))
                }
                Text(SavedTranscript.elapsed(playback.duration))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                PlaybackSpeed(rate: $playback.rate)
                Spacer(minLength: 0)
                Button { playback.togglePause() } label: {
                    Label(playback.paused ? "Resume" : "Pause", systemImage: playback.paused ? "play.fill" : "pause.fill")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }.accessibilityIdentifier("pauseOriginal")
                Button { speech.leaveSource() } label: {
                    Label("Stop", systemImage: "stop.fill").labelStyle(.iconOnly).frame(width: 44, height: 44)
                }.accessibilityIdentifier("stopOriginal")
            }.buttonStyle(.borderless)
        }
    }
}

struct NoteSpeaker: View {
    @EnvironmentObject private var speech: NoteSpeech
    let source: NoteSpeech.Source
    let text: String
    var target: String? = nil
    private var translation: Bool {
        if case .translation = source { return true }
        return false
    }

    var body: some View {
        TranscriptActionButton(symbol: "speaker.wave.2.fill",
                               label: translation ? "Read translation aloud" : "Read note aloud",
                               highlighted: false) {
            speech.play(text, from: source, target: target)
        }
        .frame(width: 44, height: 44)
        .accessibilityIdentifier(translation ? "readTranslation" : "readNote")
    }
}

private struct PlaybackSpeed: View {
    @Binding var rate: Float

    var body: some View {
        Picker("Playback speed", selection: $rate) {
            Text("0.8×").tag(Float(0.8))
            Text("1×").tag(Float(1))
            Text("1.2×").tag(Float(1.2))
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 178)
        .accessibilityIdentifier("noteSpeed")
    }
}

struct NotePlayback: View {
    @EnvironmentObject private var speech: NoteSpeech
    let source: NoteSpeech.Source

    var body: some View {
        if speech.source == source {
            if let playback = speech.original {
                OriginalPlaybackControls(playback: playback)
            } else if let error = speech.playbackError {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            } else {
                NotePlaybackControls(voice: speech.voice)
            }
        }
    }
}

private struct NotePlaybackControls: View {
    @ObservedObject var voice: ReadAloud

    var body: some View {
        if voice.isPreparing {
            SpeechPreparationLabel()
                .font(.subheadline)
                .padding(.horizontal, 12)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
                .accessibilityIdentifier("noteSpeechStatus")
        } else if !voice.status.isEmpty {
            Text([voice.status, voice.sectionProgress].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary).burmeseLineSpacing(relativeTo: .footnote)
                .padding(.vertical, 6)
                .frame(minHeight: 40)
                .accessibilityIdentifier("noteSpeechStatus")
        }
        if voice.active {
            HStack(spacing: 4) {
                PlaybackSpeed(rate: $voice.rate)
                Spacer(minLength: 0)
                Button { voice.togglePause() } label: {
                    Label(voice.paused ? "Resume" : "Pause", systemImage: voice.paused ? "play.fill" : "pause.fill")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }.accessibilityIdentifier("pauseNote")
                Button { voice.stop() } label: {
                    Label("Stop", systemImage: "stop.fill").labelStyle(.iconOnly).frame(width: 44, height: 44)
                }.accessibilityIdentifier("stopNote")
            }.buttonStyle(.borderless)
        }
    }
}

struct ReaderDraft {
    var text = ""
    var undo: String?
    var notice = ""

    mutating func clear() {
        undo = text
        text = ""
        notice = ""
    }
}

struct TextReader: View {
    @Binding var draft: ReaderDraft
    @ObservedObject var voice: ReadAloud
    @Binding var managingVoices: Bool
    @EnvironmentObject private var speech: NoteSpeech
    @FocusState private var editing: Bool
    @State private var selected = ReadingVoice.selected
    @State private var installed = ReadingVoice.installed
    @State private var saveError: String?
    @State private var saved: SavedAudio?
    @ObservedObject private var library = SavedAudioLibrary.shared

    private var savedID: UUID? {
        guard let saved, voice.systemCode(draft.text) == nil, saved.voice == selected,
              saved.speed == voice.rate, saved.text.utf8.elementsEqual(draft.text.utf8) else { return nil }
        return saved.id
    }

    @ViewBuilder private func savedStatus(_ id: UUID) -> some View {
        Group {
            if library.files[id] != nil {
                Label("Saved audio ready", systemImage: "checkmark.circle")
            } else if library.rendering == id {
                HStack { ProgressView(); Text("Preparing saved audio…") }
            } else if library.failures[id] != nil {
                Text("Open Saved Audio in the menu to retry.")
            } else {
                Label("Saved · Waiting", systemImage: "clock")
            }
        }
        .font(.subheadline).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("readerSavedStatus")
    }

    private func refreshVoices() {
        installed = ReadingVoice.installed
        selected = ReadingVoice.selected
    }

    private var voiceMenu: some View {
        let title = voice.systemCode(draft.text).map(SystemReading.name) ?? selected?.name ?? "အသံရွေးရန်"
        return Menu {
            voice.languageOptions()
            ForEach(installed) { choice in
                Button {
                    speech.close()
                    voice.language = "my"
                    if !choice.select() { draft.notice = "Couldn’t select this voice." }
                    refreshVoices()
                } label: {
                    if choice == selected && title == selected?.name { Label(choice.name, systemImage: "checkmark") }
                    else { Text(choice.name) }
                }
            }
            Divider()
            Button("Manage Voices") {
                editing = false
                speech.close()
                managingVoices = true
            }
        } label: {
            HStack(spacing: 5) {
                Label(title, systemImage: "waveform").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption)
            }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }
        .accessibilityLabel("Voice, " + title)
        .accessibilityValue(installed.count == 1 ? "1 installed voice" : "\(installed.count) installed voices")
        .accessibilityIdentifier("readerVoice")
        .onAppear(perform: refreshVoices)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshVoices()
        }
        .onReceive(NotificationCenter.default.publisher(for: VoiceDownloads.libraryChanged)) { _ in
            refreshVoices()
        }
        .onChange(of: editing) { focused in
            if !focused { refreshVoices() }
        }
        .onChange(of: managingVoices) { showing in
            if showing { editing = false }
            else { refreshVoices() }
        }
    }

    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let count = ReadingLimit.reader.count(draft.text)
        let warning = count == nil ? ReadingLimit.reader.message : draft.notice
        ViewThatFits(in: .vertical) {
            content(count: count, warning: warning)
            ScrollView { content(count: count, warning: warning) }
        }
        .scrollDismissesKeyboard(.immediately)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: 640, maxHeight: .infinity)
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture { editing = false }
        }
    }

    private func content(count: Int?, warning: String) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                // Keep the draft's full text height out of ViewThatFits. The
                // editor scrolls within the space left by the reader controls.
                Color.clear
                    .frame(minHeight: vertical == .compact ? 76 : 120, maxHeight: .infinity)
                    .overlay {
                        TextEditor(text: Binding(get: { draft.text }, set: { value in
                            guard !value.utf8.elementsEqual(draft.text.utf8) else { return }
                            speech.stopReader(discardReplay: true)
                            draft = ReaderDraft(text: value)
                        }))
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($editing)
                        .accessibilityLabel("Text to read aloud").accessibilityIdentifier("readerText")
                        .overlay(alignment: .topLeading) {
                            if draft.text.isEmpty {
                                Text("ဖတ်ပြစေလိုသော စာကို ရိုက်ထည့်ပါ သို့မဟုတ် ကူးထည့်ပါ။")
                                    .font(.body).foregroundStyle(.secondary)
                                    .padding(.horizontal, 5).padding(.top, 8).allowsHitTesting(false)
                            }
                        }
                    }
                    .burmeseLineSpacing()
                Divider()
                HStack {
                    if let count {
                        Text(verbatim: count.formatted() + " / " + ReadingLimit.reader.units.formatted())
                            .foregroundStyle(.secondary).monospacedDigit()
                            .accessibilityIdentifier("readerCount")
                    }
                    Spacer()
                    Button(draft.undo == nil ? "Clear" : "Undo") {
                        speech.stopReader(discardReplay: true)
                        if let undo = draft.undo { draft = ReaderDraft(text: undo) }
                        else { draft.clear() }
                    }
                    .disabled(draft.text.isEmpty && draft.undo == nil)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("readerClear")
                }.font(.subheadline)
                .contentShape(Rectangle()).onTapGesture { editing = false }
            }
            .padding(.horizontal, 16).padding(.top, 10)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            if let saveError = saveError ?? speech.playbackError {
                Text(saveError).font(.footnote).foregroundStyle(.secondary)
            } else if voice.status == ReadAloud.reading {
                Text(voice.status).font(.subheadline).foregroundStyle(.secondary).burmeseLineSpacing(relativeTo: .subheadline)
                    .padding(.vertical, 6)
            } else if !warning.isEmpty || (!voice.active && !voice.status.isEmpty) {
                Text(warning.isEmpty ? voice.status : warning)
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .burmeseLineSpacing(relativeTo: .footnote)
                    .accessibilityIdentifier("readerNotice")
            }
            if let original = speech.original, case .savedAudio = speech.source {
                OriginalPlaybackControls(playback: original)
            } else {
                if let id = savedID { savedStatus(id) }
                readerControls(count: count)
            }
        }
    }

    @ViewBuilder private func readerControls(count: Int?) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        layout {
            voiceMenu
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            PlaybackSpeed(rate: $voice.rate)
        }.padding(.horizontal, 2)
        let needsVoice = selected == nil && voice.systemCode(draft.text) == nil
        HStack {
            Button {
                editing = false
                draft.notice = ""
                if needsVoice { managingVoices = true }
                else if !voice.active, let id = savedID, let file = library.files[id] {
                    // Saved speed is baked into the file. Start at normal file speed.
                    speech.playFile(file.url, source: .savedAudio(id))
                    if speech.playbackError != nil { library.refresh() }
                } else { speech.play(draft.text, from: .reader) }
            } label: {
                if needsVoice {
                    Label("အသံရွေးချယ်ရန်", systemImage: "arrow.down.circle")
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity)
                } else if voice.isPreparing {
                    SpeechPreparationLabel(color: .white).frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: voice.active && !voice.paused ? "pause.fill" : "play.fill")
                            .accessibilityHidden(true)
                        Text(voice.active ? (voice.paused ? "Resume" : "Pause") : "အသံထွက်ဖတ်ပါ")
                            .multilineTextAlignment(.center)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint(voice.isPreparing ? "Pause" : "")
            .disabled(!needsVoice && (count == nil || draft.text.allSatisfy(\.isWhitespace) || draft.text.utf8.contains(0)))
            .accessibilityIdentifier("readerPlay")
            if voice.active {
                Button { voice.stop() } label: {
                    Label("Stop", systemImage: "stop.fill")
                }.buttonStyle(SpeechIconStyle()).accessibilityIdentifier("readerStop")
            }
            if voice.systemCode(draft.text) == nil, let selected {
                SaveAudioButton(text: draft.text, voice: selected, speed: voice.rate, error: $saveError, saved: $saved)
                    .onChange(of: saved?.id) { id in
                        if id != nil { editing = false }
                    }
            }
        }
        .buttonBorderShape(.capsule).controlSize(.large).font(.headline)
        .burmeseLineSpacing(relativeTo: .headline)
    }
}

struct RecordingPreferences: View {
    @ObservedObject var session: RecordingSession
    @Environment(\.dismiss) private var dismiss
    var closeMenu: (() -> Void)? = nil
    @AppStorage(RecordingRetention.key, store: RecordingRetention.preferences) private var retention = RecordingRetention.defaultValue
    @State private var confirming = false

    var body: some View {
        let saved = session.entries.filter { $0.recording != nil }
        SpeechMenuPage(identifier: "closeRecordings", closeMenu: closeMenu) {
            Form {
                Section {
                    Picker("Keep Original Recordings", selection: $retention) {
                        ForEach(RecordingRetention.allCases, id: \.self) { value in
                            Text(value.title).tag(value)
                        }
                    }.pickerStyle(.inline)
                } footer: {
                    Text("By default, new notes keep the original audio until you delete it. Choose Off to save only text for future notes. Audio stays on this device, outside backups, and uses about 15 MB per hour.")
                }
                if !saved.isEmpty {
                    Section {
                        Button("Delete All Recordings…", role: .destructive) { confirming = true }
                    } footer: {
                        Text("Existing recordings keep their original expiration dates. Deleting audio keeps your text and translations.")
                    }
                }
            }
            .navigationTitle("Original Recordings")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Delete all original recordings?", isPresented: $confirming) {
                Button("Delete Recordings", role: .destructive) {
                    session.deleteRecordings(saved)
                    if let closeMenu { closeMenu() } else { dismiss() }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This permanently deletes saved audio for all notes, including hidden notes. Your text and translations will stay.") }
        }
    }
}
