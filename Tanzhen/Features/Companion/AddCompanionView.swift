import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import UIKit
import Vision

struct AddCompanionView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    QRScannerView()
                } label: {
                    addRow(
                        icon: "qrcode.viewfinder",
                        title: "扫码添加",
                        detail: "用相机扫描，或从相册选择二维码"
                    )
                }
                .listRowBackground(Theme.C.surface)

                NavigationLink {
                    LookupView()
                } label: {
                    addRow(
                        icon: "number.square",
                        title: "输入探真 ID",
                        detail: "用对方分享的 ID 查看认识卡"
                    )
                }
                .listRowBackground(Theme.C.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.C.bg)
            .navigationTitle("添加同频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
            }
        }
    }

    private func addRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: Theme.S.md) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(Theme.C.accent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: Theme.S.xs) {
                Text(L10n.string(title))
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.text)
                Text(L10n.string(detail))
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
            }
        }
        .padding(.vertical, Theme.S.sm)
    }
}

enum RecognitionConnectionPoint: String, CaseIterable {
    case pace
    case responseStyle
    case interest
    case boundary
    case bio

    var title: String {
        switch self {
        case .pace: L10n.string("相处节奏")
        case .responseStyle: L10n.string("回应方式")
        case .interest: L10n.string("在意的话题")
        case .boundary: L10n.string("相处边界")
        case .bio: L10n.string("自我介绍")
        }
    }

    func value(in profile: PublicProfile) -> String? {
        switch self {
        case .pace:
            return Self.filled(profile.pace).map { L10n.string($0) }
        case .responseStyle:
            return Self.filled(profile.responseStyle).map { L10n.string($0) }
        case .interest:
            let tags = Self.topics(in: profile)
            return tags.isEmpty ? nil : tags.map { L10n.string($0) }.joined(separator: " · ")
        case .boundary:
            if let note = Self.filled(profile.boundaryNote) { return note }
            let boundaries = Self.boundaries(in: profile)
            return boundaries.isEmpty ? nil : boundaries.joined(separator: "\n")
        case .bio:
            return Self.filled(profile.bio)
        }
    }

    static func available(for profile: PublicProfile) -> [Self] {
        allCases.filter { $0.value(in: profile) != nil }
    }

    static func filled(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    static func topics(in profile: PublicProfile) -> [String] {
        var seen: Set<String> = []
        return (profile.interestTags + profile.tags)
            .compactMap { filled($0) }
            .filter { seen.insert($0).inserted }
    }

    static func boundaries(in profile: PublicProfile) -> [String] {
        profile.boundaries.compactMap { boundary in
            guard let key = filled(boundary.k) else { return nil }
            guard let value = filled(boundary.v) else { return L10n.string(key) }
            return L10n.string(key) + " · " + L10n.string(value)
        }
    }
}

struct ProfileInvitationComposer: View {
    let profile: PublicProfile
    let onSent: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPoint: RecognitionConnectionPoint?
    @State private var message = ""
    @State private var isSending = false
    @State private var error: String?

    private let maximumLength = 120

    private var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSend: Bool {
        selectedPoint != nil && !trimmedMessage.isEmpty && trimmedMessage.utf16.count <= maximumLength
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.S.lg) {
                    Text("选一项你有共鸣的内容，再给 \(profile.displayName) 留一句话。")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)

                    VStack(spacing: Theme.S.sm) {
                        ForEach(RecognitionConnectionPoint.available(for: profile), id: \.self) { point in
                            if let value = point.value(in: profile) {
                                choice(point, value: value)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: Theme.S.sm) {
                        Text("为什么想认识 ta？")
                            .font(Theme.F.name)
                            .foregroundStyle(Theme.C.text)
                        TextEditor(text: $message)
                            .accessibilityLabel("给对方的邀请留言")
                            .font(Theme.F.body)
                            .foregroundStyle(Theme.C.text)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 124)
                            .card(padding: Theme.S.sm)
                        Text("\(trimmedMessage.utf16.count)/\(maximumLength)")
                            .font(Theme.F.tiny)
                            .foregroundStyle(trimmedMessage.utf16.count > maximumLength ? Theme.C.danger : Theme.C.textMuted)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }

                    if let error {
                        Text(L10n.string(error))
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.danger)
                    }

                    Button(L10n.string(isSending ? "发送中…" : "发送同频邀请")) {
                        Task { await send() }
                    }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                    .disabled(!canSend || isSending)
                }
                .padding(Theme.S.screenH)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.C.bg.ignoresSafeArea())
            .navigationTitle("同频邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isSending)
                }
            }
        }
        .interactiveDismissDisabled(isSending)
    }

    private func choice(_ point: RecognitionConnectionPoint, value: String) -> some View {
        let selected = selectedPoint == point
        return Button {
            selectedPoint = point
        } label: {
            HStack(spacing: Theme.S.md) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Theme.C.accent : Theme.C.textMuted)
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    Text(point.title)
                        .font(Theme.F.name)
                        .foregroundStyle(Theme.C.text)
                    Text(value)
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textSoft)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .card(padding: Theme.S.md)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func send() async {
        guard let selectedPoint, !trimmedMessage.isEmpty, canSend, !isSending else { return }
        isSending = true
        error = nil
        defer { isSending = false }
        do {
            try await API.shared.requestProfileCompanion(
                to: profile.id,
                connectionPoint: selectedPoint.rawValue,
                message: trimmedMessage
            )
            onSent()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 真机二维码扫描。接受探真的 `tanzhen://u/<ID>` 链接或探真 ID；
/// ID 可为 1–16 位英文字母或数字；不接第三方扫描器，
/// 也不把相机画面或用于识码的相册图片上传。
struct QRScannerView: View {
    @State private var authorization = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var scannedPublicID: String?
    @State private var scanError: String?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isReadingPhoto = false

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            VStack(spacing: Theme.S.lg) {
                if authorization == .authorized {
                    CameraCodeScanner { raw in
                        resolve(raw)
                    } onError: { message in
                        scanError = message
                    }
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                            .stroke(Theme.C.border, lineWidth: 1)
                    }

                    Text("对准对方的探真二维码")
                        .font(Theme.F.body)
                        .foregroundStyle(Theme.C.text)
                    Text("二维码只会打开 ta 的认识卡；发送请求仍需 ta 同意。")
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                } else {
                    permissionState
                }

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label(
                        L10n.string(isReadingPhoto ? "正在识别…" : "从相册选择二维码"),
                        systemImage: "photo.on.rectangle"
                    )
                }
                .buttonStyle(OutlineButtonStyle(fullWidth: true))
                .disabled(isReadingPhoto)

                Text("也可以选择手机里保存的二维码图片；识别只在本机进行。")
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.textMuted)
                    .multilineTextAlignment(.center)

                if let scanError {
                    Text(L10n.string(scanError))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.danger)
                        .multilineTextAlignment(.center)
                }

                Spacer()
            }
            .padding(Theme.S.screenH)
        }
        .navigationTitle("扫码添加")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(
            get: { scannedPublicID != nil },
            set: { if !$0 { scannedPublicID = nil } }
        )) {
            if let scannedPublicID {
                PublicProfileView(publicId: scannedPublicID, requestSource: .direct)
            }
        }
        .onAppear { requestCameraIfNeeded() }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task { await scanPhoto(item) }
        }
    }

    private var permissionState: some View {
        VStack(spacing: Theme.S.md) {
            Image(systemName: "camera")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Theme.C.textMuted)
            Text("需要相机权限才能扫码")
                .font(Theme.F.body)
                .foregroundStyle(Theme.C.text)
            Text("相机画面只在你的设备上用于识别探真二维码。")
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.textMuted)
                .multilineTextAlignment(.center)

            if authorization == .denied || authorization == .restricted {
                Button("前往设置") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(OutlineButtonStyle())
            }
        }
        .padding(Theme.S.xxl)
    }

    private func requestCameraIfNeeded() {
        guard authorization == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                authorization = granted ? .authorized : .denied
            }
        }
    }

    private func resolve(_ raw: String) {
        guard scannedPublicID == nil else { return }
        if let publicID = TanzhenQRCode.publicID(from: raw) {
            scanError = nil
            scannedPublicID = publicID
        } else {
            scanError = L10n.string("这不是探真的二维码")
        }
    }

    private func scanPhoto(_ item: PhotosPickerItem) async {
        isReadingPhoto = true
        scanError = nil
        defer {
            isReadingPhoto = false
            selectedPhotoItem = nil
        }

        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                scanError = L10n.string("无法读取这张图片，请重新选择")
                return
            }

            let payloads = try await Task.detached(priority: .userInitiated) {
                try QRCodeImageDecoder.payloads(from: data)
            }.value

            guard let payload = payloads.first(where: { TanzhenQRCode.publicID(from: $0) != nil }) else {
                scanError = L10n.string(payloads.isEmpty
                    ? "这张图片里没有识别到二维码"
                    : "图片中的二维码不是探真的二维码")
                return
            }
            resolve(payload)
        } catch {
            scanError = L10n.string("无法识别这张图片，请重新选择")
        }
    }
}

/// 使用系统 Vision 在设备本地读取图片中的二维码，不上传相册内容。
enum QRCodeImageDecoder {
    static func payloads(from data: Data) throws -> [String] {
        do {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            let handler = VNImageRequestHandler(data: data, options: [:])
            try handler.perform([request])
            let payloads = (request.results ?? []).compactMap { $0.payloadStringValue }
            if !payloads.isEmpty { return payloads }
        } catch {
            if let fallbackPayloads = coreImagePayloads(from: data) {
                return fallbackPayloads
            }
            throw error
        }

        return coreImagePayloads(from: data) ?? []
    }

    private static func coreImagePayloads(from data: Data) -> [String]? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
              let detector = CIDetector(
                ofType: CIDetectorTypeQRCode,
                context: nil,
                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
              )
        else { return nil }

        return detector.features(in: image).compactMap {
            ($0 as? CIQRCodeFeature)?.messageString
        }
    }
}

private struct CameraCodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> CameraCodeScannerController {
        CameraCodeScannerController(onCode: onCode, onError: onError)
    }

    func updateUIViewController(_ uiViewController: CameraCodeScannerController, context: Context) {}
}

private final class CameraCodeScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.aipeini.tanzhen.qr-scanner")
    private let onCode: (String) -> Void
    private let onError: (String) -> Void
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var configured = false
    private var deliveredCode = false
    private var isVisible = false

    init(onCode: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        self.onCode = onCode
        self.onError = onError
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        previewLayer = layer

        sessionQueue.async { [weak self] in
            self?.configureSession()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        deliveredCode = false
        startScanningIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video) else {
            reportError("这台设备没有可用的相机")
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                reportError("相机暂时不可用")
                return
            }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                reportError("无法启动扫码")
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            configured = true
            session.startRunning()
        } catch {
            reportError("无法打开相机")
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !deliveredCode,
              let code = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first?.stringValue
        else { return }

        deliveredCode = true
        sessionQueue.async { [weak self] in self?.session.stopRunning() }
        onCode(code)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.isVisible else { return }
            self.deliveredCode = false
            self.startScanningIfNeeded()
        }
    }

    private func startScanningIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self, self.configured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    private func reportError(_ message: String) {
        DispatchQueue.main.async { [onError] in onError(message) }
    }
}
