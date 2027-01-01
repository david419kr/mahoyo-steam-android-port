# Building the mobile apps

Run the PowerShell commands from the repository root. Choose [Android](#android) or [iOS and iPadOS](#ios-and-ipados). You can build either app independently. Neither build needs a game installation.

| Source | Used by |
| --- | --- |
| [runtime/](runtime/) | C++17 VM, rendering commands, image codecs, saves and Steam checkpoint conversion. Android links it through CMake and iOS through the `MahoyoRuntime` target in [Package.swift](Package.swift). |
| [data/](data/) | Both apps read the same UI translations, Steam 1.2 source profile and launcher artwork. Android also supports older installations. |
| [android/](android/) | Android UI, OpenGL ES, JNI, JavaSteam and the APK updater |
| [ios/](ios/) | Swift/UIKit, Metal, native media and installation code, and the Rust Steam client |

Edit shared sources once. Run both builds after changing the runtime or shared resources. Keep game files, signing credentials and test data out of Git.

Set both apps' release version and build number in [version.json](version.json). The three-part `version` sets Android `versionName` and iOS `CFBundleShortVersionString`. Increase the integer `build` for each release. It sets Android `versionCode` and iOS `CFBundleVersion`.

## Android

### Tools

The Windows build scripts require:

- Python **3.12 x64** or newer, with `venv` and `pip`.
- JDK **21**; set `JAVA_HOME` (Android Studio's JBR works). The Android app targets Java 17 bytecode; the pinned JavaSteam source build needs JDK 21.
- Gradle **8.14** on PATH, or pass its `gradle.bat` path with `-Gradle`.
- Android SDK platform **35**, build-tools **36.0.0**, NDK **29.0.13113456**, and SDK CMake **3.22.1**.

### Setup

Adjust the example paths to match your installation.

```powershell
.\scripts\setup.ps1 -Python python
```

Setup creates `.venv/` and `.deps/`; neither is committed.

### Build

```powershell
$env:JAVA_HOME = 'C:\Program Files\Android\Android Studio\jbr'
.\scripts\build-android.ps1 `
  -SdkRoot 'C:\Android\Sdk' `
  -Gradle 'C:\Tools\gradle-8.14\bin\gradle.bat'
```

The script checks out JavaSteam at the commit in `dependencies/steam.json`, applies the checksum-verified Android download patches recorded there, then builds it as a source dependency. The patches bound pending chunks, use platform AES/Adler32, and enable the bundled native LZMA decoder while retaining chunk integrity checks. Setup verifies both patched files and rejects unrelated local edits. The public-domain decoder sources and their upstream hashes are tracked in `dependencies/lzma/`. A fresh clone needs Git and network access for dependency setup. No game installation or private development directory is needed to build the APK.

The APK contains the project's custom icon and interface, not original game artwork, text, palettes or extracted engine tables. After an authenticated Steam download, the application reads those resources from the user's installed game files. Data-only metadata interpretation runs in a bounded reader; it never loads or executes the Windows game. The build verifies an explicit APK asset allowlist to catch accidental bundling.

The public build and synthetic checks do not require Unicorn, Capstone, pefile, Steamless, or a game installation. Python dependencies are limited to Pillow and NumPy for the image/codec checks. Third-party license texts and notices are copied into the APK; `stageLicenseAssets` checks the resolved runtime and desugaring dependencies against `licenses/runtime-components.json`. Update that inventory and the applicable notices when changing dependency versions. Preserve the desugared Java library source access described in `licenses/DESUGAR_SOURCE.md` when distributing an APK.

Outputs:

- `android/app/build/outputs/apk/release/app-release.apk` — unified `org.mahoyo.port.unofficial` application

The script runs installer unit tests and verifies signatures, 16 KiB ZIP alignment, release flags, and package identity. It does not install an APK or interact with a device. The separate `src/androidTest` instrumentation is not included in the release APK.

### Signing

By default, a local key is created at `.local/signing/port-release.jks`. Its default local-build password is `local-port`; this is a convenience key, not a published release credential. For controlled release signing, pass `-SigningKey` or set `WOH_KEYSTORE`, `WOH_STORE_PASSWORD`, and `WOH_KEY_PASSWORD`; the alias is `woh-port`.

Keep the same signing key for updates. An APK signed with a different key cannot update an existing installation of the same package.

### APK updates

[ReleaseUpdate.java](android/app/src/main/java/org/mahoyo/port/ReleaseUpdate.java) queries GitHub repository ID `1428005540` and reads the current repository name from the returned release page. Keep the latest stable GitHub release on a three-part Android version tag such as `v0.7.1` and attach `mahoyo-unofficial.apk`. An IPA can accompany it. Publishing an IPA-only release as latest would leave Android without an update asset. Older APKs still expect the original repository name.

## iOS and iPadOS

The Windows build uses PowerShell 7, Swift 6.4.4, xcross 2.4.2 with the iPhoneOS 27.2 SDK, LLVM/LLD 23.1.7, stable Rust with Cargo, Python 3.12 and ImageMagick (`magick`). The deployment target is iOS 17. The script expects LLVM in `%LOCALAPPDATA%\Programs\LLVM\bin` and the xcross Darwin SDK bundle in `%APPDATA%\xcross\swift-sdks`. Check the Swift environment first.

```powershell
xcross swift doctor
rustup target add aarch64-apple-ios
pwsh -NoProfile -File .\ios\Tools\build.ps1
```

The script builds the locked Rust library, compiles the shared runtime and iOS app with SwiftPM, then adds the shader source, installation rules, common resources, icons and license texts. It checks the archive, bundle ID and arm64 iPhoneOS executable.

Use **`ios/build/Mahoyo.ipa`** for signing. The IPA in `build/xcross-ios/` is an intermediate without the packaged resources. The final IPA is unsigned. Sign it for the target device and preserve the existing app identity (`org.mahoyo.port.unofficial.ios`) when updating. [iOS verification notes](ios/STATUS.md) record earlier device tests.

## Host checks

### Shared runtime and Android

No game files or Android device are required for the synthetic tests:

```powershell
.\.venv\Scripts\python.exe -B -m unittest discover -s tests -p 'test_*.py'
cmake -S . -B build/host -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=clang++
cmake --build build/host
ctest --test-dir build/host --output-on-failure
.\scripts\check-android.ps1
```

The Java checks need `JAVA_HOME`; the slot check also needs `clang++` on PATH. Host checks validate logic and file formats; they do not replace a device rendering/audio test.

### iOS

Run the Rust unit tests without contacting Steam. To exercise the Swift checks, compile each source with its matching check under `ios/Tools/`. For example, run the following after the iOS build with the Swift Windows SDK configured.

```powershell
cargo test --manifest-path ios/Steam/Cargo.toml --lib --locked
swiftc ios/Sources/Mahoyo/SceneTiles.swift ios/Tools/SceneTileChecks.swift -o ios/build/SceneTileChecks.exe
.\ios\build\SceneTileChecks.exe
```

The other pairs are `ReaderPull`, `Viewport`, `CloudPlan` and `GameFont` with `FontChecks`. The font check takes the path to a prepared engine directory.

For the optional runtime and media checks, use LLVM-MinGW and absolute paths to your own prepared engine directory and Steam installation.

```powershell
pwsh -NoProfile -File .\ios\Tools\host-check.ps1 -Engine 'D:\Game\engine' -Steam 'D:\SteamLibrary\steamapps\common\WITCH ON THE HOLY NIGHT'
```

[check_cloud.py](ios/Tools/check_cloud.py) compares local PC and mobile save fixtures against the iOS converters. [ComparePort.java](ios/Tools/ComparePort.java) can also check the decoded bytes with the Android implementation. These checks use local files only.
