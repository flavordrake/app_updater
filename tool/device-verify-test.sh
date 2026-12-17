#!/usr/bin/env bash
# On-device proof of verifyApk/installApk: builds a throwaway host app
# (versionCode 2) and fixture APKs (newer, older, same, rotated key, other
# key, other package, garbage), then runs tool/device/verify_apk_test.dart on
# a device. Fixtures are release builds for android-x64 (the fleet emulator's
# ABI) signed with the debug key, like the host.
#
# Usage: tool/device-verify-test.sh <workdir>
#   Without EMU_ADB: builds into <workdir>, then re-runs itself under
#   $WITH_FLEET_EMULATOR (devloop's with-fleet-emulator.sh) so the lease is
#   held only for the device step. With EMU_ADB set: runs the device step.
# Env: FLUTTER (default flutter), APKSIGNER (default: newest in the SDK),
#   WITH_FLEET_EMULATOR (lease wrapper, required when EMU_ADB is unset),
#   HEAVY_JOB_LOCK_LIB (optional: a script defining acquire_heavy_lock and
#   release_heavy_lock, held around the fixture builds on a shared host).
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
flutter="${FLUTTER:-flutter}"
work="$(mkdir -p "${1:?usage: tool/device-verify-test.sh <workdir>}" && cd "$1" && pwd)"
host="$work/host"
other="$work/other"
fx="$host/assets/fixtures"
log() { printf '[device-verify] %s\n' "$*"; }

release_x64() { # <project dir> <build number> <dest>
  local out="$work/build-$(basename "$1")-$2.log"
  if ! (cd "$1" && "$flutter" build apk --release --target-platform android-x64 --build-number="$2" >"$out" 2>&1); then
    log "build failed: $out"
    exit 1
  fi
  cp "$1/build/app/outputs/flutter-apk/app-release.apk" "$3"
}

if [[ -z "${EMU_ADB:-}" ]]; then
  : "${WITH_FLEET_EMULATOR:?set WITH_FLEET_EMULATOR to the devloop with-fleet-emulator.sh, or EMU_ADB to a device}"
  rm -rf "$host" "$other"
  log "create host and other-package apps in $work"
  "$flutter" create --platforms=android --org dev.example --project-name=host "$host" >/dev/null
  "$flutter" create --platforms=android --org dev.example --project-name=other "$other" >/dev/null
  (cd "$host" && "$flutter" pub add "app_updater:{\"path\":\"$repo\"}" 'dev:integration_test:{"sdk":"flutter"}' >/dev/null)
  sed -i 's/^version: .*/version: 1.0.0+2/' "$host/pubspec.yaml"
  printf '  assets:\n    - assets/fixtures/\n' >>"$host/pubspec.yaml"
  mkdir -p "$fx" "$host/integration_test"
  cp "$repo/tool/device/verify_apk_test.dart" "$host/integration_test/"
  # The fixtures are bundled as assets, so build them into a staging dir first.
  stage="$work/fixtures"
  mkdir -p "$stage"
  if [[ -n "${HEAVY_JOB_LOCK_LIB:-}" ]]; then
    # shellcheck source=/dev/null
    source "$HEAVY_JOB_LOCK_LIB"
    acquire_heavy_lock "app_updater device-verify fixtures"
  fi
  log "build fixtures (release, android-x64)"
  release_x64 "$host" 3 "$stage/newer.apk"
  release_x64 "$host" 2 "$stage/same.apk"
  release_x64 "$host" 1 "$stage/older.apk"
  release_x64 "$other" 3 "$stage/otherpkg.apk"
  head -c 4096 /dev/urandom >"$stage/garbage.apk"

  sdk="$(sed -n 's/^sdk.dir=//p' "$host/android/local.properties")"
  apksigner="${APKSIGNER:-$(ls -d "$sdk"/build-tools/*/apksigner | sort -V | tail -1)}"
  debug=(--ks "$HOME/.android/debug.keystore" --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android)
  rm -f "$work/new.jks" "$work/lineage.bin"
  keytool -genkeypair -keystore "$work/new.jks" -storepass fixture -keypass fixture -alias new -keyalg RSA -keysize 2048 -validity 365 -dname CN=fixture >/dev/null 2>&1
  newkey=(--ks "$work/new.jks" --ks-pass pass:fixture --ks-key-alias new --key-pass pass:fixture)
  log "sign other-key and rotated fixtures with $apksigner"
  "$apksigner" sign "${newkey[@]}" --out "$stage/otherkey.apk" "$stage/newer.apk"
  "$apksigner" rotate --out "$work/lineage.bin" --old-signer "${debug[@]}" --new-signer "${newkey[@]}"
  "$apksigner" sign "${debug[@]}" --next-signer "${newkey[@]}" --lineage "$work/lineage.bin" --rotation-min-sdk-version 28 --out "$stage/rotated.apk" "$stage/newer.apk"
  if declare -F release_heavy_lock >/dev/null; then release_heavy_lock; fi
  rm -f "$stage"/*.idsig
  cp "$stage"/*.apk "$fx/"
  log "fixtures ready; taking the emulator lease"
  exec "$WITH_FLEET_EMULATOR" -- "$repo/tool/device-verify-test.sh" "$work"
fi

adb connect "$EMU_ADB" >/dev/null
adb -s "$EMU_ADB" wait-for-device
log "device $EMU_ADB sdk=$(adb -s "$EMU_ADB" shell getprop ro.build.version.sdk | tr -d '\r') abi=$(adb -s "$EMU_ADB" shell getprop ro.product.cpu.abi | tr -d '\r')"
if ! adb -s "$EMU_ADB" uninstall dev.example.host >/dev/null 2>&1; then log "host app was not installed before"; fi
cd "$host"
"$flutter" test integration_test/verify_apk_test.dart -d "$EMU_ADB" --reporter expanded 2>&1 | tee "$work/device.log"
