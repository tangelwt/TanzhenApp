import SwiftUI

enum DocKind: String, CaseIterable, Identifiable {
    case about, help, rules, privacy
    var id: String { rawValue }

    var title: String {
        switch self {
        case .about: L10n.string("关于探真")
        case .help: L10n.string("帮助中心")
        case .rules: L10n.string("社区公约")
        case .privacy: L10n.string("隐私政策")
        }
    }
}

/// 内容与网页版保持一致。改了产品行为记得两边一起改，别让文档比代码旧。
struct DocView: View {
    let kind: DocKind
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.C.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                            switch b {
                            case .lead(let s):
                                Text(L10n.string(s))
                                    .font(Theme.F.bodyLarge)
                                    .foregroundStyle(Theme.C.text)
                                    .lineSpacing(6)
                                    .padding(Theme.S.lg)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.C.accentSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.R.card))
                                    .padding(.bottom, Theme.S.lg)
                            case .h(let s):
                                Text(L10n.string(s))
                                    .font(Theme.F.name)
                                    .foregroundStyle(Theme.C.text)
                                    .padding(.top, Theme.S.xl)
                                    .padding(.bottom, Theme.S.sm)
                            case .p(let s):
                                Text(L10n.string(s))
                                    .font(Theme.F.body)
                                    .foregroundStyle(Theme.C.textSoft)
                                    .lineSpacing(Theme.bodyLineSpacing)
                                    .padding(.bottom, Theme.S.sm)
                            case .li(let s):
                                HStack(alignment: .top, spacing: Theme.S.sm) {
                                    Text("·").foregroundStyle(Theme.C.textMuted)
                                    Text(L10n.string(s))
                                        .font(Theme.F.body)
                                        .foregroundStyle(Theme.C.textSoft)
                                        .lineSpacing(5)
                                }
                                .padding(.bottom, Theme.S.xs)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.S.xl)
                    .padding(.bottom, Theme.S.huge)
                }
            }
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.foregroundStyle(Theme.C.accent)
                }
            }
        }
    }

    private enum Block { case lead(String), h(String), p(String), li(String) }

    private var blocks: [Block] {
        switch kind {
        case .about: [
            .lead("在片刻里，被同类轻轻看见；\n在同频之后，继续分享，慢慢聊天。"),
            .h("这里是做什么的"),
            .p("「遇见」里是已登录探真人主动公开的片刻：不是全网广场，陌生人与同频联系人都在同一个时间池里。你可以轻轻回应，或在真正有共鸣时，从认识卡发出同频请求。"),
            .p("「同频」是你的联系人；扫描二维码、输入探真 ID 或在遇见中认识后，双方同意才会成为同频，并打开一对一慢信。这里没有在线、已读或催回复；想好再回就好。"),
            .h("为什么会有这个地方"),
            .p("有些人天生对情绪更敏感：别人一句无心的话，能在心里绕一整天；消息回得慢一点，就开始怀疑是不是自己说错了什么。"),
            .p("这不是矫情，也不是需要被治好的毛病。只是这样的人，在一个什么都很快、什么都要争的环境里，会比别人更累一点。"),
            .h("这里刻意不做的事"),
            .li("没有无限信息流、热搜、排行榜和互动数字。"),
            .li("不能群发搭讪，也不鼓励快速加很多人。"),
            .li("没有已读、没有在线状态。你不需要为「多久没回」感到抱歉。"),
            .li("片刻默认只写给自己。只有你主动选择「放到遇见里」，才会给已登录成员看；是否同频不影响公开片刻。"),
            .li("不会推送催你回来。关系不该靠催促维持。"),
        ]
        case .help: [
            .h("怎么进来"),
            .p("第一次来，先创建一张认识卡，再用邮箱验证并创建账号。以后在新设备登录时，填注册邮箱、输入 6 位验证码即可；不需要设置密码。"),
            .p("邮箱是私密登录方式；认识卡由你主动填写，用来帮助遇见给出少量、可解释的推荐。"),
            .h("收不到邮件怎么办"),
            .li("先看看垃圾邮件／订阅邮件文件夹。"),
            .li("确认邮箱地址没有拼错。"),
            .li("一分钟内只能发一次，太频繁会被拦下来。"),
            .h("怎么成为同频"),
            .p("可以在「同频」右上角扫描二维码或输入探真 ID，附上一句认识请求；也可以先在遇见里认真回应一段片刻，再申请认识。对方同意后，才可以慢信聊天。"),
            .h("我放到遇见里的片刻会被谁看到"),
            .p("默认不会。你选择「放到遇见里」后，它会展示给已登录成员，包括已经同频的人；不会对互联网公开。公开片刻会按发布时间一直保留在遇见里；只有作者主动删除、内容被依法依规下架，或任一方拉黑后双方互相不可见。"),
            .h("看到让人不舒服的内容"),
            .p("片刻右上角可以举报整条内容；长按某条回应或收到的慢信，可以单独举报；认识卡右上角也可以举报账号。你也可以直接拉黑，拉黑后双方看不到彼此的公开片刻，也不能继续发送消息。"),
            .h("怎么删掉自己写的东西"),
            .p("在「我的记录」点进自己发布的片刻，可以单独删除或修改可见范围；在「我的」里也可以注销账号，注销会把服务器上的账号和社区内容一起删除。"),
            .h("还有问题"),
            .p("写信到 tangels@vip.qq.com，会有人回。"),
        ]
        case .rules: [
            .lead("探真不是靠「谁更会说话」运转的地方。这里的前提是：每个人写下的东西，都值得被认真对待。"),
            .h("四条约定"),
            .li("不评判。别人说自己难受，不需要你先判断「这值不值得难受」。"),
            .li("不阴阳怪气。可以不同意，但不要用讽刺、嘲笑、「你想太多了」这类话回应。"),
            .li("尊重边界。别人写了多少，就是他愿意说的全部。不要追问、不要打听身份。"),
            .li("认真回应，或者不回应。一句「我理解」就够了，不说也完全可以。"),
            .h("这些内容会被处理"),
            .li("攻击、辱骂、羞辱他人"),
            .li("骚扰、纠缠、打听或曝光他人身份信息"),
            .li("操纵、PUA、以「为你好」的名义施压"),
            .li("广告、拉人、导流到其他平台"),
            .li("散布虚假信息，或鼓励自我伤害"),
            .h("举报怎么运作"),
            .p("举报是匿名的，被举报的人不会知道是谁举报的。片刻、单条回应、认识卡和收到的慢信都能举报。慢信只有在你主动举报时，选中的那一条才会作为证据提交。举报会进入后台人工查看，视情况移除内容或停用账号。"),
            .h("关于求助"),
            .p("探真是一个陪伴的地方，不是心理咨询，也不能代替专业帮助。这里的人是普通人，不是医生。"),
            .p("如果你正在经历持续的痛苦，或者有伤害自己的念头，请一定去找专业的帮助——可以拨打全国统一心理援助热线 12356（国家卫生健康委统一号码，全国各省份均已开通），或者及时就医。这不是软弱，是照顾自己。"),
        ]
        case .privacy: [
            .lead("简单说：我们只收登录必需的邮箱，以及你主动填写的认识卡、写下的内容和选择发送的图片或语音。没有广告，没有第三方统计，不卖数据。"),
            .h("我们收集什么"),
            .li("邮箱地址——只用来登录和必要时联系你，不会公开显示给其他用户。"),
            .li("你写下的内容——正文、你选的标签、发布时间。"),
            .li("你主动选择发布的图片——仅在你确认发布片刻时上传。"),
            .li("你主动发送的慢信文字、图片和语音——加密暂存在服务器上，只用于送达给你选择的同频联系人。"),
            .li("你的回应和你提交的举报；举报慢信时，仅提交你主动选择的那一条消息作为处理证据。"),
            .li("你主动填写的认识卡——称呼、成年人确认、可选年龄段、想建立的连接、相处节奏、希望被怎样回应、话题和边界。你可随时修改或关闭匹配。"),
            .li("必要的网络与安全日志——IP 地址、访问时间、接口路径和设备浏览器标识，用于防滥用、故障排查和服务安全。"),
            .h("我们不收集什么"),
            .li("当前试用阶段不要求手机号、真实姓名或身份证。"),
            .li("不读取你的通讯录或位置，也不会遍历相册；扫码时只在本机处理你主动选择的二维码图片。"),
            .li("没有接入任何第三方统计或广告 SDK。"),
            .li("不按粉丝、互动数字或热度排行。遇见只参考你主动开启的认识卡信号，给出少量可能合适的人和片刻，并说明为什么会遇见；同时保留探索位，避免困在单一圈层。"),
            .h("谁能看到你写的内容"),
            .p("记录默认仅自己可见。只有你主动选择「放到遇见里」的片刻，才会被已登录成员在遇见中读到，包括已经同频的人；片刻下的认真回应是公开回应，会随该片刻一起展示。只有任一方拉黑后双方才互相不可见，站内内容不会对互联网公开。内容旁边显示的是你设置的昵称和头像，不是邮箱。"),
            .p("一对一慢信中的文字、图片和语音保存在双方各自的手机上。尚未送达的内容使用 AES-256-GCM 加密暂存在服务器；接收方完整保存并确认收到后，服务器立即清除对应消息和媒体。"),
            .h("数据存在哪里"),
            .p("认识卡、片刻及其回应等社区内容，以及加密的待送达慢信，存放在中国境内的服务器上，不会传输到境外。已经送达的聊天记录保存在双方各自的手机应用中。"),
            .h("保存多久"),
            .p("片刻等社区内容保留在账号中，直到你删除或注销账号。待送达慢信最多加密保存 30 天，送达确认后立即删除服务器副本；解除同频、拉黑或注销账号也会清除相应中转内容。网络访问日志按日轮换并保留 14 天。已经送达对方手机的副本无法由你远程删除。"),
            .h("你的权利"),
            .p("你可以在「我的」里随时注销账号。注销会永久删除服务器上的账号、片刻和回应，并清除当前手机中的聊天记录；已经送达对方手机的聊天副本无法由你远程删除。"),
            .h("未成年人"),
            .p("探真目前只面向已满 18 周岁的成年人。未满 18 周岁请不要注册或使用。"),
            .h("安全"),
            .p("我们会尽力保护这些数据，但没有任何服务可以承诺绝对安全。请不要在这里写下身份证号、银行卡号、住址、工作单位等能直接定位到你的信息。"),
            .h("联系我们"),
            .p("任何关于隐私的问题，写信到 tangels@vip.qq.com。"),
        ]
        }
    }
}
