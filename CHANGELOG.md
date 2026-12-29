# Changelog

> **中文版在下方 ↓**

## 1.0.3 — 2026-12-29

### GUI

- Added a full-window progress overlay while an in-app update is downloading and installing, with a linear progress bar and percentage. The downloader now reports real download progress; the overlay disappears if the update fails.
- Completed translations for the new update progress text and several previously untranslated log strings in all supported languages, including Traditional Chinese and Hong Kong Chinese.

## 1.0.2 — 2026-12-29

### GUI

- **Settings → Check for updates** now uses the same in-app update flow as the startup check: when a new version is found, Settings closes and the update dialog appears with **Update now / Later / Skip this version**. Choosing **Skip this version** also suppresses it at startup.
- When you already have the latest version, the status text still appears next to the button without a dialog.
- Prevented starting two in-app update flows at once: an update in progress now blocks a second update trigger, disables the Settings check button, and blocks main-window interactions until the update finishes or fails.
- IPA patching now validates the main app's `Info.plist` (presence, size ≤ 4 MiB and readability) before extracting the complete archive.

## 1.0.1 — 2026-12-29

### GUI

- The Apple ID status icon now turns gray when signed out or when the sign-in has expired, and returns to accent blue after signing in.
- Developer page: added a **Simulate signed out** test button next to **Simulate verification failure**. It does not delete the real login token; **Simulate login** or restarting the app restores the session.
- Added translations for the new developer control in all supported languages.

### Packaging and docs

- Rebuilt `Aurora-1.0.1.dmg`, `Aurora.zip` and `Aurora.zip.sig` for 1.0.1.
- Published the Ed25519-signed update package (`Aurora.zip` + `Aurora.zip.sig`); 1.0.0 users can update to 1.0.1 from inside the app.
- The update ZIP no longer includes AppleDouble metadata, so the extracted app keeps a valid code signature.
- Updated the README sponsor link and WeChat reward QR code. The CLI archive remains at 1.0.0 because the CLI did not change.

## 1.0 — 2026-12-28

### CLI

- `aurora sign` now accepts multiple `.ipa` paths and signs them in order as sign-only.
- Added pre-sign IPA validation (missing file, invalid/damaged archive, missing/unreadable Info.plist).
- Signed files are revealed in Finder after success; use `--no-reveal` to disable.
- Batch failures are reported while the remaining files continue; a summary is printed.
- CLI shares the GUI login state in Application Support (with one-time migration from a local state folder) and uses the same default Anisette server.
- Added the hidden `aurora install <IPA_PATH>...` subcommand and menu option 5 to install already-signed `.ipa` files without an Apple ID or re-signing.
- Hardened IPA validation and extraction: limit actual decompressed bytes, verify ZIP header consistency, reject symlinks and special file types, use unique pid-tagged temporary workspaces, and clean stale workspaces on startup.
- Signed output names are safely length-limited and reserved atomically to avoid cross-process collisions.
- Validate the ZIP central directory and entry count before constructing the archive object; reject case-colliding and Unicode-conflicting paths; extract only into an empty private (0700) directory without overwriting existing files; reuse the same opened archive for validation and extraction; normalize `--output-dir` to an absolute path; create private storage files before writing.
- Device installs use a unique PublicStaging directory per attempt and clean it up on success, failure, or upload error.
- Reject any `Info.plist` larger than 4 MiB during archive validation, before extracting the rest of the IPA; reject empty interior path components; use macOS CoreFoundation normalization and case folding to detect path collisions; cancel uploads and installation waits cooperatively so device-side staging is removed, including when connecting to the installation service fails.

### GUI

- New SwiftUI macOS app for signing and installing `.ipa` files with an Apple ID.
- Drag/drop selection, IPA information card, before-signing validation and friendly errors.
- Batch sign-only for multiple IPAs, per-item removal, and multi-device target picker.
- Sign-only files are revealed in Finder; a whole batch is selected once it finishes.
- Patch flow for display name, Bundle ID and icon.
- Log copy/export, update checks, and updater prompts.
- Apple ID sign-in with 2FA and optional encrypted password storage in the macOS Keychain.
- Current Apple ID account and online login-state verification.
- 15 UI languages, including Follow System; Taiwan and Hong Kong Traditional Chinese variants.
- System / Light / Dark appearance and macOS 26+ Liquid Glass interface.
- Hidden Developer page with device, update, Glass, batch and sign-in simulations.
- Refresh icon on the Apple ID card when startup login verification cannot reach Apple.
- Cancel signing during a task and retry only failed batch items; cancelled batches keep the in-flight and remaining IPA queue for retry.
- Batch sign-and-install for multiple IPAs in sequence (in addition to batch sign-only).
- Signing history (up to 200 entries, 7-day expiry, reveal sign-only output in Finder, clear history).
- System notifications when signing/installing finishes, succeeds or fails, with a test notification in Developer settings.
- Multiple Apple ID switching with per-account state snapshots and Keychain passwords, plus a warning before signing in again.
- Clear log button.
- Security hardening: login password passed via environment instead of process arguments; state file permissions restricted to 700/600; atomic account state snapshots; bounded IPA/ZIP validation and path traversal rejection; rollback-safe update installation; checked Keychain status codes; main-thread state updates.
- Single-IPA info card extracts the app icon and warns when the app contains extensions.
- Install-only button for an already-signed `.ipa` (no Apple ID or signing), sharing the device picker and signing history.
- Batch cancellation no longer re-queues items that already completed successfully; install-only validation runs outside the main thread.
- Install history no longer displays a misleading 7-day expiry; only re-signed items show a signing expiry.
- Update health is recorded only after the main window appears; the updater adds an independent rollback watchdog and commit marker for interrupted replacements.
- Patch flow bounds Info.plist reads; update downloads enforce size caps while streaming, limit signature response size, extract updates with the safe extractor, check parent-folder write permission, and reopen the old app on replacement-script failure; patch Cancel is disabled while a patch is running; Keychain deletion failures turn Remember Password back on with a log message.
- Install and sign-and-install use a cooperative cancel marker instead of killing the CLI mid-upload; remove the updater working directory on every pre-handoff failure path and remove a partial patched IPA when repacking fails.
- Settings and Developer pages unified into a 360×520 card with an in-card back button and push-style transition; custom language dropdown, animated Liquid Glass switching, and a unified modal backdrop.
- User guide expanded to 7 pages with recovery steps when an update is interrupted.

### Packaging and docs

- `Aurora-1.0.dmg` with a custom Finder background, Applications shortcut, and Aurora volume icon.
- `Aurora-CLI-1.0.0-macos-arm64.tar.gz` standalone CLI archive.
- Source in `GUI/AuroraApp.swift`, with assembly inputs in `GUI/Resources/`; release and build instructions in `docs/GUIDE.md` and `docs/GUIDE.zh-CN.md`.
- Login state, tokens, Anisette identity and other per-user records are never packaged.


---

# 更新日志（中文）

## 1.0.3 — 2026-12-29

### GUI

- 应用内更新下载和安装期间新增全屏进度遮罩，显示进度条和百分比；下载器会回报真实下载进度，更新失败时遮罩消失。
- 补全新增的更新进度文案和几处原先未翻译日志的全部支持语言翻译（含繁体中文和香港中文）。

## 1.0.2 — 2026-12-29

### GUI

- **设置 → 检查更新** 改为和启动时检查更新同一套应用内更新流程：检测到新版本后会关闭设置窗口，并弹出 **立即更新 / 稍后更新 / 忽略更新**；选择「忽略更新」后，启动时也不再提示该版本。
- 已是最新版本时仍在按钮旁显示提示文字，不弹窗。
- 防止同时启动两套应用内更新流程：更新进行中会拦截再次更新、禁用设置里的检查更新按钮，并暂时禁用主窗口交互，直到更新完成或失败。
- 改包现在会先校验主 App 的 `Info.plist`（存在、≤ 4 MiB 且可读取），通过后再完整解压 IPA。

## 1.0.1 — 2026-12-29

### 图形界面

- 未登录或登录失效时，Apple ID 状态图标现在会变灰；登录后恢复蓝色。
- 开发页新增「模拟未登录」测试按钮，紧挨「模拟无法验证」。它不会删除真实登录 token；点「模拟登录」或重启 App 即可恢复登录状态。
- 新增控件的全部支持语言翻译。

### 打包与文档

- 为 1.0.1 重新生成 `Aurora-1.0.1.dmg`、`Aurora.zip` 和 `Aurora.zip.sig`。
- 发布 Ed25519 签名的更新包（`Aurora.zip` + `Aurora.zip.sig`）；1.0.0 用户可以在 App 内直接更新到 1.0.1。
- 更新 ZIP 不再包含 AppleDouble 元数据，解包后的 App 代码签名保持有效。
- README 加入赞助链接和微信赞赏码。命令行版没有改动，仍为 1.0.0。

## 1.0 — 2026-12-28

### 命令行

- `aurora sign` 现在可以一次传入多个 `.ipa`，按顺序批量仅签名。
- 新增签名前 IPA 校验（文件不存在、不是合法/损坏的压缩包、缺少或无法读取 Info.plist）。
- 签名成功后会在 Finder 中选中文件；加 `--no-reveal` 可关闭。
- 批量中某个文件失败时会继续处理其余文件，并在结束时汇总。
- CLI 与 GUI 共用 Application Support 里的登录状态（旧版当前目录状态会自动迁移），默认 Anisette 服务器也一致。
- 新增隐藏的 `aurora install <IPA_PATH>...` 子命令和菜单第 5 项：安装已签名的 `.ipa`，不需要 Apple ID，也不重新签名。
- 加固 IPA 校验与解压：限制实际解压字节数、校验 ZIP 头一致性、拒绝符号链接和特殊文件类型、使用带 PID 的唯一临时目录并在启动时清理残留。
- 签名输出文件名按长度安全截断，并用原子方式占用文件名，避免多进程重名冲突。
- 在构造归档对象前校验 ZIP 中央目录和条目数；拒绝大小写/Unicode 归一化后会冲突的路径；只解压到空的私有 0700 目录且不覆盖已有文件；校验和解压复用同一打开的文件；`--output-dir` 规范化为绝对路径；状态文件创建时就设置私有权限。
- 设备安装每次使用唯一的 PublicStaging 临时目录，并在成功、失败或上传出错时清理。
- 在归档校验阶段就拒绝超过 4 MiB 的 `Info.plist`，不会先解压整包；拒绝内部空路径段；macOS 上使用 CoreFoundation 的规范化与大小写折叠检测路径冲突；上传和等待安装连接时支持协作式取消，安装服务连接失败和取消都会清理设备端临时目录。

### 图形界面

- 新的 SwiftUI macOS 应用，使用 Apple ID 为 `.ipa` 签名并安装。
- 支持拖放选择、IPA 信息卡、签名前校验和更友好的错误提示。
- 支持多 IPA 批量仅签名、逐项移除和多设备目标选择。
- 仅签名文件会在 Finder 中显示；批量完成后会选中所有成功的 IPA。
- 支持改包：修改显示名、Bundle ID 和图标。
- 支持复制 / 导出日志、检查更新和更新提示。
- 支持 Apple ID 登录及 2FA，可选把密码加密保存到 macOS 钥匙串。
- 显示当前 Apple ID 账号，并在启动时联网验证登录状态。
- 支持 15 种界面语言和跟随系统，包含繁體中文（台灣）和繁體中文（香港）。
- 支持系统 / 浅色 / 深色外观，以及 macOS 26+ 的液态玻璃界面。
- 隐藏的开发者页，包含设备、更新、液态玻璃、批量签名和登录的模拟测试。
- 启动登录验证无法连接 Apple 时，Apple ID 卡片右侧显示刷新图标，点击可重试。
- 签名过程中可以取消任务；批量失败后可以只重试失败项。
- 单个 IPA 信息卡显示 App 图标；含扩展时显示改包风险提示。
- 新增「仅安装」按钮：安装已签名的 `.ipa`，不需要 Apple ID 或重新签名，共用设备选择和签名历史。
- 批量取消不再把已经成功完成的项重新放进待重试列表；仅安装的预检移出主线程。
- 安装历史不再显示误导性的 7 天有效期；只有重新签名的记录才显示签名到期时间。
- 更新健康标记延后到主窗口显示后写入；更新器增加独立的回滚看门狗和提交标记，用于替换过程被中断时恢复旧版。
- 改包时限制 Info.plist 读取大小；更新下载改为边下载边限制大小，并限制签名响应大小；更新包改用安全解压器；安装前检查父目录写权限，替换脚本失败会重新打开旧 App；改包运行时禁用取消按钮；钥匙串删除失败会恢复“记住密码”并写提示。
- 安装和签名安装改用取消标记文件，不再在上传中途直接杀掉 CLI；更新器在交给替换脚本前的所有失败路径都会删除临时目录；改包重新打包失败时也会删除残留的半成品 IPA。
- 设置页和开发页统一为 360×520 卡片，卡片内返回按钮 + push 式过渡；自定义语言下拉、液态玻璃切换过渡和统一的弹窗遮罩。
- 使用说明扩充到 7 页，新增「更新中断了怎么办？」恢复教程。

### 打包与文档

- `Aurora-1.0.dmg`：自定义 Finder 背景、Applications 快捷方式和 Aurora 卷图标。
- `Aurora-CLI-1.0.0-macos-arm64.tar.gz` 独立命令行压缩包。
- 源码位于 `GUI/AuroraApp.swift`，组装 App 所需的输入文件在 `GUI/Resources/`；发布和构建说明在 `docs/GUIDE.md` 和 `docs/GUIDE.zh-CN.md`。
- 登录状态、token、Anisette 身份和其他用户记录永远不会打入安装包。
