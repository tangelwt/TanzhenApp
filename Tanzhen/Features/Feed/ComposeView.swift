import SwiftUI
import PhotosUI
import UIKit

struct ComposeView: View {
    let defaultMood: String?
    var onPosted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var mood: String?
    @State private var visibility: Visibility = .public
    @State private var guestVisible = false
    @State private var busy = false
    @State private var error: String?
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var selectedImages: [PreparedPostImage] = []
    @State private var preparingImages = false
    @State private var selectedVideoItem: PhotosPickerItem?
    @State private var preparedVideo: PreparedPostVideo?
    @State private var videoCategory: PostVideoCategory = .daily
    @State private var preparingVideo = false
    /// 发布时的视频阶段（压缩/上传）与进度 0...1。
    @State private var videoStage: String?
    @State private var videoProgress: Double = 0
    @FocusState private var focused: Bool

    private let tags = ["情绪", "成长", "心情", "生活"]

    var body: some View {
        NavigationStack {
            composerContent
                .navigationTitle("写下一段片刻")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                            .foregroundStyle(Theme.C.textMuted)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.string(busy ? "保存中…" : "完成")) { Task { await submit() } }
                            .orangeToolbarButton()
                            .disabled(!canSubmit || busy)
                    }
                }
        }
        .onAppear {
            mood = defaultMood
            focused = true
        }
        .onChange(of: selectedPhotoItems) { _, items in
            Task { await prepareImages(from: items) }
        }
        .onChange(of: selectedVideoItem) { _, item in
            Task { await prepareVideo(from: item) }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.R.sheet)
    }

    private var composerContent: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.S.lg) {
                    TextEditor(text: $text)
                        .font(Theme.F.body)
                        .lineSpacing(Theme.bodyLineSpacing)
                        .foregroundStyle(Theme.C.text)
                        .scrollContentBackground(.hidden)
                        .padding(Theme.S.sm)
                        .background(Theme.C.surface)
                        .frame(minHeight: 160)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                                .stroke(Theme.C.border, lineWidth: 1)
                        )
                        .focused($focused)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("把这一刻写下来。不必完整，也不必讨好谁。")
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.textMuted)
                                    .padding(.top, Theme.S.lg)
                                    .padding(.leading, Theme.S.md + 1)
                                    .allowsHitTesting(false)
                            }
                        }

                    FlowRow(spacing: Theme.S.sm) {
                        ForEach(tags, id: \.self) { t in
                            Button {
                                mood = (mood == t) ? nil : t
                            } label: {
                                Text("# \(L10n.string(t))")
                                    .font(Theme.F.caption)
                                    .foregroundStyle(mood == t ? Theme.C.text : Theme.C.textMuted)
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 12)
                                    .background(mood == t ? Theme.moodColor(for: t) : Theme.C.surfaceMuted)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: Theme.S.sm) {
                        PhotosPicker(selection: $selectedPhotoItems, maxSelectionCount: 4, matching: .images) {
                            Label("添加图片（最多 4 张）", systemImage: "photo.on.rectangle")
                                .font(Theme.F.caption)
                                .foregroundStyle(Theme.C.accent)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                                .background(Theme.C.surfaceMuted)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                        }

                        if preparingImages {
                            HStack(spacing: Theme.S.xs) {
                                ProgressView()
                                Text("正在准备图片…")
                            }
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.textMuted)
                        }

                        if !selectedImages.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Theme.S.sm) {
                                    ForEach(selectedImages) { image in
                                        ZStack(alignment: .topTrailing) {
                                            Image(uiImage: image.image)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 76, height: 76)
                                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button))
                                            Button {
                                                selectedImages.removeAll { $0.id == image.id }
                                                selectedPhotoItems = []
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .foregroundStyle(.white, Theme.C.textMuted)
                                                    .font(.system(size: 18))
                                            }
                                            .offset(x: 5, y: -5)
                                        }
                                    }
                                }
                                .padding(.horizontal, 3)
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    videoSection

                    VStack(alignment: .leading, spacing: Theme.S.sm) {
                        Text("把这一刻放在哪里？")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textMuted)
                        FlowRow(spacing: Theme.S.sm) {
                            ForEach([Visibility.public, .companions, .private]) { v in
                                Button {
                                    visibility = v
                                    if v != .public { guestVisible = false }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: v.icon).font(.system(size: 11))
                                        Text(visibilityTitle(for: v))
                                    }
                                    .font(Theme.F.caption)
                                    .foregroundStyle(visibility == v ? Theme.C.accent : Theme.C.textMuted)
                                    .padding(.vertical, 7)
                                    .padding(.horizontal, 12)
                                    .background(visibility == v ? Theme.C.accentSoft : Theme.C.surfaceMuted)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(visibility == v ? Theme.C.accentMuted : Theme.C.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("可见范围：\(visibilityTitle(for: v))")
                            }
                        }
                        if visibility == .public {
                            Toggle("也允许未登录访客看到", isOn: $guestVisible)
                                .font(Theme.F.caption)
                                .tint(Theme.C.accent)
                        }
                    }

                    HStack(alignment: .top) {
                        Text(visibilityHint)
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.textMuted)
                        Spacer()
                        Text("\(text.count)/500")
                            .font(Theme.F.tiny)
                            .foregroundStyle(text.count > 500 ? Theme.C.danger : Theme.C.textMuted)
                    }

                    if let error {
                        Text(L10n.string(error)).font(Theme.F.caption).foregroundStyle(Theme.C.danger)
                    }

                    Color.clear.frame(height: Theme.S.xl)
                }
                .padding(Theme.S.xl)
                // 点编辑区外空白收键盘：背景层手势，编辑器/按钮等
                // 子控件点击优先，不抢；下滑拖动由下面交互式收键盘。
                .background {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { focused = false }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var videoSection: some View {
        VStack(alignment: .leading, spacing: Theme.S.sm) {
            PhotosPicker(selection: $selectedVideoItem, matching: .videos) {
                Label(
                    L10n.string(preparedVideo == nil ? "添加视频（60 秒 / 50MB 以内）" : "换一段视频"),
                    systemImage: "video"
                )
                .font(Theme.F.caption)
                .foregroundStyle(Theme.C.accent)
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .background(Theme.C.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
            }
            .disabled(busy || preparingVideo)

            if preparingVideo {
                HStack(spacing: Theme.S.xs) {
                    ProgressView()
                    Text("正在准备视频…")
                }
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
            }

            if let preparedVideo {
                HStack(alignment: .top, spacing: Theme.S.md) {
                    ZStack {
                        Theme.C.surfaceMuted
                        if let poster = preparedVideo.poster {
                            Image(uiImage: poster)
                                .resizable()
                                .scaledToFill()
                        }
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.white.opacity(0.92), Color.black.opacity(0.25))
                    }
                    .frame(width: 96, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))

                    VStack(alignment: .leading, spacing: Theme.S.sm) {
                        Text("时长 \(PostVideoLimits.durationText(seconds: preparedVideo.durationSeconds))")
                            .font(Theme.F.caption)
                            .foregroundStyle(Theme.C.textSoft)

                        FlowRow(spacing: Theme.S.sm) {
                            ForEach(PostVideoCategory.allCases) { category in
                                Button {
                                    videoCategory = category
                                } label: {
                                    Text(L10n.string(category.label))
                                        .font(Theme.F.caption)
                                        .foregroundStyle(videoCategory == category ? Theme.C.accent : Theme.C.textMuted)
                                        .padding(.vertical, 6)
                                        .padding(.horizontal, 12)
                                        .background(videoCategory == category ? Theme.C.accentSoft : Theme.C.surfaceMuted)
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule().stroke(
                                                videoCategory == category ? Theme.C.accentMuted : Theme.C.border,
                                                lineWidth: 1
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                                .disabled(busy)
                                .accessibilityLabel("视频分类：\(L10n.string(category.label))")
                            }
                        }

                        Button("移除视频") { removeVideo() }
                            .font(Theme.F.tiny)
                            .foregroundStyle(Theme.C.danger)
                            .buttonStyle(.plain)
                            .disabled(busy)
                    }
                    Spacer()
                }
            }

            if let videoStage {
                VStack(alignment: .leading, spacing: Theme.S.xs) {
                    ProgressView(value: videoProgress)
                        .tint(Theme.C.accent)
                    Text("\(L10n.string(videoStage)) \(Int((videoProgress * 100).rounded()))%")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)
                }
            }
        }
    }

    private func prepareVideo(from item: PhotosPickerItem?) async {
        guard let item else { return }
        preparingVideo = true
        error = nil
        defer { preparingVideo = false }
        do {
            guard let picked = try await item.loadTransferable(type: PickedVideoFile.self) else {
                error = L10n.string("这段视频读不出来，请换一段")
                return
            }
            let prepared = try await PostVideoPreparer.prepare(url: picked.url)
            if let old = preparedVideo {
                try? FileManager.default.removeItem(at: old.sourceURL)
            }
            preparedVideo = prepared
        } catch {
            // 校验失败（超时长/超大小）把原因直接告诉用户，旧视频保持不变。
            self.error = error.localizedDescription
        }
        selectedVideoItem = nil
    }

    private func removeVideo() {
        if let preparedVideo {
            try? FileManager.default.removeItem(at: preparedVideo.sourceURL)
        }
        preparedVideo = nil
        selectedVideoItem = nil
    }

    private var visibilityHint: String {
        switch visibility {
        case .private: L10n.string("只留在你的记录里，其他人不会看到。")
        case .public: L10n.string(guestVisible ? "未登录访客也能看到这条片刻。你可以随时撤回。" : "只给已登录的探真人看。")
        case .companions: L10n.string("只让已经同频的人看见")
        }
    }

    private func visibilityTitle(for visibility: Visibility) -> String {
        switch visibility {
        case .private: L10n.string("只写给自己")
        case .public: L10n.string("放到遇见里")
        case .companions: L10n.string("仅同频可见")
        }
    }

    private var canSubmit: Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !preparingImages && !preparingVideo
            && (!t.isEmpty || !selectedImages.isEmpty || preparedVideo != nil)
            && t.count <= 500
    }

    private func submit() async {
        busy = true; error = nil
        defer {
            busy = false
            videoStage = nil
            videoProgress = 0
        }
        do {
            var imageIDs: [String] = []
            for image in selectedImages {
                imageIDs.append(try await API.shared.uploadPostImage(image.data))
            }
            let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let preparedVideo {
                try await submitWithVideo(preparedVideo, content: content, imageIDs: imageIDs)
            } else {
                _ = try await API.shared.createPost(
                    content: content,
                    mood: mood,
                    visibility: visibility,
                    imageIDs: imageIDs,
                    guestVisible: guestVisible
                )
            }
            onPosted()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 压缩（中等质量）→ 复核大小 → multipart 上传到 POST /api/posts，全程有进度。
    /// 失败时保留已选视频和文字，用户可以直接重试。
    private func submitWithVideo(
        _ prepared: PreparedPostVideo,
        content: String,
        imageIDs: [String]
    ) async throws {
        videoStage = L10n.string("正在压缩视频…")
        videoProgress = 0
        let compressedURL = try await PostVideoPreparer.compress(sourceURL: prepared.sourceURL) { value in
            Task { @MainActor in videoProgress = value }
        }
        defer { try? FileManager.default.removeItem(at: compressedURL) }

        let probe = try await PostVideoPreparer.probe(url: compressedURL)
        if let message = PostVideoLimits.validationMessage(
            durationSeconds: probe.durationSeconds,
            fileSize: probe.fileSize
        ) {
            throw APIError.server(message)
        }

        videoStage = L10n.string("正在上传视频…")
        videoProgress = 0
        _ = try await API.shared.createPostWithVideo(
            content: content,
            mood: mood,
            visibility: visibility,
            imageIDs: imageIDs,
            guestVisible: guestVisible,
            video: PostVideoUpload(
                fileURL: compressedURL,
                posterData: prepared.posterJPEG,
                category: videoCategory,
                durationMs: Int((probe.durationSeconds * 1_000).rounded()),
                width: probe.width ?? prepared.width,
                height: probe.height ?? prepared.height
            )
        ) { value in
            Task { @MainActor in videoProgress = value }
        }
        try? FileManager.default.removeItem(at: prepared.sourceURL)
    }

    private func prepareImages(from items: [PhotosPickerItem]) async {
        guard !items.isEmpty else {
            selectedImages = []
            return
        }
        preparingImages = true
        defer { preparingImages = false }
        var prepared: [PreparedPostImage] = []
        for item in items.prefix(4) {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let original = UIImage(data: data),
                  let jpeg = compressedJPEG(from: original),
                  let image = UIImage(data: jpeg) else { continue }
            prepared.append(PreparedPostImage(data: jpeg, image: image))
        }
        selectedImages = prepared
        if prepared.count != items.prefix(4).count {
            error = L10n.string("有图片没能读取，请重新选择")
        }
    }

    private func compressedJPEG(from image: UIImage) -> Data? {
        // 上传走 JSON；留出 Base64 编码的余量，避免请求体被网关拒绝。
        let maxDimension: CGFloat = 1600
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxDimension / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        var working = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        let limit = 600 * 1024

        for _ in 0..<5 {
            for quality in [0.78, 0.68, 0.58, 0.48] {
                if let data = working.jpegData(compressionQuality: quality), data.count <= limit {
                    return data
                }
            }

            let nextSize = CGSize(width: working.size.width * 0.75, height: working.size.height * 0.75)
            guard nextSize.width >= 1, nextSize.height >= 1 else { return nil }
            let nextRenderer = UIGraphicsImageRenderer(size: nextSize)
            let source = working
            working = nextRenderer.image { _ in
                source.draw(in: CGRect(origin: .zero, size: nextSize))
            }
        }
        return nil
    }
}

private struct PreparedPostImage: Identifiable {
    let id = UUID()
    let data: Data
    let image: UIImage
}
