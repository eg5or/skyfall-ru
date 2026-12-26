#!/usr/bin/env bash
# Skyfall RU, arm64. Fetch data only. Do not execute package installers or setup.py.
# scripts/fetch_runtime.sh [--speech-only]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/config/app.env"
runtime="$root/build/runtime"
lock="$root/config/runtime.lock"
[[ -s "$lock" ]] || { echo "Missing config/runtime.lock" >&2; exit 1; }
speech_only=0
case "${1:-}" in
  --speech-only) speech_only=1 ;;
  "") ;;
  *) echo "usage: scripts/fetch_runtime.sh [--speech-only]" >&2; exit 2 ;;
esac
mkdir -p "$runtime/lib"
tmp="$(mktemp -d "$runtime/staging.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

checked() {
    local expected="$1" file="$2"
    [[ -n "$expected" && -f "$file" && ! -L "$file" ]] || return 1
    [[ "$(shasum -a 256 "$file" | awk '{print $1}')" == "$expected" ]]
}
pin() {
    grep "^$1=" "$lock" | cut -d= -f2
}
fetch() {
    echo "Downloading $(basename "$2")"
    curl -q --proto '=https' -fLsS --retry 2 -o "$2" -- "$1"
}
install_checked() {
    local name="$1" hash="$2"
    if ! checked "$hash" "$tmp/$name"; then
        echo "Unverified library: $name" >&2
        exit 1
    fi
    chmod 755 "$tmp/$name"
    mv "$tmp/$name" "$runtime/lib/$name"
}

sherpa=libsherpa-onnx-c-api.dylib
onnx=libonnxruntime.dylib
if ! checked "$(pin LIBSHERPA_SHA256)" "$runtime/lib/$sherpa" ||
   ! checked "$(pin LIBONNXRUNTIME_SHA256)" "$runtime/lib/$onnx"; then
    base="sherpa-onnx-v${SHERPA_ONNX_VERSION}-osx-arm64-shared"
    fetch "https://github.com/PycKamil/skyfall-models/releases/download/speech-1/$base.tar.bz2" "$tmp/sherpa.tar.bz2"
    archive_hash="$(awk '$1=="id:" {take=($2=="sherpa-onnx-runtime")} take && $1=="sha256:" {print $2}' "$root/config/models.lock")"
    checked "$archive_hash" "$tmp/sherpa.tar.bz2" || { echo 'sherpa archive mismatch' >&2; exit 1; }
    tar -xOjf "$tmp/sherpa.tar.bz2" "$base/lib/$sherpa" > "$tmp/$sherpa"
    tar -xOjf "$tmp/sherpa.tar.bz2" "$base/lib/$onnx" > "$tmp/$onnx"
    install_checked "$sherpa" "$(pin LIBSHERPA_SHA256)"
    install_checked "$onnx" "$(pin LIBONNXRUNTIME_SHA256)"
fi
echo "Verified sherpa-onnx and ONNX Runtime"
if [[ $speech_only == 1 ]]; then exit 0; fi

lm=liblitert-lm.dylib
dispatch=libLiteRtDispatch_AppleCoreAI.dylib
if ! checked "$(pin LIBLITERT_LM_SHA256)" "$runtime/lib/$lm"; then
    wheel="litert_lm_api_nightly-${LITERT_LM_VERSION}-py3-none-macosx_12_0_arm64.whl"
    fetch "https://files.pythonhosted.org/packages/52/6d/2341e0fb16e79f9e7cd694ed283cd36585b295746e27b3a6275e50ee41cd/$wheel" "$tmp/litert.whl"
    checked 7f857609007c86bdaa64dbf00c51f046297a26746ef905ed0e8e3cde076ac575 "$tmp/litert.whl" ||
        { echo 'LiteRT wheel mismatch' >&2; exit 1; }
    unzip -p "$tmp/litert.whl" "litert_lm/$lm" > "$tmp/$lm"
    install_checked "$lm" "$(pin LIBLITERT_LM_SHA256)"
fi
if ! checked "$(pin DISPATCH_LIB_SHA256)" "$runtime/lib/$dispatch"; then
    # Same prebuilt archive as the Core AI SDK version in config/app.env.
    day="${COREAI_SDK_VERSION##*.dev}"
    fetch "https://storage.googleapis.com/litert/binaries/nightly/archive/litert_prebuilts_$day.zip" "$tmp/sdk.zip"
    unzip -p "$tmp/sdk.zip" "macos_arm64/$dispatch" > "$tmp/$dispatch"
    install_checked "$dispatch" "$(pin DISPATCH_LIB_SHA256)"
fi
echo "Verified LiteRT and Apple Core AI dispatch"
