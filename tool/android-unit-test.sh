#!/usr/bin/env bash
# Runs the plugin's JVM unit tests (android/src/test). A Flutter plugin has no
# Gradle project of its own, so a throwaway host app that depends on this
# checkout by path supplies one; nothing is written inside the repo.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
flutter="${FLUTTER:-flutter}"
host="$(mktemp -d)"
trap 'rm -rf "$host"' EXIT

"$flutter" create --platforms=android --project-name=host "$host" >/dev/null
cd "$host"
"$flutter" pub add "app_updater:{\"path\":\"$repo\"}" >/dev/null
# Writes local.properties and the Gradle wrapper without building an APK.
"$flutter" build apk --debug --config-only >/dev/null
cd android
./gradlew --console=plain :app_updater:testDebugUnitTest
