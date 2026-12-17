import SwiftUI

/// 慢信里的「帮我想想」：DeepSeek AI 助手，明牌标注。
///
/// 边界（产品决定，不要改松）：
/// - 只出现在慢信对话内，不进遇见广场；
/// - 只发送用户在这里确认的文字（草稿或主动填写的上下文），不带聊天记录；
/// - 首次使用必须明示第三方 AI（DeepSeek）并征得同意，同意状态只存本机；
/// - 建议点选后只填入输入框，绝不自动发送，用户可以再改、再决定发不发。
struct AssistantPolishSheet: View {
    /// 打开时输入框里已有的草稿（润色模式的初始文字）。
    let initialDraft: String
    /// 点选建议后回调，由对话页填入输入框；这里绝不直接发送。
    var onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var consented = AssistantConsent.isGranted
    @State private var mode: AssistantPolishMode
    @State private var polishText: String
    @State private var openerText = ""
    @State private var suggestions: [String] = []
    @State private var busy = false
    @State private var notice: String?
    @FocusState private var editorFocused: Bool

    init(initialDraft: String, onPick: @escaping (String) -> Void) {
        self.initialDraft = initialDraft
        self.onPick = onPick
        _polishText = State(initialValue: initialDraft)
        // 输入框已有草稿就先润色；空着就先想开口。
        _mode = State(
            initialValue: initialDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? .opener
                : .polish
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()
                if consented {
                    assistantContent
                } else {
                    consentContent
                }
            }
            .navigationTitle("帮我想想")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(Theme.C.textMuted)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.R.sheet)
    }

    // MARK: - 首次同意（明示第三方 AI）

    private var consentContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.S.lg) {
                Label("AI 助手 · DeepSeek", systemImage: "sparkles")
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.accent)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                    .background(Theme.C.accentSoft)
                    .clipShape(Capsule())

                Text("这是 AI，不是真人")
                    .font(Theme.F.heading)
                    .foregroundStyle(Theme.C.text)

                Text("「帮我想想」由第三方 AI 服务 DeepSeek 提供。你在这里填写的文字会发送给 DeepSeek 处理，用来生成 2–3 条表达建议；不会把你们的聊天记录发过去。")
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.textSoft)
                    .lineSpacing(Theme.bodyLineSpacing)

                Text("建议只会填入输入框，不会自动发送。你可以改完再决定发不发。不同意也没关系，慢信照常使用。")
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.textSoft)
                    .lineSpacing(Theme.bodyLineSpacing)

                Button {
                    AssistantConsent.isGranted = true
                    consented = true
                } label: {
                    Text("我知道了，同意使用")
                        .font(Theme.F.button)
                        .foregroundStyle(Theme.C.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Theme.C.accentBtn)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                }
                .buttonStyle(.plain)

                Button("暂不使用") { dismiss() }
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.plain)
            }
            .padding(Theme.S.xl)
        }
    }

    // MARK: - 助手主体

    private var assistantContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.S.lg) {
                Label("AI 建议由 DeepSeek 生成", systemImage: "sparkles")
                    .font(Theme.F.tiny)
                    .foregroundStyle(Theme.C.accent)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 10)
                    .background(Theme.C.accentSoft)
                    .clipShape(Capsule())

                // 六个场景两列排开，整块可点；选中浅橙底+陶土字。
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.S.sm) {
                    ForEach([AssistantPolishMode.polish, .opener, .apology, .boundary, .gratitude, .invitation], id: \.self) { item in
                        Button {
                            mode = item
                            suggestions = []
                            notice = nil
                        } label: {
                            Text(L10n.string(item.title))
                                .font(Theme.F.caption.weight(.semibold))
                                .foregroundStyle(mode == item ? Theme.C.accent : Theme.C.textMuted)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(mode == item ? Theme.C.accentSoft : Theme.C.surface)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous)
                                        .stroke(mode == item ? Theme.C.accentMuted : Theme.C.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(mode == item ? [.isButton, .isSelected] : .isButton)
                    }
                }

                Text(L10n.string(mode.hint))
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)

                TextEditor(text: mode == .polish ? $polishText : $openerText)
                    .font(Theme.F.body)
                    .foregroundStyle(Theme.C.text)
                    .scrollContentBackground(.hidden)
                    .padding(Theme.S.sm)
                    .background(Theme.C.surface)
                    .frame(minHeight: 110)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                            .stroke(Theme.C.border, lineWidth: 1)
                    )
                    .focused($editorFocused)

                Button {
                    Task { await generate() }
                } label: {
                    HStack(spacing: Theme.S.sm) {
                        if busy {
                            ProgressView().tint(Theme.C.onAccent)
                        }
                        Text(L10n.string(busy ? "正在想…" : "生成建议"))
                    }
                    .font(Theme.F.button)
                    .foregroundStyle(Theme.C.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(canGenerate ? Theme.C.accentBtn : Theme.C.accentDisabled)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.button, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canGenerate || busy)

                if let notice {
                    Text(L10n.string(notice))
                        .font(Theme.F.caption)
                        .foregroundStyle(Theme.C.textMuted)
                }

                if !suggestions.isEmpty {
                    Text("点一条填入输入框，不会自动发送，你可以再改。")
                        .font(Theme.F.tiny)
                        .foregroundStyle(Theme.C.textMuted)

                    ForEach(suggestions, id: \.self) { suggestion in
                        Button {
                            onPick(suggestion)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: Theme.S.sm) {
                                Text(suggestion)
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.text)
                                    .lineSpacing(Theme.bodyLineSpacing)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Label("AI 建议 · DeepSeek", systemImage: "sparkles")
                                    .font(Theme.F.tiny)
                                    .foregroundStyle(Theme.C.accent)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.S.md)
                            .background(Theme.C.surface)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                                    .stroke(Theme.C.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.format("AI 建议：%@。轻点填入输入框", suggestion))
                    }
                }

                Button("撤回对 AI 助手的同意") {
                    AssistantConsent.isGranted = false
                    consented = false
                    suggestions = []
                    notice = nil
                }
                .font(Theme.F.tiny)
                .foregroundStyle(Theme.C.textMuted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.plain)
            }
            .padding(Theme.S.xl)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var currentText: String {
        mode == .polish ? polishText : openerText
    }

    private var canGenerate: Bool {
        !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func generate() async {
        busy = true
        notice = nil
        suggestions = []
        editorFocused = false
        defer { busy = false }
        do {
            let result = try await API.shared.assistantPolish(mode: mode, text: currentText)
            guard result.isEnabled else {
                notice = "这个功能还没开启，过段时间再来看看"
                return
            }
            suggestions = result.usableSuggestions
            if suggestions.isEmpty {
                notice = "这次没想出合适的，换个说法再试试"
            }
        } catch APIError.notFound(_) {
            // 服务端还没上这个接口时，和未启用一样优雅提示，不吓用户。
            notice = "这个功能还没开启，过段时间再来看看"
        } catch {
            notice = error.localizedDescription
        }
    }
}

/// DeepSeek 助手同意状态，只存本机（跟随生产/测试环境隔离）。
enum AssistantConsent {
    private static let key = TanzhenEnvironment.localName("tanzhen.assistant.deepseekConsent")

    static var isGranted: Bool {
        get { TanzhenEnvironment.defaults.bool(forKey: key) }
        set { TanzhenEnvironment.defaults.set(newValue, forKey: key) }
    }
}
