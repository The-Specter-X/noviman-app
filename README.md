# نویمَن · Noviman for Android

A Persian, right-to-left Flutter reader for the [Noviman Laravel website](https://github.com/The-Specter-X/noviman). Browse releases, compare translation groups, read novels and segmented comics, bookmark titles, participate in discussions, and manage a reader account. The mobile API package lives in this repository and uses the website’s catalog, accounts, wallet and entitlements.

Each chapter opens online. An interrupted novel remains readable in full. An interrupted comic keeps the segments that have already arrived. Exiting, switching chapters or changing accounts releases the session. The wallet opens the system browser for an explicit purchase. Commerce defaults to disabled.

## Run the local website and mobile API

Place both checkouts next to one another, named `noviman` and `noviman-app`. Use PHP 8.4 and Composer on Debian 13 or LMDE with the PHP extensions listed in the website README. The adapter is a Composer path package in this repository. Laravel discovers its routes automatically. The following commands are for a local development checkout.

```sh
cd noviman
composer install
composer config repositories.noviman-mobile path ../noviman-app/server
composer require 'noviman/mobile-api:@dev'
php artisan vendor:publish --tag=sanctum-migrations
php scripts/setup.php --sqlite --demo
php artisan noviman:demo-comic  # optional, disposable local/test database
php artisan route:list --path=api/v1
php artisan serve --host=127.0.0.1 --port=8000
```

For an existing preview database, skip demo seeding and run `php artisan migrate` after installing the adapter. Publish Sanctum’s migration only if the project does not already have it. Keep domain and merchant settings empty.

## Run the Android client

Use Flutter **3.50.1** (Dart **3.14.0**), a full JDK 21, and the Android SDK. The Gradle and package lockfiles are checked in. Install Android platforms 35 and 36, build tools 35.0.0 and 36.0.0, platform tools, CMake 3.22.1 and NDK 28.2.13676358. Accept Android SDK licenses and confirm the toolchain with `flutter doctor -v`. Minimum device API is **24**. A Google account or Play Services is unnecessary.

For an Android Studio emulator, run the following in the app checkout. The debug default reaches the development machine at `10.0.2.2:8000`.

```sh
cd noviman-app
flutter pub get --enforce-lockfile
flutter run
```

For a phone over USB, enable USB debugging, authorize the computer on the phone, and start Laravel as above. Use the loopback preview build.

```sh
adb reverse tcp:8000 tcp:8000
flutter build apk --debug --dart-define=NOVIMAN_ORIGIN=http://127.0.0.1:8000
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Keep the USB connection and Laravel server running while testing. Reapply the forwarding after reconnecting. The debug app ID is `ir.noviman.reader.debug`. Release builds require an explicitly configured HTTPS origin. The origin is the website root without `/api/v1`.

## Try the reader

1. Search for **شهر آخرین ستاره‌ها**. Open a free translation of chapters 1–3.
2. Disconnect the network or stop Laravel. Finish reading the open chapter and try Next. The reader preserves the old chapter. Back exits and opening a chapter again requires the server.
3. Restart Laravel. Sign in using the seeded local account `reader` and password `Noviman-demo-2026!`. Open chapter 4 from **ماه‌نویس**. Other groups’ translations of chapter 4 show a lock.
4. Scroll forward, return to an earlier passage, exit and reopen. The current position and the furthest point are independent. Changing type size or rotating preserves the passage. Marking a chapter read is an explicit action.

## Checks

On Linux install `libsqlite3-dev` for the host SQLite migration test.

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
```

From the prepared website checkout, run `vendor/bin/phpunit ../noviman-app/server/tests`, `php artisan test`, and `php artisan view:cache`. These feature tests exercise the real website models with an isolated test database. With a seeded website listening locally, run the Dart client through real HTTP from the app root.

```sh
flutter test tool/live_reader_test.dart --dart-define=NOVIMAN_TEST_ORIGIN=http://127.0.0.1:8000
```

## API and storage

| Method and path under `/api/v1` | Result |
| --- | --- |
| GET `novels?q=…&page=1` | Published catalog summaries, cover IDs, genre labels and available chapter counts. |
| GET `novels/{id}/chapters?page=1` | Canonical chapter numbers with group-specific translation IDs, prices and account-scoped ownership flags. |
| GET `translations/{id}/content` | Authorized plain text, translation ID and revision. Locked access yields 403, unpublished content yields 404. |
| POST `session` | A username or email in `login` and a `password` issue one expiring Sanctum device token. |
| GET `account` | The authenticated reader's ID, username and current coin balance. |
| DELETE `session` | Revokes the current device token. Logout clears credentials locally even when offline. |

Both list endpoints return `data` and `more` and accept a positive page number. An invalid supplied token yields 401, including on guest-capable API routes. Tokens are attached only to the configured API and redirects are disabled. The app passes no token to public covers. A password change invalidates existing mobile credentials. Server-side token deletion takes effect on the next request.

The current resume point, furthest point and explicit completion are independent. Text anchors use a zero-based paragraph and a UTF-16 column, plus an absolute UTF-16 offset. Each LF starts a paragraph, including an empty one. Revised chapters restore by approximate fraction. Comics use the stable segment ID within the revision. Comic pages fit the viewport, so each saved page starts at its top. SQLite schema 4 migrates versions 1–3 in place. Login tokens use Android secure storage. The database stores reader metadata and a nonfinancial outbox. Progress sync can be turned off per server/account.

See the [mobile API and operations guide](server/API.md) for the rest of the API, media preparation, external checkout and test commands.

## Signed updates

Use a single protected release signing key, the same `ir.noviman.reader` application ID and a higher build number after the `+` in pubspec.yaml for every release. The Gradle release signing configuration reads `NOVIMAN_KEYSTORE` (absolute path), `NOVIMAN_STORE_PASSWORD`, `NOVIMAN_KEY_ALIAS` and `NOVIMAN_KEY_PASSWORD`. Supply them from the release environment. Then build with `flutter build apk --release --dart-define=NOVIMAN_ORIGIN=https://YOUR-DOMAIN`. Without the signing configuration the release artifact is unsigned. Keep the signing key backed up separately from the repository.

Install updates over the previous signed build. Uninstalling clears the device database. Debug builds from different machines may use different debug keys. For update testing use the same keystore and build type for both versions. Routine updates use Android's installer.

## Rollout and verification

Deploy and migrate the Laravel adapter first, then distribute the signed APK over the official HTTPS site. The old reader continues to use the original novel endpoints. For a bad mobile release, publish a corrected build with a higher version code and the same release key, retaining all migrations. An uninstall or differently signed replacement cannot preserve the installation. Keep upgrades optional unless a security or protocol change requires one.

The Android preview workflow builds the USB APK and uploads the **noviman-usb-preview** artifact. A separate job builds the previous release and the current source with the same test key, installs the former, marks a chapter complete, installs the update with `adb install -r`, and inspects the migrated database. It also checks a clean install at enlarged text size on API 24 and API 35. Open the run for the specific commit to see its results. APKs downloaded from different CI runs can have different debug certificates. For repeatable personal USB upgrades, build both versions on the same workstation and preserve its debug keystore.

The PHP workflow can check out the private website when the repository has a read-only `NOVIMAN_HOST_READ_TOKEN`. Without it, run both adapter suites in a local website checkout. A simulator pass exercises the hosted flow and ledger. Provider sandbox certification requires a publicly reachable test callback. The pinned website checkout had eight production dependency advisories in a local Composer audit. A disposable checkout updated to Laravel 13.43.0 and compatible Symfony patches passed the adapter and website suites with a clean production dependency audit. Apply and retest those host updates before public deployment.

Real-device battery, memory under sustained reading, and TalkBack usability require a handset.
