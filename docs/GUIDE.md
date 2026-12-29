![Aurora — Free Apple ID IPA signing for iPhone & iPad](https://github.com/Mac-dao/Aurora/raw/main/docs/banner.png)

<div align="center">

**English** | [简体中文](https://github.com/Mac-dao/Aurora/blob/main/docs/GUIDE.zh-CN.md)

</div>

> Full usage, build and release guide. Back to the project page: [README](https://github.com/Mac-dao/Aurora/blob/main/README.md).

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

Aurora is a macOS app for signing and installing iPhone / iPad `.ipa` files with your own Apple ID. It has a graphical app and also ships the `bin/aurora` command-line tool.
It is a modified build of [isideload](https://github.com/nab138/isideload) (MIT License).
See [MODIFICATIONS.md](https://github.com/Mac-dao/Aurora/blob/main/MODIFICATIONS.md) for changes and [CHANGELOG.md](https://github.com/Mac-dao/Aurora/blob/main/CHANGELOG.md) for the release notes.

![Aurora main window](https://github.com/Mac-dao/Aurora/raw/main/docs/main-window-en.png)

> **Signing type:** this is **Apple Developer development signing** with a free personal team — not a distribution, enterprise or jailbreak signature. Apps signed this way are development builds. On iOS / iPadOS 16 and later, **Developer Mode must be turned on**; on iOS / iPadOS 15, trust the developer certificate in Settings instead. See **Step 7 — First launch on the device** below for details.

> **Important:** apps signed with a free Apple ID expire after **7 days**.
> To keep using the app, sign it again before it expires (Sign & Install / Sign only in the GUI, or option 3 / 4 in the CLI menu).
> Install over the old app (do not delete it) so its data stays.

## Requirements

- A Mac with Apple Silicon (M1 / M2 / M3 …)
  - **Apple Silicon only — Intel Macs are NOT supported**
  - GUI app: macOS 14 or later
  - the prebuilt `bin/aurora` CLI alone needs macOS 11+
  - the prebuilt `bin/aurora` is macOS arm64 only
- An iPhone or iPad connected to the Mac with a USB cable
  - **iOS / iPadOS 15 or later**
  - iOS 16 or later requires Developer Mode; on iOS 15, trust the developer certificate instead
  - any iPhone or iPad model that runs iOS 15+ should work (tested on iPad Air 5, iPadOS 27.3.1)
- An Apple ID (a free one is fine)
- Nothing else to install — the GUI includes the signing backend, and `bin/aurora` already has its dependencies. The CLI runs from the built-in macOS Terminal.

## GUI app (recommended)

### Download and install

1. Go to the GitHub **Releases** page and download `Aurora-1.0.2.dmg`.
2. Open the DMG (do not drag the `.dmg` file itself into Applications), then drag **Aurora.app** from the window into **Applications**.
3. If macOS blocks the first launch: right-click Aurora in Applications → **Open**, or allow it in **System Settings → Privacy & Security**.

The GUI includes the signing backend; Rust and Python are not required.

### Getting started

1. **Connect your device**: plug the iPhone / iPad into the Mac with a USB cable and tap Trust. With several devices connected, the Device card becomes a menu where you pick the target.
2. **Sign in**: click Sign in with Apple ID. You need your password and the 6-digit two-factor code. Enable **Remember password (encrypted)** to store the password in the macOS Keychain.
3. **Choose an IPA**: drop it into the window or click the empty area. A single IPA shows an info card with app name, version, Bundle ID, size and minimum iOS.
4. **Sign**: click Sign & Install, or Sign only.
5. **First launch**: if the app asks for Developer Mode, go to Settings → Privacy & Security → Developer Mode, turn it on and restart.

### Features

- **Languages**: 15 languages plus Follow System, with separate Taiwan and Hong Kong Traditional Chinese wording.
- **Appearance**: System / Light / Dark. On macOS 26+ you can turn on the Liquid Glass interface in Settings; the option is hidden below macOS 26.
- **IPA selection**: drag, click, multi-select; Add… appends files and Change… replaces the current selection. Each batch row can be removed separately.
- **Batch processing**: with multiple IPAs selected you can Sign and install them one by one in order, or use Sign only; one failure does not stop the rest. Cancelling keeps the current item and remaining queue so Retry failed items can resume later.
- **Cancel and retry**: a Cancel signing button is available while signing/installing; after a batch with failures, Retry failed items reruns only the failed files.
- **IPA icon and extension warning**: the single-IPA card shows the app icon and warns “Contains app extensions · patching may fail” when PlugIns / Extensions are detected.
- **Patch**: select one IPA → Patch… to change the display name, Bundle ID and icon. A new IPA is created without modifying the original; some apps may break after patching.
- **Logs**: Copy log, Clear log, and Export log….
- **Signing history**: the clock icon in the top-right shows up to 200 recent records with Sign only / Install, Apple ID and date; sign-only entries also show their 7-day expiry and remaining days. Sign-only entries can be revealed in Finder, and the history can be cleared.
- **Finish notifications**: a system notification is posted when single or batch signing/installing finishes, succeeds or fails; Settings → Developer has a Test notification button.
- **Multiple Apple IDs**: the account icon on the Apple ID card lists and switches saved Apple IDs. Each account keeps its own state and password (password in Keychain); signing in again while already signed in warns that it may add another MacBook Pro device.
- **Finder**: after Sign only succeeds, the IPA is revealed in Finder; after a batch completes, all successful IPAs are selected.
- **Validation before signing**: a non-IPA, damaged file, missing Info.plist or unreadable plist is rejected with a message instead of starting the signer.
- **Sign-in state**: the Apple ID card shows the current account and verifies it online at startup. An expired session shows “Sign-in expired”; a network failure shows “Signed in (couldn't verify)” instead of logging you out, with a refresh icon on the right of the Apple ID card to retry.
- **Update checks**: Settings checks GitHub Releases; offline, timeout, rate-limit and GitHub-unavailable cases get friendly messages.

### Sign-in state files

The saved login lives in:

```
~/Library/Application Support/Aurora/isideload-state/
```

It contains the token, adsid, apple_id and Anisette device state. These files are local only, are not included in the release, and must not be uploaded or committed.

This state also stores the simulated Mac identity (`ani_state_3`). Reusing it avoids adding another MacBook Pro to the Apple ID device list; deleting it and signing in again creates a new identity. Keep this folder.

## Command-line version (optional)

### Step 1 — Download Aurora

On GitHub, click the green **Code** button → **Download ZIP**, then unzip it.
(Or clone the repository if you know how.)

Open the Aurora folder. You should see `bin/`, `examples/`, `aurora/`, `login.command`, `README.md` and more.

### Step 2 — Connect your device

1. Connect the iPhone / iPad to the Mac with a USB cable.
2. On the device, tap **Trust This Computer** and enter its passcode.
3. Keep it connected.

### Step 3 — Open Terminal

Press `Cmd + Space`, type `Terminal`, press Enter.

### Step 4 — Go into the Aurora folder

Type `cd ` (with a space), drag the Aurora folder from Finder into the Terminal window, then press Enter.
Example:

```sh
cd /Users/yourname/Downloads/Aurora
```

(Dragging the folder fills in the path for you.)

### Step 5 — Start Aurora and log in

Run:

```sh
./bin/aurora
```

If Terminal says `Permission denied`, run `chmod +x bin/aurora login.command` once.

It first asks you to choose a language — type `1` for 中文 or `2` for English, then press Enter.
You will then see a simple numbered menu. Type `1` and press Enter to log in.

It asks only:

1. **Apple ID** — your email or phone number.
2. **Password** — it will not be shown while you type.
3. **6-digit verification code** — your iPhone / iPad (or another Apple device) will show
   “Apple Account is being used to sign in on a new device” → tap **Allow** → a 6-digit code
   appears → type it into Terminal and press Enter.

   Here is what the English prompt looks like. Apple's location and wording can vary: a trusted iPhone / iPad may say “on a new device,” while the example below is for a web sign-in.

   ![Apple sign-in prompt: tap Allow](https://github.com/Mac-dao/Aurora/raw/main/docs/2fa-allow-en.png)

   _Screenshot from [Apple Support](https://support.apple.com/en-us/102606)._

   - Tap the blue **Allow / 允许** button on the device.
   - The same screen then shows a **6-digit number**.
   - Type that number into Terminal and press Enter.
   - If you tap **Don't Allow / 不允许**, the sign-in fails — just run `./bin/aurora` again.

   The place shown on the map may not be where you live. That is normal (it is based on
   the network connection the tool uses) and does not affect anything.

When you see `Successfully logged in as ...`, you are logged in. Press Enter to return to the menu.

The login is saved — normally you only log in once. On later runs, just choose `3`, `4` or `5`; the menu will warn you before logging in again, because repeating the login can add another **MacBook Pro** entry to your Apple ID device list.

### Step 6 — Sign and install the app

Put the `.ipa` file somewhere easy to find (for example your Downloads folder).

Run:

```sh
./bin/aurora
```

Choose the language (`1` or `2`), then type `3` and press Enter.
Drag the `.ipa` file into the Terminal window (or paste its path) and press Enter.
The rest is automatic — no long commands to type.

If it works you will see:

- `Successfully obtained certificate`
- `Registered app IDs`
- `Enabling capabilities: ["INCREASED_MEMORY_LIMIT"]` (if the app asks for it)
- `App signed!`
- `Installing: 10% ... 100%`
- `App installed successfully`

The transfer can take a few minutes for a large app.

### Sign only (without installing)

If you only want a signed `.ipa` file and do not want to install it right now:

- **CLI:** run `./bin/aurora`, choose the language, type `4`, then enter/drag the `.ipa` path.
  The signed file is saved to `~/Documents` as `<name>-signed.ipa`. Nothing else is written.

- **GUI:** click **Sign only** (仅签名) next to Sign & Install.
  The signed copy is saved to the folder shown in **Settings → Sign-only save location**
  (default: the Documents folder), as `<name>-signed.ipa`.

### Step 7 — First launch on the device

Open the app. iOS may say **Developer Mode Required**.

Go to **Settings → Privacy & Security → Developer Mode**, turn it on, restart the device,
and confirm again after the restart.

If the Developer Mode switch is not in Settings, connect the device to the Mac and run in Terminal:

```sh
python3 -m pip install pymobiledevice3
python3 -m pymobiledevice3 amfi reveal-developer-mode
```

Then look again: **Settings → Privacy & Security → Developer Mode**.

### Step 8 — Done

Open the app. That's it.

## Command-line quick reference (aurora 1.0.0)

The CLI shares the login state with the GUI (`~/Library/Application Support/Aurora/isideload-state`) and uses the same default Anisette server, `mac-ani.jkcoxson.com`.

**The only command you need:**

```sh
./bin/aurora
```

It asks you to choose a language — type `1` for 中文 or `2` for English — and then shows a numbered menu:

1. Log in to Apple ID
2. Show connected devices
3. Sign and install an IPA
4. Sign only (saves `<name>-signed.ipa` to `~/Documents`)
5. Install an already signed IPA (no re-signing, no Apple ID login)
6. Exit

Just type the number and press Enter. No parameters or long commands to remember.

Your login is saved. You normally only log in once; the menu warns you before repeating a login, since that can add extra **MacBook Pro** entries to your Apple ID device list. To sign, sign-only or install an already signed IPA later, choose `3`, `4` or `5` directly.

For advanced/scripted use, the subcommands (`auth`, `device`, `account`, `sideload`, `sign`, `install`) are still available. `sign` and `sideload` accept multiple `.ipa` paths for batch jobs; a failed file does not stop the rest.

Check the version:

```sh
./bin/aurora --version
# aurora 1.0.0
```

## Developer page (GUI only)

The desktop GUI has a hidden **Developer** page with simulation / test buttons.

It includes a “Simulate verification failure” button for testing the refresh icon on the Apple ID card without actually disconnecting the network.

1. Open **Settings** (the gear icon).
2. At the very bottom, click the **current version number** (当前版本) **10 times**.
3. Enter the password:

   ```
   auroradeveloppermode
   ```

4. The Developer page opens. Use **Turn off developer mode** (关闭开发者模式) at the bottom of the list to lock it again.

Clicking the dimmed area outside the Settings panel now closes Settings.

This password is only a guard against accidental clicks — it is **not** a security feature. Aurora is open source, and the password is public.

## After 7 days

Apps signed with a free Apple ID expire after **7 days**. You will know when the app stops opening.

To re-sign in the GUI:

1. Connect the device and open Aurora.
2. Pick the same `.ipa` and click Sign & Install; use Sign only if you just want the signed file.
3. If the session has expired, sign in again.
4. Install over the old app; do not delete it.

In the CLI:

1. Go back into the Aurora folder in Terminal and run `./bin/aurora`.
2. If the session has expired, type `1` to log in again.
3. Type `3`, then drag the same `.ipa` into the Terminal window and press Enter.

**Do not delete the app** — installing the new signed copy over the old one keeps your data.

## Troubleshooting

### `Developer error 1100: Your session has expired`

Run `./bin/aurora` and choose `1` to log in again; then choose `3` and enter the same `.ipa` path.
The menu uses `mac-ani.jkcoxson.com` for both login and signing automatically — there is no server flag to type.

### `Auth error -20970` / `deadline has elapsed` / `Anisette error`

- Check your internet connection.
- Make sure the anisette server is reachable. The menu uses
  `mac-ani.jkcoxson.com` automatically.
- Update to the latest Aurora release / re-download the repository.
- If it still fails, open an issue with the full error message.

## Building from source (optional)

### GUI app

Requires Xcode Command Line Tools with the macOS 26 SDK. The app still runs on macOS 14+, but the Liquid Glass APIs need SDK 26 to compile. The GUI source is `GUI/AuroraApp.swift`; `GUI/Resources/` contains the `Info.plist` and icons needed to assemble the app.

```sh
SDK="${SDK:-$(xcrun --show-sdk-path)}"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  -sdk "$SDK" -module-cache-path .modulecache \
  GUI/AuroraApp.swift -o Aurora \
  -framework SwiftUI -framework AppKit -framework UniformTypeIdentifiers -framework Security
```

Then assemble and sign the app bundle:

```sh
mkdir -p Aurora.app/Contents/MacOS Aurora.app/Contents/Resources
cp Aurora Aurora.app/Contents/MacOS/Aurora
cp GUI/Resources/Info.plist Aurora.app/Contents/Info.plist
cp GUI/Resources/AppIcon.icns GUI/Resources/github-mark.png Aurora.app/Contents/Resources/
cp bin/aurora Aurora.app/Contents/Resources/aurora
codesign --force --deep --sign - Aurora.app
```

This was verified with the macOS 26.5 SDK. If a beta SDK on your Mac lacks the SwiftUI macro plugin, set `SDK=/path/to/another.sdk` before running the command.

### Command line

Requirements: Rust and Apple's Command Line Tools (`xcode-select --install`).

```sh
cd examples/cli
cargo build --release
# output: target/release/aurora
```

## Releasing an update (maintainer notes)

A release has three kinds of assets:

- **`Aurora-1.0.2.dmg`** — manual download for installing by dragging Aurora into Applications
- **`Aurora.zip` + `Aurora.zip.sig`** — used by the in-app Update button (optional on the first release, required from the next version onward)
- **`Aurora-CLI-1.0.0-macos-arm64.tar.gz`** — standalone CLI for Apple Silicon Macs

The GUI’s **Check for updates** (检查更新) button asks GitHub for the latest release:

- `https://api.github.com/repos/Mac-dao/Aurora/releases/latest`

It compares the release’s `tag_name` (for example `v1.0.2`) with the app’s
`CFBundleShortVersionString`.

The GUI also checks once on every launch. If a newer release exists, it shows a dialog with
three buttons: **Update now** (立即更新), **Remind Me Later** (稍后更新) and **Skip This Version** (忽略更新).
“Remind Me Later” asks again on the next launch. “Skip This Version” remembers that version
and only asks again when an even newer release appears. **Update** downloads the first `.zip`
asset from the release, replaces Aurora.app and restarts it. If there is no `.zip` asset it
opens the release page instead. Attach a zip containing `Aurora.app` to every release.

Update packages are signed with an **Ed25519** key. The public key lives in
`Aurora.app/Contents/Info.plist` as `SUPublicEDKey`; the private key must never be committed.

To publish a new version:

1. Bump `CFBundleShortVersionString` in `GUI/Resources/Info.plist` (for example `1.0.1` → `1.0.2`), then assemble the app bundle as described above.
2. Rebuild the app and zip it (`Aurora.app` at the top level).
3. Sign the zip:

   ```sh
   node scripts/sign_update.mjs Aurora.zip /path/to/aurora-ed25519-private.pem > Aurora.zip.sig
   ```

4. Create a **GitHub Release** with a matching tag such as `v1.0.2`; for later releases attach **`Aurora-1.0.2.dmg`, `Aurora.zip`, `Aurora.zip.sig` and `Aurora-CLI-1.0.0-macos-arm64.tar.gz`**, then publish it (not a draft, not a pre-release). For the first release, `Aurora-1.0.dmg` and the CLI archive are enough; the zip/sig pair is optional.
5. Users get the update prompt on launch. If the `.sig` is missing or does not match,
   the app refuses to install the update.

If a release has no `.sig` asset, the Update button will not install it.

Do not add another `.zip` asset or a separate CLI-only Release. The updater picks the first `.zip` asset and uses `/releases/latest`, so both can break app updates. Keep the CLI archive as `.tar.gz` in the same Release.

## License and credits

Aurora is based on [nab138/isideload](https://github.com/nab138/isideload), licensed under the MIT License.
The original license and copyright notices are kept in this repository.
Modifications: see [MODIFICATIONS.md](https://github.com/Mac-dao/Aurora/blob/main/MODIFICATIONS.md).
Aurora was written by DSH (DeepSeek Harness) and reviewed by ChatGPT.
