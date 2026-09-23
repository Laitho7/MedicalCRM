#!/usr/bin/env bash
set -Eeuo pipefail

# Keep this in sync with the verified production SDK and pubspec constraints.
readonly FLUTTER_VERSION="3.44.4"
readonly FLUTTER_DIR="${PWD}/.render/flutter-${FLUTTER_VERSION}"
readonly FLUTTER_ARCHIVE="/tmp/flutter-${FLUTTER_VERSION}-linux-x64.tar.xz"
readonly FLUTTER_URL="https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz"
readonly FLUTTER_BIN="${FLUTTER_DIR}/bin/flutter"
readonly DART_BIN="${FLUTTER_DIR}/bin/dart"

required_vars=(API_BASE_URL ENABLE_FIREBASE_PUSH)

if [[ "${ENABLE_FIREBASE_PUSH}" == "true" ]]; then
  required_vars+=(
    FIREBASE_WEB_API_KEY
    FIREBASE_WEB_APP_ID
    FIREBASE_WEB_MESSAGING_SENDER_ID
    FIREBASE_WEB_PROJECT_ID
    FIREBASE_WEB_AUTH_DOMAIN
    FIREBASE_WEB_STORAGE_BUCKET
    FIREBASE_WEB_VAPID_KEY
    FIREBASE_WEB_SDK_VERSION
  )
fi

for name in "${required_vars[@]}"; do
  if [[ -z "${!name:-}" ]]; then
    echo "Missing required Render build environment variable: ${name}" >&2
    exit 64
  fi
done

if [[ ! -x "${FLUTTER_BIN}" ]]; then
  rm -rf "${FLUTTER_DIR}"
  mkdir -p "${FLUTTER_DIR}"
  curl --fail --silent --show-error --location "${FLUTTER_URL}" --output "${FLUTTER_ARCHIVE}"
  tar -xJf "${FLUTTER_ARCHIVE}" -C "${FLUTTER_DIR}" --strip-components=1
fi

export PATH="${FLUTTER_DIR}/bin:${FLUTTER_DIR}/bin/cache/dart-sdk/bin:${PATH}"
"${FLUTTER_BIN}" --version
"${FLUTTER_BIN}" pub get

build_args=(
  --dart-define="API_BASE_URL=${API_BASE_URL}"
  --dart-define="ENABLE_FIREBASE_PUSH=${ENABLE_FIREBASE_PUSH}"
)

if [[ "${ENABLE_FIREBASE_PUSH}" == "true" ]]; then
  build_args+=(
    --dart-define="FIREBASE_WEB_API_KEY=${FIREBASE_WEB_API_KEY}"
    --dart-define="FIREBASE_WEB_APP_ID=${FIREBASE_WEB_APP_ID}"
    --dart-define="FIREBASE_WEB_MESSAGING_SENDER_ID=${FIREBASE_WEB_MESSAGING_SENDER_ID}"
    --dart-define="FIREBASE_WEB_PROJECT_ID=${FIREBASE_WEB_PROJECT_ID}"
    --dart-define="FIREBASE_WEB_AUTH_DOMAIN=${FIREBASE_WEB_AUTH_DOMAIN}"
    --dart-define="FIREBASE_WEB_STORAGE_BUCKET=${FIREBASE_WEB_STORAGE_BUCKET}"
    --dart-define="FIREBASE_WEB_MEASUREMENT_ID=${FIREBASE_WEB_MEASUREMENT_ID:-}"
    --dart-define="FIREBASE_WEB_VAPID_KEY=${FIREBASE_WEB_VAPID_KEY}"
  )
fi

"${FLUTTER_BIN}" build web --release "${build_args[@]}"

if [[ "${ENABLE_FIREBASE_PUSH}" == "true" ]]; then
  "${DART_BIN}" run tool/generate_web_push_worker.dart
  test -s build/web/firebase-messaging-sw.js
fi
