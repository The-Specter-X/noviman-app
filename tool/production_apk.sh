#!/usr/bin/env bash
# Run on a trusted release machine. Never generate a key during a build.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${NOVIMAN_KEYSTORE:?Specify an existing production keystore}"
: "${NOVIMAN_STORE_PASSWORD:?Missing store password}"
: "${NOVIMAN_KEY_ALIAS:?Missing key alias}"
: "${NOVIMAN_KEY_PASSWORD:?Missing key password}"
: "${NOVIMAN_CERT_SHA256:?Specify the pinned certificate fingerprint}"
[[ -f "$NOVIMAN_KEYSTORE" && "$NOVIMAN_KEYSTORE" == /* ]] || { echo "Use an absolute keystore path" >&2; exit 1; }
[[ "${NOVIMAN_PHONE_PREVIEW:-false}" == false ]] || { echo "Unset preview mode" >&2; exit 1; }
expected=$(printf '%s' "$NOVIMAN_CERT_SHA256" | tr -d ':' | tr '[:upper:]' '[:lower:]')
[[ $expected =~ ^[0-9a-f]{64}$ ]] || { echo "Invalid certificate fingerprint" >&2; exit 1; }
command -v apksigner >/dev/null
command -v aapt >/dev/null
flutter pub get --enforce-lockfile
flutter build apk --no-pub --release --dart-define=NOVIMAN_ORIGIN=https://medisonjan.ir
apk=build/app/outputs/flutter-apk/app-release.apk
info=$(aapt dump badging "$apk")
grep -q "^package: name='ir.noviman.reader'" <<<"$info" || { echo "Unexpected package" >&2; exit 1; }
if grep -q '^application-debuggable' <<<"$info"; then echo "Debug package" >&2; exit 1; fi
cert=$(apksigner verify --min-sdk-version 24 --print-certs "$apk")
actual=$(awk '/^Signer #[0-9]+ certificate SHA-256 digest:/ { print tolower($NF) }' <<<"$cert")
[[ "$actual" == "$expected" ]] || { echo "Production signer mismatch" >&2; exit 1; }
sha256sum "$apk"
