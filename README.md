| Android | iOS / iPadOS |
| :---: | :---: |
| ![WITCH ON THE HOLY NIGHT on phones, tablets and foldables](assets/various.png) | ![WITCH ON THE HOLY NIGHT running on iOS and iPadOS](assets/ios.png) |

# WITCH ON THE HOLY NIGHT — Unofficial Android and iOS Ports

English · [한국어](README.ko.md) · [日本語](README.ja.md)

Play your Steam copy on Android phones, tablets and foldables, or on iPhone and iPad. The native apps share one C++ runtime. **Download the game directly from Steam on your device and play offline after installation.**

The repository, APK and IPA contain no playable game data, dialogue, audio, video or original executables. Game data is downloaded directly through the Steam account of a user who has legitimately purchased the game.

**[Download the latest APK](https://github.com/david419kr/mahoyo-steam-android-port/releases/latest/download/mahoyo-unofficial.apk)** · **[Download the latest IPA](https://github.com/david419kr/mahoyo-steam-android-port/releases/latest/download/Mahoyo.ipa)**

[Build the APK or IPA](BUILDING.md)

## What you need

- A Steam account that owns **WITCH ON THE HOLY NIGHT**.
- **Android** · A 64-bit ARM Android device running Android 9 or later, with OpenGL ES 3.0.
- **iOS / iPadOS** · An iPhone or iPad running iOS or iPadOS 17 or later. The installer supports Steam version 1.2.
- Internet access for sign-in and installation, and about **20 GB of free space** for a direct Steam installation. The app shows the required space.

### Tested performance

- **Android** · Runs smoothly at 60 FPS on a Snapdragon 7 Gen 1 device with 8 GB of RAM.
- **Android** · Also confirmed to run on a Dimensity 720 device with 2.5 GB of RAM, but significant frame drops occur on hardware at this level.
- **iOS / iPadOS** · The iOS port has been tested on an iPad Pro and in the iDroid iPhone emulator.

These are observations from tested devices, not minimum requirements. Performance may vary by device and scene.

## Install from Steam

### Android

1. Install the APK on your Android device. Allow installation from the app you opened it with if Android asks.
2. Open the app and sign in to Steam using **Sign in with QR**, or your account name and password with Steam Guard approval.
3. After ownership verification, choose **Download from Steam**.
4. Wait for downloading and game-data preparation to finish.
5. Tap **Play**.

Once installed, the game works **fully offline**, with no periodic Steam sign-in. If a download is interrupted, sign in again and choose **Download from Steam** to resume.

#### Using Steam Mobile on the same Android phone?

You can display the login QR on another screen:

1. Tap **Show QR on another device** and open the displayed address in a browser on a PC, tablet or another phone.
2. Keep both devices on the same local network: the same Wi-Fi, or a wired connection to the same router.
3. On your phone, tap **Open Steam authenticator**, scan the QR on the other screen and approve the sign-in.

The QR refreshes automatically. The **?** button next to QR sharing explains the steps in the app.

### iOS / iPadOS

Download the unsigned IPA above or [build it from source](BUILDING.md#ios-and-ipados). Sign it for your device before installing it.

1. Scan the login QR with Steam Guard on another device, or use your account name and password.
2. Choose **Enable sync** to save a Steam Cloud token in Keychain after ownership verification, or **Not now** to sign in just for installation.
3. Tap **Install from Steam** and keep the app in the foreground. To resume an interrupted download, sign in and tap install again.
4. The title screen opens automatically after file verification and data preparation. Subsequent launches work offline.

## Official Korean support

Steam version 1.2 adds **official Korean** alongside Japanese, English, Simplified Chinese and Traditional Chinese. Both apps default to the device language. Choose another language in Settings.

**Android** · If you already have version 1.1 installed, choose **Update game data** at launch and sign in to Steam. You can also update later under **Settings → Game → Game data and installation**. Your saves and unlocks carry over.

## Controls

| Gesture | Action |
| --- | --- |
| Tap | Advance text |
| Two-finger tap | Show or hide the menu |
| Swipe down | History |
| Swipe up | Settings |
| Swipe right | Save |
| Swipe left | Load |
| Hold for one second | Skip until you release |
| Pinch with two fingers | Adjust text size and margins |
| Drag the split dialogue handle | Resize the dialogue panel |

Swipe in the opposite direction to close a menu. If dialogue or a menu can scroll, reach the scroll edge before swiping farther. You can reverse a menu-opening swipe to cancel it.

In **Settings → Display**, choose the original 16:9 view (fit the complete image) or an adaptive layout (fill and crop), and full-screen or bottom-panel dialogue. **Automatic** dialogue layout adapts to the available screen space. Text size and margins are adjustable.

In History, use the rewind button and confirm to return to that dialogue scene. History stored in existing saves is supported too. Save files are not overwritten. Restoration may take a moment; if the destination cannot be verified, your current progress is kept.

On iOS, tap the play button beside a voiced line in History to replay it. From the title screen, open the Archive to browse chapters or the Gallery to zoom in on unlocked images.

<details>
<summary><strong>iOS / iPadOS · External Keyboard Shortcuts</strong></summary>

| Key | Action |
| --- | --- |
| `Z`, `Enter`, Numpad `Enter`, `Space` | Advance dialogue / confirm selection |
| `↓` | Advance dialogue |
| `Esc`, `M`, `↑` | Toggle menu bar |
| `X` | Restore hidden dialogue, cancel skip/auto, or toggle menu bar |
| `Backspace`, `Delete` | Hide / restore dialogue box |
| `R`, `←` | Open history |
| `A`, `→` | Toggle auto-advance |
| `F` | Toggle skip |
| Left/Right `Control` or `.` (`>`) | Fast-forward while held |
| `Shift` alone or `,` (`<`) | Rewind to previous line (opens history if unavailable) |
| `S`, `L`, `C`, `P` | Save, Load, Settings, Return to title |
| `F6`, `F7` | Quick save, Quick load (device-local; excluded from manual slots, ZIP, and Cloud) |
| `Option+Enter`, `Option+F4` | Toggle aspect mode, Quit from title screen |

In menus, navigate with arrow keys, confirm with `Enter`, go back with `Esc` or `X`, and scroll with `Page Up` / `Page Down`. `Command` shortcuts remain reserved for iOS/iPadOS.

</details>

## Steam Cloud save sync

With Steam version 1.2 you can continue supported saves across PC, Android, iPhone and iPad.

1. Enable sync during setup or in **Settings → Game → Steam Cloud** on Android and **Settings → Steam Cloud** on iOS. Use the Steam account that owns the game.
2. The app syncs automatically at launch and when you save. To sync manually, tap **Sync saves** on the title, Save or Load screen.

Manual saves are arranged in six pages of 20. Use the page numbers or arrows at the bottom to switch pages. Existing slot numbers are preserved.

Sync covers supported dialogue checkpoints in manual slots 1–120 and shared unlocks. If both devices changed the same slot, the app keeps both saves when a free slot is available. Deletions stay local. Scene effects and dialogue history may differ between devices.

Offline play remains available. Android encrypts the sync token on the device and iOS stores it in Keychain. Turning off Steam Cloud removes the token.

## Updates and save backups

Saves are kept on this device. Uninstalling the app or clearing its storage removes its installed data and saves.

### Android

Update checks are enabled by default and run once at launch. Offline checks are silently skipped. You can skip one version or turn notifications off, and use **Settings → Game** to check manually or reset those preferences. Updates come from GitHub releases; the app verifies the APK package and signing certificate before opening Android’s installation confirmation.

Use **Export ZIP** and **Import ZIP** in the Save/Load header to back up manual slots, thumbnails and shared progress. Import uses empty slots first and shows the exact slots to be overwritten if there is not enough room. Image, clear and achievement unlocks are merged; existing settings and navigation state are preserved. Export a ZIP before uninstalling or clearing app storage. Hold an occupied slot to delete only that save and its thumbnail; two irreversible-deletion confirmations are required. Shared progress is kept.

### iOS / iPadOS

Sign each new IPA for the same app and install it over the existing copy with the same bundle ID. Deleting the old app first removes its data.

Back up manual saves and shared progress with **Export ZIP** on the Save/Load screen. Choose **Import ZIP** to restore them. The local quick save is excluded.

This unofficial project is independent of TYPE-MOON, Aniplex and Valve.

## License

Original project source code is [MIT licensed](LICENSE). [Third-party components](THIRD_PARTY_NOTICES.md) retain their own licenses. Game content, translations and the demonstration images are not covered by the project license.
