import AVFAudio
import SwiftUI
import UIKit

private enum VoiceRecordingPhase {
    case idle
    case recording
    case ready
}

struct VoiceRecorderSheet: View {
    let onSend: (Data, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = VoiceMessageRecorder()

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()
                ScrollView {
                    content
                        .padding(Theme.S.xxl)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .navigationTitle("语音消息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.R.sheet)
        .task { await recorder.preparePermission() }
        .onChange(of: recorder.phase) { _, phase in
            guard phase == .ready, let prepared = recorder.preparedVoice() else { return }
            onSend(prepared.data, prepared.durationMs)
            dismiss()
        }
        .onDisappear { recorder.cleanup() }
    }

    @ViewBuilder
    private var content: some View {
        if recorder.permissionDenied {
            VStack(spacing: Theme.S.lg) {
                Image(systemName: "mic.slash")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.C.textMuted)
                Text("需要麦克风权限才能录语音")
                    .font(Theme.F.heading)
                    .foregroundStyle(Theme.C.text)
                    .multilineTextAlignment(.center)
                Text("探真只会在你点击结束后发送录音；收到后只保存在双方手机。可以在系统设置中重新允许麦克风权限。")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                Button("前往设置") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(OutlineButtonStyle())
            }
        } else {
            VStack(spacing: Theme.S.xl) {
                Text(recorder.durationText)
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.C.text)
                    .monospacedDigit()

                switch recorder.phase {
                case .idle:
                    recordButton
                    Text("最长 60 秒。点击结束后会直接发送。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                        .multilineTextAlignment(.center)
                case .recording:
                    Button { recorder.stopRecording() } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .background(Theme.C.danger)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("结束并发送录音")
                    Text("正在录音…点击结束即发送")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.danger)
                case .ready:
                    ProgressView("正在发送…")
                        .tint(Theme.C.accent)
                }

                if let error = recorder.error {
                    Text(L10n.string(error))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.danger)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    private var recordButton: some View {
        Button { recorder.startRecording() } label: {
            Image(systemName: "mic.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(Theme.C.accent)
                .clipShape(Circle())
        }
        .disabled(!recorder.permissionGranted)
        .accessibilityLabel("开始录音")
    }
}

@MainActor
private final class VoiceMessageRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let maximumDuration: TimeInterval = 60

    @Published private(set) var phase: VoiceRecordingPhase = .idle
    @Published private(set) var durationMs = 0
    @Published private(set) var permissionGranted = false
    @Published private(set) var permissionDenied = false
    @Published var error: String?

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var recordingURL: URL?

    var durationText: String { ChatMessage.durationText(milliseconds: durationMs) }

    override init() {
        super.init()
        observeAudioSession()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func preparePermission() async {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            permissionGranted = true
        case .denied:
            permissionDenied = true
        case .undetermined:
            let granted = await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
            permissionGranted = granted
            permissionDenied = !granted
        @unknown default:
            permissionDenied = true
        }
    }

    func startRecording() {
        guard permissionGranted, phase == .idle else { return }
        error = nil
        durationMs = 0

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .spokenAudio,
                options: [.defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true)

            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("tanzhen-voice-\(UUID().uuidString)")
                .appendingPathExtension("m4a")
            recordingURL = url
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = false
            guard recorder.prepareToRecord(), recorder.record(forDuration: Self.maximumDuration) else {
                throw NSError(domain: "TanzhenVoice", code: 1)
            }

            self.recorder = recorder
            phase = .recording
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateDuration() }
            }
        } catch {
            failRecording("暂时无法开始录音，请稍后再试")
        }
    }

    func stopRecording() {
        guard phase == .recording else { return }
        durationMs = min(60_000, max(0, Int((recorder?.currentTime ?? 0) * 1_000)))
        guard durationMs >= 250 else {
            failRecording("录音太短了，请重新录制")
            return
        }
        timer?.invalidate()
        timer = nil
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        phase = .ready
    }

    func preparedVoice() -> (data: Data, durationMs: Int)? {
        guard phase == .ready,
              durationMs > 0,
              let recordingURL,
              let data = try? Data(contentsOf: recordingURL),
              !data.isEmpty
        else {
            failRecording("没有读取到录音，请重新录制")
            return nil
        }
        return (data, durationMs)
    }

    func cleanup() {
        discardRecording()
        deactivateAudioSession()
    }

    private func updateDuration() {
        guard phase == .recording else { return }
        durationMs = min(60_000, max(0, Int((recorder?.currentTime ?? 0) * 1_000)))
        if durationMs >= 60_000 { stopRecording() }
    }

    private func deleteRecording() {
        if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
        recordingURL = nil
    }

    private func discardRecording() {
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        timer?.invalidate()
        timer = nil
        deleteRecording()
        durationMs = 0
        phase = .idle
    }

    private func failRecording(_ message: String) {
        discardRecording()
        deactivateAudioSession()
        error = L10n.string(message)
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(recorderAudioSessionInterrupted(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(recorderAudioRouteChanged(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    @objc nonisolated func recorderAudioSessionInterrupted(_ notification: Notification) {
        let rawValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        Task { @MainActor [weak self] in self?.handleInterruption(rawValue: rawValue) }
    }

    @objc nonisolated func recorderAudioRouteChanged(_ notification: Notification) {
        let rawValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        Task { @MainActor [weak self] in self?.handleRouteChange(rawValue: rawValue) }
    }

    private func handleInterruption(rawValue: UInt?) {
        guard let rawValue,
              AVAudioSession.InterruptionType(rawValue: rawValue) == .began
        else { return }

        if phase == .recording {
            failRecording("录音被系统中断了，请重新录制")
        }
    }

    private func handleRouteChange(rawValue: UInt?) {
        guard let rawValue,
              AVAudioSession.RouteChangeReason(rawValue: rawValue) == .oldDeviceUnavailable
        else { return }

        // 耳机或蓝牙设备断开时立刻停止，避免私密语音意外切到扬声器。
        if phase == .recording {
            failRecording("录音设备断开了，请重新录制")
        }
    }

    private func deactivateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if !flag {
                failRecording("录音失败了，请重新录制")
            } else if phase == .recording {
                stopRecording()
            }
        }
    }

}

@MainActor
final class ChatVoicePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playingID: String?
    @Published private(set) var downloadingID: String?
    @Published private(set) var failedID: String?
    @Published private(set) var progress: Double = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var temporaryURL: URL?
    private var loadGeneration = UUID()

    override init() {
        super.init()
        observeAudioSession()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func toggle(ownerID: Int, peerID: Int, voice: ChatVoiceAttachment) async {
        if playingID == voice.id {
            stop()
            return
        }

        stop()
        let generation = UUID()
        loadGeneration = generation
        failedID = nil
        downloadingID = voice.id
        do {
            let data = try await ChatLocalStore.shared.mediaData(
                ownerID: ownerID,
                peerID: peerID,
                attachmentID: voice.id
            )
            guard loadGeneration == generation else { return }
            play(data: data, voice: voice, generation: generation)
        } catch {
            guard loadGeneration == generation else { return }
            downloadingID = nil
            failedID = voice.id
            stopAudioResources()
        }
    }

    /// 阅后即焚信的段语音只在内存里，不落盘：直接用内存数据播放。
    /// 播放仍需一个临时文件给 AVAudioPlayer，stop 时即删（见 stopAudioResources）。
    func toggle(voice: ChatVoiceAttachment, data: Data) {
        if playingID == voice.id {
            stop()
            return
        }
        stop()
        let generation = UUID()
        loadGeneration = generation
        failedID = nil
        play(data: data, voice: voice, generation: generation)
    }

    private func play(data: Data, voice: ChatVoiceAttachment, generation: UUID) {
        do {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("tanzhen-playback-\(UUID().uuidString)")
                .appendingPathExtension("m4a")
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            temporaryURL = url

            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)

            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            guard player.prepareToPlay(), player.play() else {
                throw NSError(domain: "TanzhenVoice", code: 2)
            }

            self.player = player
            downloadingID = nil
            playingID = voice.id
            progress = 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateProgress() }
            }
        } catch {
            guard loadGeneration == generation else { return }
            downloadingID = nil
            failedID = voice.id
            stopAudioResources()
        }
    }

    func stop() {
        loadGeneration = UUID()
        playingID = nil
        downloadingID = nil
        progress = 0
        stopAudioResources()
    }

    private func updateProgress() {
        guard let player, player.duration > 0 else { return }
        progress = min(1, player.currentTime / player.duration)
    }

    private func stopAudioResources() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        if let temporaryURL { try? FileManager.default.removeItem(at: temporaryURL) }
        temporaryURL = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(playerAudioSessionInterrupted(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(playerAudioRouteChanged(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    @objc nonisolated func playerAudioSessionInterrupted(_ notification: Notification) {
        let rawValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        Task { @MainActor [weak self] in
            guard let rawValue,
                  AVAudioSession.InterruptionType(rawValue: rawValue) == .began
            else { return }
            self?.stop()
        }
    }

    @objc nonisolated func playerAudioRouteChanged(_ notification: Notification) {
        let rawValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        Task { @MainActor [weak self] in
            guard let rawValue,
                  AVAudioSession.RouteChangeReason(rawValue: rawValue) == .oldDeviceUnavailable
            else { return }
            // 不自动切到扬声器；用户可在确认环境后再次轻点播放。
            self?.stop()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.stop() }
    }
}
