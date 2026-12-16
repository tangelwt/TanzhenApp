import SwiftUI

/// 打开 App 的第一屏：整屏只有一句问候和四个心情。
/// 没有信息流、没有别人、没有推荐——第一眼要关心的永远是用户自己。
/// 选完才进入「今天」。
struct MoodCheckInView: View {
    @EnvironmentObject var session: Session
    @State private var appeared = false

    private let moods: [(emoji: String, label: String, tag: String)] = [
        ("🙂", "平静",       "心情"),
        ("😌", "有点累",     "生活"),
        ("🌧", "有点低落",   "情绪"),
        ("💬", "想找人说说", "情绪"),
    ]

    var body: some View {
        ZStack {
            Theme.C.bg.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                Spacer()

                Text(greeting)
                    .font(Theme.F.caption)
                    .foregroundStyle(Theme.C.textMuted)
                    .opacity(appeared ? 1 : 0)

                Text("今天过得怎么样？")
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(Theme.C.text)
                    .padding(.top, Theme.S.sm)
                    .opacity(appeared ? 1 : 0)

                VStack(spacing: Theme.S.md) {
                    ForEach(Array(moods.enumerated()), id: \.offset) { idx, m in
                        moodRow(m)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 10)
                            .animation(
                                .easeOut(duration: 0.35).delay(0.08 * Double(idx) + 0.15),
                                value: appeared
                            )
                    }
                }
                .padding(.top, Theme.S.xxl)

                Spacer()
                Spacer()
            }
            .padding(.horizontal, Theme.S.xxl)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.4)) { appeared = true }
        }
    }

    private func moodRow(_ m: (emoji: String, label: String, tag: String)) -> some View {
        Button {
            session.setTodayMood(m.tag)
        } label: {
            HStack(spacing: Theme.S.lg) {
                Text(m.emoji).font(.system(size: 22))
                Text(L10n.string(m.label))
                    .font(Theme.F.bodyLarge)
                    .foregroundStyle(Theme.C.text)
                Spacer()
            }
            .padding(.vertical, 18)
            .padding(.horizontal, Theme.S.xl)
            .frame(maxWidth: .infinity)
            .background(Theme.C.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                    .stroke(Theme.C.borderSoft, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11:  L10n.string("早上好")
        case 11..<13: L10n.string("中午好")
        case 13..<18: L10n.string("下午好")
        case 18..<23: L10n.string("晚上好")
        default:      L10n.string("夜深了")
        }
    }
}
