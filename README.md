# نویمَن · Noviman for Android

Noviman is a Flutter reader with a Persian interface for the [Noviman Go backend](https://github.com/The-Specter-X/noviman-go). Readers can browse novels and segmented comics, compare translations, keep bookmarks and reading progress, and participate in discussions. The website and app share the same accounts and translation entitlements. Readers can purchase translations with existing wallet coins. External wallet top-ups are disabled on the preview server.

## Accounts

Use 3–30 English letters, digits or underscores for a username. Passwords must contain 10–128 visible ASCII characters, including an uppercase letter, a lowercase letter, a digit and a symbol. The server enforces these rules. Readers can sign in with a username or email address. Changing the email requires the current password and takes effect immediately. Email ownership is unverified and email recovery is unavailable. Staff enroll a TOTP app on the website and use the website for every sign-in.

## Install on a phone

Open [Android releases](https://github.com/The-Specter-X/noviman-app/releases) on the phone, sign into GitHub with repository access, download the phone preview APK and tap it to install. Android may ask you to allow this download source to install apps. The phone preview uses Wi-Fi or mobile data to reach `https://medisonjan.ir` directly. The Go server serves the API under `/api/v1`. Guest browsing works as soon as the deployment exposes its public catalog. Sign into a reader account for account features.

The release-mode phone preview uses the package `ir.noviman.reader.preview`. Android can install it alongside the USB debug build (`ir.noviman.reader.debug`) and the production app (`ir.noviman.reader`). Android 7.0 (API 24) is the minimum supported version.

## Run a local Go server

From a checkout of [noviman-go](https://github.com/The-Specter-X/noviman-go), use the Go version in its `go.mod` and PostgreSQL 17, 18 or 19 with the pg_trgm extension available. For a disposable local preview, run these commands.

```sh
go build -trimpath -o noviman ./cmd/noviman
createdb noviman_preview
export NOVIMAN_DSN="postgresql:///noviman_preview?host=/var/run/postgresql"
./noviman migrate
./noviman seed-demo
./noviman demo-comic
./noviman serve
```

The default server listens on `127.0.0.1:8000`. The optional demo commands create sample data in a new local database. This preview requires a [fresh PostgreSQL database](https://github.com/The-Specter-X/noviman-go/blob/main/docs/postgresql.md). Keep the old test database separate. Previous accounts, purchases and device sessions do not transfer. Before reusing the same server address with a fresh database, clear the preview app’s storage on test devices to prevent old bookmarks or unsynced reading progress from being applied to reused account IDs. This deletes device-only data, including guest history. Ordinary app updates against the same database preserve local data.

## Develop the Android app

Use Flutter **3.50.1** (Dart **3.14.0**), JDK 21, Android platforms 35 and 36, build tools 35.0.0 and 36.0.0, CMake 3.22.1 and NDK 28.2.13676358. Run `flutter doctor -v` to check the toolchain. From this checkout the debug default connects an Android emulator to the development machine at `10.0.2.2:8000`.

```sh
flutter pub get --enforce-lockfile
flutter run
```

For a physical phone with USB debugging, run the Go server on the laptop and use the loopback preview.

```sh
adb reverse tcp:8000 tcp:8000
flutter run --dart-define=NOVIMAN_ORIGIN=http://127.0.0.1:8000
```

`NOVIMAN_ORIGIN` is a **build-time** setting. Supply the HTTPS origin alone, without `/api/v1`. Release builds default to `https://medisonjan.ir`. Device tokens go only to the configured origin. The HTTP client disables redirects and requests public covers separately from authenticated API requests.

## Appearance

Open **تنظیمات** and choose **پوستهٔ برنامه** to preview or switch themes without signing in. The selection is device-wide and survives a normal update. The original dark, light, navy and purple slots now use the redesigned palettes.

| Palette | Designed for |
| --- | --- |
| شبِ اطلس | Default dark ink, mint and gold |
| کاغذ و جوهر | Warm paper with terracotta accents |
| ساحل نیلی | Deep blue with ice-blue accents |
| ارغوان | Plum with rose and lavender |
| باغِ باران | Light sage and forest green |
| کسوف | Black with amber accents |

The [Android architecture review](docs/android-review.md) explains the reading, sync and storage boundaries, remaining risks and the next engineering priorities.

## Try the reader

1. On the local demo server, search for **شهر آخرین ستاره‌ها**. Open a free translation of chapters 1–3.
2. Disconnect after the chapter loads. Finish the open novel or read comic segments that have arrived. Opening another chapter requires a connection. Exiting the chapter, switching chapters or changing accounts clears the comic session.
3. Reconnect. On the local demo only, sign in as `reader` with `Noviman-demo-2026!`. Open chapter 4 from **ماه‌نویس**. The reader owns that translation and sees the other group's translation as locked.
4. Scroll forward, return to an earlier passage, leave and reopen. The current position and furthest point are independent. The translation shows a read indicator as soon as it opens, even if you immediately leave it.

## API, storage and tests

The [Go routes](https://github.com/The-Specter-X/noviman-go/blob/main/internal/noviman/routes.go) define the API. Catalog lists return `data` and `more`. A valid device token identifies a signed-in reader. The server checks the selected translation before returning content or private comic segments. Logout clears local credentials, and online logout also revokes the device token. Accounts can view prior purchases and their wallet in the preview.

SQLite stores per-origin, per-account bookmarks, reading anchors and pending nonfinancial sync operations. Schema version 8 migrates older installations in place. Opening an admitted translation marks just that translation as read. Continue reading restores the last opened translation and its position. Signed-in device changes sync automatically and retry after reconnection. Guest history stays on the device. Settings include ranked translation groups, six palettes, account inbox categories and optional one-tap next-chapter purchases. Purchases spend existing wallet coins and default to confirmation. Reading text and group posts keep their original language. Secure storage holds device tokens. Each chapter opens online. Text and temporarily downloaded comic segments are scoped to the reading session.

On Linux install `libsqlite3-dev` for the storage migration test. Run the last command against a disposable seeded Go server on loopback.

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
flutter test tool/live_reader_test.dart --dart-define=NOVIMAN_TEST_ORIGIN=http://127.0.0.1:8000
```

The Android workflow also checks an in-place upgrade and a fresh reinstall on API 24 and 35. The Go integration workflow starts an isolated PostgreSQL service and tests against the public Go repository. The local integration test needs only a running demo backend.

Signed-in readers can report series and individual comments. A report stays editable if submission fails. Staff sign-in and review tools are available on the website. Signed-in chapter responses include the current reading position.

## Private comic delivery

The API can return IP-bound, expiring [Parspack HTTPS links](https://github.com/The-Specter-X/noviman-go/blob/main/docs/parspack.md) for prepared panels. The app downloads those directly with a separate HTTP client that has no account token and follows no redirects. After an expired link or network change, the app requests one fresh batch from the API and checks the chapter revision and panel identities. The signing key and upload credentials stay off the phone. Chapters served from the Go server use its authenticated segment endpoint.

## Signed updates

Keep the same application ID, signing key and a higher integer after the `+` in `pubspec.yaml` for every in-place update. The phone preview and production identities are separate. To sign a build, set `NOVIMAN_KEYSTORE` to the absolute path of its keystore, and set `NOVIMAN_STORE_PASSWORD`, `NOVIMAN_KEY_ALIAS` and `NOVIMAN_KEY_PASSWORD` in the build environment. Set `NOVIMAN_PHONE_PREVIEW=true` for the phone preview package.

```sh
# Add aapt and apksigner from Android SDK build-tools to PATH.
# Set NOVIMAN_CERT_SHA256 to the production certificate digest from your records.
bash tool/production_apk.sh
```

Generate the production identity once on a trusted offline machine. Keep two encrypted backups in separate locations, record the certificate SHA-256 fingerprint and test a restore before first public release. Verify each APK with `apksigner verify --print-certs` against that fingerprint. Never commit signing material or give the preview job a production key. Install a newer signed APK over the existing installation to preserve the local database. Uninstalling removes local app data.
