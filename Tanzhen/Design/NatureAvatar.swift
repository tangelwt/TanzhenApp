import SwiftUI
import UIKit
import ImageIO

/// ImageIO 在后台把图片真正解码成 CGImage，避免 `UIImage(data:)` 把耗时的
/// 解压延迟到 SwiftUI 第一次绘制时、卡住主线程。
enum TanzhenImageDecoder {
    static func decode(_ data: Data, maximumPixelSize: Int) -> UIImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, [
                kCGImageSourceShouldCache: false,
            ] as CFDictionary) else { return nil }

            let index = CGImageSourceGetPrimaryImageIndex(source)
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary) else { return nil }

            return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
        }
    }

    static func memoryCost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }
}

/// NSCache 本身是线程安全的。单独放在 actor 外，能让已经解码过的头像在 View
/// 初始化时同步命中，不必先闪一下占位图。
private let avatarImageMemoryCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.countLimit = 100
    cache.totalCostLimit = 48 * 1_024 * 1_024
    return cache
}()

private actor AvatarImageRepository {
    static let shared = AvatarImageRepository()

    private var loads: [String: Task<UIImage, Error>] = [:]

    func image(userID: Int, avatarID: String) async throws -> UIImage {
        let key = Self.key(userID: userID, avatarID: avatarID)
        if let cached = avatarImageMemoryCache.object(forKey: key as NSString) {
            return cached
        }
        if let load = loads[key] {
            return try await load.value
        }

        let load = Task {
            let data = try await API.shared.avatarData(userID: userID, avatarID: avatarID)
            guard let image = TanzhenImageDecoder.decode(data, maximumPixelSize: 1_024) else {
                throw APIError.decoding
            }
            return image
        }
        loads[key] = load

        do {
            let image = try await load.value
            avatarImageMemoryCache.setObject(
                image,
                forKey: key as NSString,
                cost: TanzhenImageDecoder.memoryCost(of: image)
            )
            loads[key] = nil
            return image
        } catch {
            loads[key] = nil
            throw error
        }
    }

    nonisolated static func key(userID: Int, avatarID: String) -> String {
        "\(userID):\(avatarID)"
    }
}

@MainActor
private final class ProfileAvatarLoader: ObservableObject {
    @Published private(set) var image: UIImage?

    private var currentKey: String?

    init(userID: Int, avatarID: String?) {
        guard let avatarID, IllustratedAvatar(avatarID: avatarID) == nil else { return }
        let key = AvatarImageRepository.key(userID: userID, avatarID: avatarID)
        currentKey = key
        image = avatarImageMemoryCache.object(forKey: key as NSString)
    }

    func matchingImage(userID: Int, avatarID: String?) -> UIImage? {
        guard let avatarID, currentKey == AvatarImageRepository.key(userID: userID, avatarID: avatarID) else {
            return nil
        }
        return image
    }

    func load(userID: Int, avatarID: String?) async {
        guard let avatarID, IllustratedAvatar(avatarID: avatarID) == nil else {
            currentKey = nil
            image = nil
            return
        }

        let key = AvatarImageRepository.key(userID: userID, avatarID: avatarID)
        if currentKey != key {
            currentKey = key
            image = avatarImageMemoryCache.object(forKey: key as NSString)
        }
        guard image == nil else { return }

        do {
            let loaded = try await AvatarImageRepository.shared.image(userID: userID, avatarID: avatarID)
            guard !Task.isCancelled, currentKey == key else { return }
            image = loaded
        } catch {
            // 保留当前图片；视图下次出现时 `.task` 会再次尝试。
        }
    }
}

enum IllustratedAvatar: String, CaseIterable, Identifiable {
    case bear
    case bird
    case cat
    case fox
    case rabbit
    case squirrel
    case otter
    case panda
    case sheep
    case meadow
    case flower
    case deer
    case hedgehog
    case penguin
    case owl
    case koala
    case redPanda = "red-panda"
    case hamster
    case duckling
    case frog
    case seaTurtle = "sea-turtle"
    case whale
    case seal
    case alpaca
    case raccoon
    case sloth
    case pineTree = "pine-tree"
    case sunflower
    case hydrangea
    case mapleLeaf = "maple-leaf"
    case mushroom
    case moon
    case teacup
    case book
    case lighthouse
    case windowsillPlant = "windowsill-plant"

    private static let prefix = "illustration-"

    var id: String { rawValue }
    var assetName: String { "Avatar-\(rawValue)" }

    init?(avatarID: String?) {
        guard let avatarID, avatarID.hasPrefix(Self.prefix) else { return nil }
        self.init(rawValue: String(avatarID.dropFirst(Self.prefix.count)))
    }

    var title: String {
        switch self {
        case .bear:     L10n.string("小熊")
        case .bird:     L10n.string("小鸟")
        case .cat:      L10n.string("小猫")
        case .fox:      L10n.string("小狐狸")
        case .rabbit:   L10n.string("小兔")
        case .squirrel: L10n.string("小松鼠")
        case .otter:    L10n.string("小水獭")
        case .panda:    L10n.string("熊猫")
        case .sheep:    L10n.string("小羊")
        case .meadow:   L10n.string("花草地")
        case .flower:   L10n.string("一朵花")
        case .deer: L10n.string("小鹿")
        case .hedgehog: L10n.string("小刺猬")
        case .penguin: L10n.string("小企鹅")
        case .owl: L10n.string("猫头鹰")
        case .koala: L10n.string("考拉")
        case .redPanda: L10n.string("小熊猫")
        case .hamster: L10n.string("小仓鼠")
        case .duckling: L10n.string("小鸭子")
        case .frog: L10n.string("小青蛙")
        case .seaTurtle: L10n.string("海龟")
        case .whale: L10n.string("鲸鱼")
        case .seal: L10n.string("小海豹")
        case .alpaca: L10n.string("羊驼")
        case .raccoon: L10n.string("小浣熊")
        case .sloth: L10n.string("树懒")
        case .pineTree: L10n.string("松树")
        case .sunflower: L10n.string("向日葵")
        case .hydrangea: L10n.string("绣球花")
        case .mapleLeaf: L10n.string("枫叶")
        case .mushroom: L10n.string("小蘑菇")
        case .moon: L10n.string("月亮")
        case .teacup: L10n.string("茶杯")
        case .book: L10n.string("一本书")
        case .lighthouse: L10n.string("灯塔")
        case .windowsillPlant: L10n.string("窗台绿植")
        }
    }
}

struct IllustratedAvatarPortrait: View {
    let avatar: IllustratedAvatar
    var size: CGFloat

    var body: some View {
        Image(avatar.assetName)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .background(Theme.C.surface)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 2))
            .shadow(color: Theme.C.text.opacity(0.08), radius: 4, y: 1)
            .accessibilityHidden(true)
    }
}

/// 已选插画在本地渲染，已上传的图片仍沿用图片缓存和加载流程。
struct ProfileAvatar: View {
    let userID: Int
    let avatarID: String?
    var size: CGFloat = 40

    @StateObject private var loader: ProfileAvatarLoader

    init(userID: Int, avatarID: String?, size: CGFloat = 40) {
        self.userID = userID
        self.avatarID = avatarID
        self.size = size
        _loader = StateObject(wrappedValue: ProfileAvatarLoader(userID: userID, avatarID: avatarID))
    }

    var body: some View {
        Group {
            if let illustration = IllustratedAvatar(avatarID: avatarID) {
                IllustratedAvatarPortrait(avatar: illustration, size: size)
            } else if let image = loader.matchingImage(userID: userID, avatarID: avatarID) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 2))
                    .shadow(color: Theme.C.text.opacity(0.08), radius: 4, y: 1)
            } else {
                NatureAvatar(seed: userID, size: size)
            }
        }
        .task(id: "\(userID):\(avatarID ?? "none")") {
            await loader.load(userID: userID, avatarID: avatarID)
        }
        .accessibilityHidden(true)
    }
}

/// 没有上传头像时使用自然意象和柔和粉彩底色。
/// 8 种意象按用户 id 分配，同一个人在上传前始终使用同一张默认头像。
struct NatureAvatar: View {
    let seed: Int
    var size: CGFloat = 40

    private var kind: Int { Int(seed.magnitude % 8) }

    var body: some View {
        ZStack {
            bg
            shape
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 2))
        .shadow(color: Theme.C.text.opacity(0.08), radius: 4, y: 1)
    }

    private var bg: Color {
        switch kind {
        case 0: Color(hex: 0xE7E4D8)   // 叶
        case 1: Color(hex: 0xD8EBF0)   // 山
        case 2: Color(hex: 0xE8D8F5)   // 云
        case 3: Color(hex: 0xDDEDE8)   // 湖
        case 4: Color(hex: 0xF2E4D8)   // 树
        case 5: Color(hex: 0xE6DDF1)   // 月
        case 6: Color(hex: 0xDDE7F3)   // 雨
        default: Color(hex: 0xF2E6D8)  // 草
        }
    }

    @ViewBuilder
    private var shape: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            switch kind {
            case 0: leaf(w, h)
            case 1: mountain(w, h)
            case 2: cloud(w, h)
            case 3: lake(w, h)
            case 4: tree(w, h)
            case 5: moon(w, h)
            case 6: rain(w, h)
            default: grass(w, h)
            }
        }
    }

    // MARK: - 各个意象

    private func leaf(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Path { p in
                p.move(to: .init(x: w * 0.5, y: h * 0.78))
                p.addCurve(to: .init(x: w * 0.78, y: h * 0.35),
                           control1: .init(x: w * 0.5, y: h * 0.55),
                           control2: .init(x: w * 0.62, y: h * 0.38))
                p.addCurve(to: .init(x: w * 0.5, y: h * 0.78),
                           control1: .init(x: w * 0.72, y: h * 0.62),
                           control2: .init(x: w * 0.6, y: h * 0.72))
            }.fill(Color(hex: 0x8AA37D))
            Path { p in
                p.move(to: .init(x: w * 0.5, y: h * 0.78))
                p.addCurve(to: .init(x: w * 0.24, y: h * 0.46),
                           control1: .init(x: w * 0.44, y: h * 0.6),
                           control2: .init(x: w * 0.32, y: h * 0.48))
                p.addCurve(to: .init(x: w * 0.5, y: h * 0.78),
                           control1: .init(x: w * 0.34, y: h * 0.66),
                           control2: .init(x: w * 0.44, y: h * 0.74))
            }.fill(Color(hex: 0xA3B996))
            Path { p in
                p.move(to: .init(x: w * 0.5, y: h * 0.8))
                p.addLine(to: .init(x: w * 0.5, y: h * 0.5))
            }.stroke(Color(hex: 0x7A9070), lineWidth: max(1, w * 0.03))
        }
    }

    private func mountain(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Path { p in
                p.move(to: .init(x: 0, y: h * 0.7))
                p.addLine(to: .init(x: w * 0.28, y: h * 0.4))
                p.addLine(to: .init(x: w * 0.48, y: h * 0.58))
                p.addLine(to: .init(x: w * 0.63, y: h * 0.45))
                p.addLine(to: .init(x: w, y: h * 0.72))
                p.addLine(to: .init(x: w, y: h)); p.addLine(to: .init(x: 0, y: h)); p.closeSubpath()
            }.fill(Color(hex: 0x93A9AE))
            Path { p in
                p.move(to: .init(x: 0, y: h * 0.8))
                p.addLine(to: .init(x: w * 0.22, y: h * 0.62))
                p.addLine(to: .init(x: w * 0.45, y: h * 0.78))
                p.addLine(to: .init(x: w * 0.65, y: h * 0.68))
                p.addLine(to: .init(x: w, y: h * 0.84))
                p.addLine(to: .init(x: w, y: h)); p.addLine(to: .init(x: 0, y: h)); p.closeSubpath()
            }.fill(Color(hex: 0x7B959B))
        }
    }

    private func cloud(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(hex: 0xEFE7D2))
                .frame(width: w * 0.26, height: w * 0.26)
                .position(x: w * 0.66, y: h * 0.34)
            Capsule().fill(Color(hex: 0xFBF9F4))
                .frame(width: w * 0.56, height: h * 0.2)
                .position(x: w * 0.48, y: h * 0.62)
            Circle().fill(Color(hex: 0xFBF9F4))
                .frame(width: w * 0.3, height: w * 0.3)
                .position(x: w * 0.4, y: h * 0.53)
        }
    }

    private func lake(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Path { p in
                p.move(to: .init(x: 0, y: h * 0.52))
                p.addLine(to: .init(x: w * 0.3, y: h * 0.3))
                p.addLine(to: .init(x: w * 0.55, y: h * 0.48))
                p.addLine(to: .init(x: w, y: h * 0.28))
                p.addLine(to: .init(x: w, y: h * 0.54)); p.addLine(to: .init(x: 0, y: h * 0.54)); p.closeSubpath()
            }.fill(Color(hex: 0x9FB6AC))
            Rectangle().fill(Color(hex: 0xBDD0C8))
                .frame(height: h * 0.46).position(x: w / 2, y: h * 0.77)
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(Color(hex: 0xD7E4DD))
                    .frame(width: w * (i == 1 ? 0.44 : 0.3), height: max(1.2, h * 0.035))
                    .position(x: w * (i == 1 ? 0.42 : 0.5), y: h * (0.64 + Double(i) * 0.11))
            }
        }
    }

    private func tree(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color(hex: 0x9A8B70))
                .frame(width: max(1.5, w * 0.05), height: h * 0.3)
                .position(x: w * 0.5, y: h * 0.72)
            Path { p in
                p.move(to: .init(x: w * 0.5, y: h * 0.62))
                p.addCurve(to: .init(x: w * 0.2, y: h * 0.3),
                           control1: .init(x: w * 0.34, y: h * 0.58), control2: .init(x: w * 0.22, y: h * 0.44))
                p.addCurve(to: .init(x: w * 0.5, y: h * 0.62),
                           control1: .init(x: w * 0.34, y: h * 0.36), control2: .init(x: w * 0.46, y: h * 0.48))
            }.fill(Color(hex: 0x93AC86))
            Path { p in
                p.move(to: .init(x: w * 0.5, y: h * 0.58))
                p.addCurve(to: .init(x: w * 0.76, y: h * 0.28),
                           control1: .init(x: w * 0.64, y: h * 0.52), control2: .init(x: w * 0.74, y: h * 0.4))
                p.addCurve(to: .init(x: w * 0.5, y: h * 0.58),
                           control1: .init(x: w * 0.64, y: h * 0.34), control2: .init(x: w * 0.54, y: h * 0.46))
            }.fill(Color(hex: 0xA9BE9C))
        }
    }

    private func moon(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(hex: 0xF0EBDA))
                .frame(width: w * 0.5, height: w * 0.5)
                .position(x: w * 0.56, y: h * 0.5)
                .mask(
                    Circle().frame(width: w * 0.5, height: w * 0.5).position(x: w * 0.56, y: h * 0.5)
                        .overlay(
                            Circle().frame(width: w * 0.44, height: w * 0.44)
                                .position(x: w * 0.38, y: h * 0.4)
                                .blendMode(.destinationOut)
                        ).compositingGroup()
                )
            Circle().fill(Color(hex: 0xF0EBDA)).frame(width: w * 0.06, height: w * 0.06)
                .position(x: w * 0.26, y: h * 0.24)
            Circle().fill(Color(hex: 0xF0EBDA)).frame(width: w * 0.045, height: w * 0.045)
                .position(x: w * 0.78, y: h * 0.78)
        }
    }

    private func rain(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            Capsule().fill(Color(hex: 0xF3F1EA))
                .frame(width: w * 0.56, height: h * 0.2)
                .position(x: w * 0.5, y: h * 0.4)
            Circle().fill(Color(hex: 0xF3F1EA)).frame(width: w * 0.3, height: w * 0.3)
                .position(x: w * 0.4, y: h * 0.33)
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(Color(hex: 0x9BAFB6))
                    .frame(width: max(1.4, w * 0.04), height: h * 0.16)
                    .rotationEffect(.degrees(12))
                    .position(x: w * (0.33 + Double(i) * 0.17), y: h * 0.7)
            }
        }
    }

    private func grass(_ w: CGFloat, _ h: CGFloat) -> some View {
        ZStack {
            blade(w, h, x: 0.35, top: 0.34, color: 0xA8B98C, lean: -0.08)
            blade(w, h, x: 0.55, top: 0.42, color: 0xBCC9A2, lean: 0.1)
            blade(w, h, x: 0.24, top: 0.5, color: 0x93A67C, lean: -0.04)
        }
    }

    private func blade(_ w: CGFloat, _ h: CGFloat, x: CGFloat, top: CGFloat, color: UInt32, lean: CGFloat) -> some View {
        Path { p in
            p.move(to: .init(x: w * x, y: h * 0.86))
            p.addQuadCurve(to: .init(x: w * (x + lean), y: h * top),
                           control: .init(x: w * (x + lean * 0.3), y: h * 0.6))
            p.addQuadCurve(to: .init(x: w * (x + 0.07), y: h * 0.86),
                           control: .init(x: w * (x + 0.05), y: h * 0.62))
        }.fill(Color(hex: color))
    }
}
