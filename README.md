<p align="center"><img src="docs/logo.png" width="420" alt="LiveRadar"></p>
<p align="center"><b>你关注的主播，都在一个地方</b><br>iPhone 和 iPad 上的多平台直播 App</p>

LiveRadar 把你在不同平台关注的主播放在一起，谁开播了，一打开就能看到。

- **17 个平台**：哔哩哔哩、斗鱼、虎牙、抖音、快手、YY、AcFun、小红书、央视、咪咕、腾讯体育、YouTube、Twitch、Kick、TikTok、Rumble、ESPN。大多数能直接在 App 里播放，少数会打开官方网页。
- **实时字幕和翻译**：在设备上识别主播说的话，翻译成中文或英文。需要 iOS 26；YouTube 和只能用官方网页看的平台取不到声音，没有字幕。
- **同屏观看**：最多同时看 4 个直播间，每个画面有自己的弹幕、字幕和声音开关；iOS 26 上最多同时识别 2 路字幕，iOS 27 起 4 路。YouTube 和只能用官方网页看的平台不能加入。
- **低延迟**：显示画面落后直播多少秒，并自动追上去：平时悄悄加速，落后很多才跳一次，网络不稳时先多留一点缓冲。Kick 和 Twitch 网络好时约落后平台 1 秒。
- **弹幕和小窗**：完整显示弹幕，速度、字号可调，也可以翻译；按各平台的样子显示徽章、礼物和醒目留言；退出直播间后继续小窗播放。
- **发弹幕**：登录后，哔哩哔哩、虎牙、Twitch、YouTube、Kick 直接在 App 里发；斗鱼、抖音等平台会在直播间里打开官网的聊天栏来发。
- **自动接着播**：断网恢复，或主播下播后又开播，停在直播间里就会自己继续；定时关闭对正在播的所有直播间生效。
- **赛程**：查电竞和体育比赛的时间，直接进官方直播间，也能看哪些主播在同步直播。
- **观看统计**：看看自己的时间花在了哪里。

<p align="center"><img src="docs/together.webp" width="720" alt="同屏观看四个直播间"></p>
<p align="center"><img src="docs/screens.png" width="820" alt="首页、赛程、礼物和醒目留言"></p>

## 自己打包安装

目前还没有现成的安装包，需要用一台 Mac 自己打包。用免费的 Apple 账户就可以。

**需要**：装有 Xcode 27.1 或更新版本的 Mac（作者用的是 27.3），以及 iOS 18 或更新版本的 iPhone 或 iPad。

1. 下载代码：点页面上方的 **Code → Download ZIP**，或者运行

   ```sh
   git clone https://github.com/Feeengyuuu/LiveRadar-iOS.git
   ```
2. 用 Xcode 打开 `LiveRadar.xcodeproj`。
3. 打开 **Xcode → Settings → Accounts**，登录你的 Apple 账户。
4. 在左侧点最上面的 LiveRadar 项目，选 **TARGETS → LiveRadar → Signing & Capabilities**：
   - **Team** 选你自己的账户；
   - **Bundle Identifier** 改成一个别人没用过的名字，例如 `com.你的名字.LiveRadar`。不改会提示标识已被占用。
5. 用数据线连接手机，在手机上打开 **设置 → 隐私与安全性 → 开发者模式**（会重启一次）。
6. 在 Xcode 顶部选中你的手机，按 **⌘R**。
7. 第一次打开前，到手机的 **设置 → 通用 → VPN 与设备管理** 里信任你自己的账户。

**免费账户打包的 App 只能用 7 天**，到期后连上 Mac 再按一次 ⌘R 就行，关注名单和登录都会保留，不要先删除 App。加入付费的 Apple Developer Program 后，有效期是一年。

只想在电脑上看看，选任意一个 iPhone 模拟器再按 ⌘R，不需要账户。

## 代码在哪里

| 文件夹 | 内容 |
|---|---|
| `App` | 界面、播放器、弹幕、字幕、登录 |
| `RadarKit` | 各平台的开播状态、播放地址、弹幕和赛程，以及它们的测试 |
| `UITests` | 界面测试 |
| `Support/Logo` | 标志和字标的来源 |

运行核心部分的测试：`cd RadarKit && swift test`

## 隐私

LiveRadar 没有自己的服务器，不收集任何信息。关注名单、设置和统计只存在你的设备上，登录信息存在系统的钥匙串里，只发给对应的平台。语音识别在设备上完成。

## 说明

这是个人制作的第三方软件，仅供学习和个人使用，与文中提到的平台没有关联，也没有得到它们的认可或授权。各平台的名称和标志属于它们各自的权利人。平台改动后，部分功能可能会失效。使用时请遵守各平台的规则和当地法律。

`Support/Logo/Outfit.ttf` 使用 SIL Open Font License，见 `Support/Logo/OFL.txt`。
