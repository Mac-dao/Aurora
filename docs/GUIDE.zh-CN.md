![Aurora — 免费 Apple ID 签名 · iPhone / iPad 应用安装](https://github.com/Mac-dao/Aurora/raw/main/docs/banner.zh-CN.png)

<div align="center">

[English](https://github.com/Mac-dao/Aurora/blob/main/docs/GUIDE.md) | **简体中文**

</div>

> 这是完整使用、构建和发布说明。返回项目主页：[README](https://github.com/Mac-dao/Aurora/blob/main/README.zh-CN.md)。

<div align="center">
  <div>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?style=flat-square&logo=apple&logoColor=white" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-blue?style=flat-square" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="iOS 15+" src="https://img.shields.io/badge/iOS-15%2B-5B5BD6?style=flat-square" /></a>
  </div>

  <p>
    <a href="https://github.com/Mac-dao/Aurora/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="license" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases/latest"><img src="https://img.shields.io/badge/release-v1.0.2-blue?style=flat-square" alt="latest release" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img src="https://img.shields.io/badge/download-DMG-black?style=flat-square" alt="downloads" /></a>
  </p>
</div>

Aurora 是一个给 iPhone / iPad 签名并安装 `.ipa` 的 macOS 应用：用你自己的 Apple ID 做免费开发签名。它带图形界面，也保留命令行工具 `bin/aurora`。
它基于 [isideload](https://github.com/nab138/isideload)（MIT License）修改而来。
修改说明见 [MODIFICATIONS.md](https://github.com/Mac-dao/Aurora/blob/main/MODIFICATIONS.md)；更新日志见 [CHANGELOG.md](https://github.com/Mac-dao/Aurora/blob/main/CHANGELOG.md)。

![Aurora 主界面](https://github.com/Mac-dao/Aurora/raw/main/docs/main-window.png)

> **签名类型：** 这是 **Apple 开发者开发签名**（免费个人团队）——不是分发签名、企业签名，也不是越狱签名。这样签出的 App 是开发版本。iOS / iPadOS 16 及以上**必须打开「开发者模式」**；iOS / iPadOS 15 则到设置里信任开发者证书即可。开启方法见下面的「第 7 步 — 在设备上第一次打开」。

> **重要：** 免费 Apple ID 签名的 App **7 天后过期**。
> 到期前重新签名即可继续使用（图形版点「开始签名安装」/「仅签名」，命令行菜单选 3 / 4）。
> **覆盖安装不要删 App**，数据才会保留。

## 需要

- 一台 Apple Silicon 的 Mac（M1 / M2 / M3 …）
  - **仅支持 Apple Silicon —— 不支持 Intel Mac**
  - 图形版 App：macOS 14 及以上
  - 单独使用 `bin/aurora` 命令行最低需要 macOS 11
  - 预编译的 `bin/aurora` 只有 macOS arm64
- 用数据线连接 Mac 的 iPhone 或 iPad
  - **iOS / iPadOS 15 及以上**
  - iOS 16 及以上需要开启开发者模式；iOS 15 信任开发者证书即可
  - 能运行 iOS 15+ 的 iPhone / iPad 理论上都可以（在 iPad Air 5、iPadOS 27.3.1 上测过）
- 一个 Apple ID（免费的就行）
- 其他都不用装 —— 图形版已经包含签名后端；命令行用 `bin/aurora`（已带依赖）。只有用命令行时才需要终端（macOS 自带）。

## 图形版（推荐）

### 下载和安装

1. 打开 GitHub 的 **Releases** 页面，下载 `Aurora-1.0.2.dmg`。
2. 打开 DMG（不是把 `.dmg` 文件本身拖进去），把窗口里的 **Aurora.app** 拖进 **Applications**。
3. 第一次打开如果被 macOS 拦截：在「应用程序」里右键 Aurora → **打开**，
   或到 **系统设置 → 隐私与安全性** 里允许打开。

图形版已经包含签名所需的后端工具，不需要装 Rust 或 Python。

### 开始使用

1. **连接设备**：用 USB 线把 iPhone / iPad 连接到 Mac，在设备上点「信任」。
   连接多台设备时，设备卡片会变成下拉菜单，可以选择目标设备。
2. **登录 Apple ID**：点「登录 Apple ID」。需要密码和 6 位双重认证验证码。
   可以勾选 **「记住密码（加密）」**，密码保存在 macOS 钥匙串。
3. **选择 IPA**：把 `.ipa` 拖进窗口，或点空白区域选择文件。
   单个 IPA 会显示信息卡：App 名、版本、Bundle ID、大小、最低 iOS。
4. **签名**：点「开始签名安装」或「仅签名」。
5. **首次打开 App**：如果提示需要开发者模式，去
   设置 → 隐私与安全性 → 开发者模式 打开并重启。

### 功能一览

- **多语言**：15 种语言，可选「跟随系统」；繁體中文分台灣和香港两种用词。
- **外观**：系统 / 浅色 / 深色。macOS 26+ 可在设置里打开 Liquid Glass 液态玻璃界面（macOS 26 以下不显示这个选项）。
- **选择 IPA**：拖入、点击选择、多选；「添加…」继续追加，「更换…」替换当前。批量列表可以逐个移除。
- **批量处理**：多选 IPA 后可以「开始签名安装」按顺序逐个签名并安装，也可以「仅签名」；某一个失败不会中断后续。取消时会保留当前项和剩余队列，之后可以用「重试失败项」继续。
- **取消与重试**：签名 / 安装期间可以点「取消签名」；批量结束有失败项时，可以点「重试失败项」只重跑失败的文件。
- **IPA 图标与扩展提示**：单个 IPA 信息卡显示 App 图标；检测到 PlugIns / Extensions 时会提示「含 App 扩展 · 改包可能出现问题」。
- **改包**：选中单个 IPA →「改包…」，可以改显示名、Bundle ID 和图标。会生成新的 IPA，不改原文件；部分 App 改包后可能出错。
- **日志**：支持「复制日志」「清空日志」「导出日志…」。
- **签名历史**：右上角时钟图标查看最近 200 条记录，包括「仅签名 / 安装」、使用的 Apple ID 和时间；仅签名记录还会显示 7 天有效期和剩余天数。仅签名的记录可以在 Finder 中显示，历史可以清空。
- **完成通知**：单个或批量签名 / 安装结束、成功或失败时会发送系统通知；设置 → 开发者里可以测试通知。
- **多 Apple ID**：Apple ID 卡片右侧的账号图标可以查看并切换已登录过的 Apple ID，每个账号的状态和密码分开保存（密码在 Keychain）；已登录时再次登录会先提醒可能新增 MacBook Pro 设备。
- **Finder**：仅签名成功后自动在 Finder 中定位；批量完成后选中所有成功的 IPA。
- **签名前校验**：不是合法 IPA、文件损坏、缺少 Info.plist 或无法读取时会直接报错，不会开始签名。
- **登录状态**：Apple ID 卡片显示当前账号；启动时会联网验证。登录过期会显示「登录已失效」，网络问题时显示「已登录（无法验证）」，不会误退出登录；无法验证时，Apple ID 卡片右侧会出现刷新图标，点击可重试验证登录。
- **更新检查**：设置里可以检查 GitHub Release；断网、超时、限流或 GitHub 不可用时会显示对应的友好提示。

### 登录状态文件

登录状态保存在：

```
~/Library/Application Support/Aurora/isideload-state/
```

这里面有 token、adsid、apple_id 和 Anisette 设备状态。它们只在本机，不会被打包进发布版，也不应该上传或提交到仓库。

这个状态目录还保存着模拟 Mac 的设备身份（`ani_state_3`）。复用同一份状态时不会再新增 MacBookPro 设备；删除后重新登录会生成新的设备身份。建议不要删除这个目录。

## 命令行版（可选）

### 第 1 步 — 下载 Aurora

在 GitHub 上点绿色的 **Code** 按钮 → **Download ZIP**，然后解压。
（会 git 的话也可以克隆仓库。）

打开 Aurora 文件夹，应该能看到 `bin/`、`examples/`、`aurora/`、`login.command`、`README.md` 等等。

### 第 2 步 — 连接设备

1. 用 USB 线把 iPhone / iPad 连到 Mac。
2. 在设备上点 **信任此电脑** 并输入锁屏密码。
3. 保持连接。

### 第 3 步 — 打开终端

按 `Cmd + Space`，输入 `Terminal`，回车。

### 第 4 步 — 进入 Aurora 文件夹

输入 `cd `（有个空格），从访达把 Aurora 文件夹拖进终端窗口，然后回车。
例子：

```sh
cd /Users/yourname/Downloads/Aurora
```

（把文件夹拖进去会自动填好路径。）

### 第 5 步 — 打开 Aurora 并登录

运行：

```sh
./bin/aurora
```

如果终端提示 `Permission denied`，先运行一次 `chmod +x bin/aurora login.command`。

它会先让你选语言：输入 `1` 用中文，输入 `2` 用 English，然后回车。
接着出现一个简单的数字菜单。输入 `1` 回车就是登录。

只需要填：

1. **Apple ID** — 邮箱或手机号。
2. **密码** — 输入时不会显示。
3. **6 位验证码** — 你的 iPhone / iPad（或其他 Apple 设备）上会弹出
   「你的 Apple 账户正用于登录一台新设备」→ 点 **Allow / 允许** → 会出现一个 6 位数字 →
   把它输入终端并回车。

   这个提示长这样（可能是你自己的语言）：

   ![Apple sign-in prompt: tap Allow](https://github.com/Mac-dao/Aurora/raw/main/docs/2fa-allow.png)

   - 在设备上点蓝色的 **Allow / 允许**。
   - 同一个页面会显示 **6 位数字**。
   - 把这个数字输入终端并回车。
   - 如果你点了 **Don't Allow / 不允许**，登录会失败 —— 重新运行 `./bin/aurora` 就行。

   地图上显示的地方不一定是你家。这很正常（它取决于工具使用的网络连接），不影响使用。

看到 `Successfully logged in as ...` 就说明登录好了。按回车回到菜单。

登录状态会保存，一般只需要登录一次。之后再打开菜单直接选 `3`、`4` 或 `5` 就行；如果重复点登录，菜单会先警告你——反复登录可能会在 Apple ID 的「设备」列表里多出新的 **MacBook Pro**。

### 第 6 步 — 签名并安装 App

把 `.ipa` 文件放在好找的地方（比如「下载」文件夹）。

运行：

```sh
./bin/aurora
```

先输入 `1`（中文）或 `2`（English）选语言，然后输入 `3` 回车。
把 `.ipa` 文件拖进终端窗口（或者粘贴路径），回车。接下来会自动完成，不用记一堆命令。

成功的话会看到：

- `Successfully obtained certificate`
- `Registered app IDs`
- `Enabling capabilities: ["INCREASED_MEMORY_LIMIT"]`（App 需要的话）
- `App signed!`
- `Installing: 10% ... 100%`
- `App installed successfully`

大的 App 传输可能要几分钟。

### 仅签名（不安装）

如果你只想要签名好的 `.ipa` 文件，暂时不想装到设备上：

- **命令行：** 运行 `./bin/aurora`，选语言，输入 `4`，再输入 / 拖入 `.ipa` 路径。
  签好的文件会保存到 `~/Documents`，文件名是 `<名字>-signed.ipa`，不会写其他文件。

- **图形版：** 点「开始签名安装」旁边的 **「仅签名」**。
  签好的文件会保存到 **设置 → 仅签名保存位置** 显示的文件夹
  （默认是「文稿」文件夹），文件名是 `<名字>-signed.ipa`。

### 第 7 步 — 在设备上第一次打开

打开 App。iOS 可能会提示 **「需要启用开发者模式」**。

去 **设置 → 隐私与安全性 → 开发者模式**，打开它，重启设备，重启后再确认一次。

如果设置里没有「开发者模式」开关，把设备连上 Mac，在终端运行：

```sh
python3 -m pip install pymobiledevice3
python3 -m pymobiledevice3 amfi reveal-developer-mode
```

然后再看：**设置 → 隐私与安全性 → 开发者模式**。

### 第 8 步 — 完成

打开 App，搞定。

## 命令行速查（aurora 1.0.0）

命令行版与图形版共用登录状态（`~/Library/Application Support/Aurora/isideload-state`）；默认 Anisette 服务器同为 `mac-ani.jkcoxson.com`。

**只需要一条命令：**

```sh
./bin/aurora
```

它会先让你选语言：输入 `1` 用中文，`2` 用 English，然后进入数字菜单：

1. 登录 Apple ID
2. 查看已连接的设备
3. 签名并安装 IPA
4. 仅签名（保存 `<名字>-signed.ipa` 到 `~/Documents`）
5. 仅安装已签名 IPA（不重新签名、不需要登录 Apple ID）
6. 退出

输入数字回车就行，不用记参数和长命令。

登录状态会保存，一般只需要登录一次；已登录时再点登录会先提醒你，因为重复登录可能会在 Apple ID 的「设备」列表里多出新的 **MacBook Pro**。之后直接选 `3`、`4` 或 `5` 即可。

需要脚本调用时，子命令（`auth`、`device`、`account`、`sideload`、`sign`、`install`）仍然保留；`sign` 和 `sideload` 支持一次传多个 `.ipa` 批量处理，某个失败不会中断后面的。

查看版本：

```sh
./bin/aurora --version
# aurora 1.0.0
```

## 开发者页（仅图形版）

桌面图形版有一个隐藏的 **「开发」** 页（里面是模拟/测试按钮）。

里面有「模拟无法验证」按钮，可以模拟 Apple ID 验证失败，测试卡片右侧的刷新图标；不用真正断网。

1. 打开 **设置**（齿轮图标）。
2. 在最下面，连点 **当前版本号** **10 下**。
3. 输入密码：

   ```
   auroradeveloppermode
   ```

4. 进入开发页。点列表底部的 **「关闭开发者模式」** 可以重新锁上。

点击设置面板外的**灰色半透明区域**现在会关闭设置。

这个密码只是防止误点，**不是安全功能**。Aurora 是开源的，密码本来就是公开的。

## 7 天后

免费 Apple ID 签名的 App **7 天后过期**。App 打不开时你就知道了。

重新签名（图形版）：

1. 把设备重新连到 Mac，打开 Aurora。
2. 选同一个 `.ipa`，点「开始签名安装」；只需要文件就点「仅签名」。
3. 如果提示登录失效，重新登录 Apple ID。
4. 覆盖安装，不要删 App。

命令行：

1. 在终端里重新进入 Aurora 文件夹，运行 `./bin/aurora`。
2. 如果登录过期了，输入 `1` 重新登录。
3. 输入 `3`，再把同一个 `.ipa` 拖进终端窗口，回车。

**不要删 App** —— 用新签名的版本覆盖安装，数据会保留。

## 常见问题

### `Developer error 1100: Your session has expired`

运行 `./bin/aurora`，输入 `1` 重新登录；然后输入 `3`，再输入同一个 `.ipa` 的路径。
这个菜单的登录和签名都会自动使用 `mac-ani.jkcoxson.com`，不需要手动填什么服务器参数。

### `Auth error -20970` / `deadline has elapsed` / `Anisette error`

- 检查网络连接。
- 确认 anisette 服务器能连上。菜单会自动使用
  `mac-ani.jkcoxson.com`。
- 更新到最新的 Aurora 版本 / 重新下载仓库。
- 还是不行的话，提 issue 并把完整报错贴上。

## 从源码构建（可选）

### 图形版

需要 Xcode Command Line Tools 的 macOS 26 SDK。App 仍然运行在 macOS 14+，但液态玻璃 API 需要 SDK 26 才能编译。GUI 源码在 `GUI/AuroraApp.swift`；`GUI/Resources/` 里有组装 App 所需的 `Info.plist` 和图标。

```sh
SDK="${SDK:-$(xcrun --show-sdk-path)}"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -sdk "$SDK" -module-cache-path .modulecache \
  GUI/AuroraApp.swift -o Aurora \
  -framework SwiftUI -framework AppKit -framework UniformTypeIdentifiers -framework Security
```

然后组装并签名 App：

```sh
mkdir -p Aurora.app/Contents/MacOS Aurora.app/Contents/Resources
cp Aurora Aurora.app/Contents/MacOS/Aurora
cp GUI/Resources/Info.plist Aurora.app/Contents/Info.plist
cp GUI/Resources/AppIcon.icns GUI/Resources/github-mark.png Aurora.app/Contents/Resources/
cp bin/aurora Aurora.app/Contents/Resources/aurora
codesign --force --deep --sign - Aurora.app
```

这套命令使用 macOS 26.5 SDK 验证过。如果你的测试版系统默认 SDK 缺少 SwiftUI 宏插件，可以在运行前设置 `SDK=/另一个SDK路径`。

### 命令行

需要 Rust 和 Apple 的命令行工具（`xcode-select --install`）。

```sh
cd examples/cli
cargo build --release
# 输出：target/release/aurora
```

## 发布更新（维护者说明）

Release 附件分三种：

- **`Aurora-1.0.2.dmg`**：给用户手动下载安装（拖进 Applications）
- **`Aurora.zip` + `Aurora.zip.sig`**：给 App 内的「立即更新」使用（首版可不传，从下一版开始必须传）
- **`Aurora-CLI-1.0.0-macos-arm64.tar.gz`**：给 Apple Silicon Mac 单独使用的命令行版

图形版的 **「检查更新」** 按钮会向 GitHub 查询最新 Release：

- `https://api.github.com/repos/Mac-dao/Aurora/releases/latest`

它会比较 Release 的 `tag_name`（例如 `v1.0.2`）和 App 的 `CFBundleShortVersionString`。

图形版每次启动也会检查一次。有新版本时会弹出一个有三个按钮的弹窗：
**立即更新**、**稍后更新**、**忽略更新**。
「稍后更新」会在下次启动时再问；「忽略更新」会记住这个版本，只有出现更新的版本才会再问。
**立即更新** 会下载 Release 里的第一个 `.zip` 附件，替换 Aurora.app 并重启。
如果没有 `.zip` 附件，就改为打开 Release 页面。每次 Release 都要挂一个包含 `Aurora.app` 的 zip。

更新包用 **Ed25519** 密钥签名。公钥在 `Aurora.app/Contents/Info.plist` 的
`SUPublicEDKey` 里；私钥绝对不能提交进仓库。

发布新版本：

1. 修改 `GUI/Resources/Info.plist` 的 `CFBundleShortVersionString`（例如 `1.0.1` → `1.0.2`），然后按上面的步骤组装 App。
2. 重新构建 App 并压缩成 zip（里面的顶层要有 `Aurora.app`）。
3. 签名这个 zip：

   ```sh
   node scripts/sign_update.mjs Aurora.zip /path/to/aurora-ed25519-private.pem > Aurora.zip.sig
   ```

4. 创建一个 **GitHub Release**，tag 例如 `v1.0.2`；以后每个版本同时上传 **`Aurora-1.0.2.dmg`、`Aurora.zip`、`Aurora.zip.sig` 和 `Aurora-CLI-1.0.0-macos-arm64.tar.gz`**，
   然后发布（不要存成草稿，也不要选预发布）。第一个版本只传 `Aurora-1.0.dmg` 和命令行压缩包就够，zip 和 sig 是可选的。
5. 用户启动时会收到更新提示。如果 `.sig` 缺失或不对，App 会拒绝安装这个更新。

如果 Release 没有 `.sig` 附件，更新按钮不会安装它。

不要上传第二个 `.zip`，也不要给命令行版单独建一个 Release。App 更新器取的是第一个 `.zip` 附件，并检查 `/releases/latest`，这两种做法都可能让自动更新失效。命令行压缩包请保持 `.tar.gz`，放在同一个 Release 里。

## 开源许可与致谢

Aurora 基于 [nab138/isideload](https://github.com/nab138/isideload)，使用 MIT License。
原有的许可证和版权声明都保留在这个仓库里。
修改说明：见 [MODIFICATIONS.md](https://github.com/Mac-dao/Aurora/blob/main/MODIFICATIONS.md)。
Aurora 由 DSH（DeepSeek Harness）编写，ChatGPT 检查。
