# 下一站 iPhone app：怎么装、怎么连 Mac

iPhone 上的「下一站」和 Mac 上那个是同一套东西：现在 / 今天 / 清单三页，外加一条手机浮条（五个 bucket + 停）。

- **不连 Mac 也能用**：会议和课从 iPhone 日历读，记的时间写进你选的日历（Google 的 Time record），Mac 那边从 Google 读到。
- **连上 Mac 时**：清单、每块走到第几步、模板和 Mac 同步；记时间和 Mac 的浮条是同一段，停下由 Mac 写进 Time record。还能让 Claude 拆清单、看到电脑上的活动。

## 一、装到手机（第一次大约半小时）

1. **装 Xcode**：Mac 上打开 App Store，搜 Xcode 装上（10 GB 左右）。装完打开一次，同意协议。
2. **生成工程**：终端里
   ```bash
   brew install xcodegen
   cd ~/Documents/GitHub/timeplanner/ios
   xcodegen generate
   open TimePlanner.xcodeproj
   ```
3. **登录 Apple ID**：Xcode → Settings → Accounts → 左下角 ＋ → Apple ID，用你平时的 Apple ID 就行（免费）。
4. **签名**：左边点 TimePlanner 工程 → TARGETS 里的 TimePlanner → Signing & Capabilities → Team 选你的名字（Personal Team）。
   如果提示 bundle ID 被占用，把 Bundle Identifier 改成别的，比如 `com.你的名字.nextstop`。
5. **连手机**：数据线连上 iPhone，手机上点「信任」。第一次要打开开发者模式：iPhone 设置 → 隐私与安全性 → 开发者模式 → 打开，手机会重启。
6. **装**：Xcode 顶上的设备选你的 iPhone，点 ▶。第一次装完打开会提示「不受信任的开发者」：iPhone 设置 → 通用 → VPN 与设备管理 → 点你的 Apple ID → 信任。

**免费账号装的 app 7 天后会打不开**，到时候连上 Mac、在 Xcode 里再点一次 ▶ 就好（数据不会丢）。不想每周装一次，就要 Apple 开发者账号（$99/年）。

## 二、给日历权限

第一次打开会问日历权限，选「完全访问」。

然后去「设置」页：

- **记时间写进**：选 Google 的 Time record（或 Actual）日历。没看到 Google 日历的话：iPhone 设置 → 日历 → 账户 → 添加 Google 账户，打开「日历」。
- **哪些日历算会议和课**：默认已经关掉了 Plan、Actual、生日、节假日这类，其余算会议。不对的自己开关。

## 三、连 Mac（用 Tailscale）

校园网（nyu）通常不让设备之间互连，所以走 Tailscale：免费，加密，在哪都能连。

1. Mac 和 iPhone 都从 App Store 装 **Tailscale**，用同一个账号登录，都打开。
2. Mac 上让「下一站」接受 Tailscale 里的设备（只接受你自己的设备，校园网里别人连不进来）：
   ```bash
   cd ~/Documents/GitHub/timeplanner
   bash scripts/make_mac_app.sh --tailscale     # 以后从 Launchpad 打开下一站就是这个模式
   ```
3. 打印手机用的链接：
   ```bash
   timeplanner app --tailscale --link
   ```
   得到 `http://100.x.x.x:8737/?k=……`。用 AirDrop 或备忘录把它弄到手机上，粘进 iPhone「下一站」→ 设置 → 连 Mac，点「用这个链接」。显示「连上了」就好。

**链接就是钥匙**，别发给别人。

## 平时

- 浮条上的小圆点：绿 = 连着 Mac，灰 = 没填链接，橙 = 连不上（Mac 睡了、没开下一站、或 Tailscale 没开）。
- 连不上时照常用：清单和进度先存在手机上，连上自动补传；记的时间直接写进日历。
- 改模板（「今天」页点一块）要连着 Mac，因为模板就是 Mac 上的 `templates/day-templates.json`。

## 还没做的

- 手表（仓库根目录的 `Watch-NextStopApp.swift` 是旧 demo，还没接上）
- 锁屏 / 灵动岛显示正在记的那段（Live Activity）
- 「干了啥」：停下后问一句写进日历描述（Mac 的浮条有，手机还没有）
