#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

ZIPFORMER_MODEL_DIR="app/src/main/assets/sherpa-onnx-zipformer-en-2023-04-01"
ASSETS_DIR="app/src/main/assets"
JNI_DIR="app/src/main/jniLibs/arm64-v8a"

ZIPFORMER_TARBALL_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-zipformer-en-2023-04-01.tar.bz2"
SILERO_VAD_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx"
SHERPA_ANDROID_TARBALL_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.12.23/sherpa-onnx-v1.12.23-android.tar.bz2"

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: Missing required command: $1" >&2
    exit 1
  fi
}

need_cmd curl
need_cmd tar
need_cmd mkdir
need_cmd cp
need_cmd rm
need_cmd mktemp
need_cmd find

mkdir -p "$ZIPFORMER_MODEL_DIR" "$ASSETS_DIR" "$JNI_DIR"

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

fetch() {
  local url="$1"
  local out="$2"
  if [[ -s "$out" ]]; then
    echo "OK : cached $(basename "$out")"
    return 0
  fi
  echo "GET : $url"
  curl -fL --retry 3 --retry-delay 2 --connect-timeout 10 -o "$out" "$url"
}

extract_zipformer() {
  local tarball="$1"
  local dest="$2"
  local required=(
    "encoder-epoch-99-avg-1.int8.onnx"
    "decoder-epoch-99-avg-1.int8.onnx"
    "joiner-epoch-99-avg-1.int8.onnx"
    "tokens.txt"
    "bpe.model"
  )

  local missing=0
  for f in "${required[@]}"; do
    if [[ ! -s "$dest/$f" ]]; then
      missing=1
      break
    fi
  done
  if [[ "$missing" -eq 0 ]]; then
    echo "OK : Zipformer model files already present"
    return 0
  fi

  echo "EXTR: zipformer model files"
  tar -xjf "$tarball" -C "$TMP_DIR"
  # Finde alle benötigten Dateien rekursiv
  for f in "${required[@]}"; do
    local found
    found="$(find "$TMP_DIR" -type f -name "$f" | head -n 1)"
    if [[ -z "$found" ]]; then
      echo "ERROR: $f not found in archive" >&2
      exit 1
    fi
    cp -f "$found" "$dest/$f"
  done
}

extract_android_jni() {
  local tarball="$1"
  local dest="$2"

  # Prüfe, ob die benötigten Libs schon da sind
  if [[ -s "$dest/libonnxruntime.so" ]] && \
     [[ -s "$dest/libsherpa-onnx-jni.so" ]]; then
    echo "OK : JNI libs already present"
    return 0
  fi

  echo "EXTR: android jni libs (auto-search)"
  tar -xjf "$tarball" -C "$TMP_DIR"

  local found=0
  while IFS= read -r -d '' sofile; do
    # Nur arm64-v8a-Libs nehmen
    if [[ "$sofile" == *"arm64-v8a"* ]]; then
      cp -f "$sofile" "$dest/"
      found=$((found + 1))
    fi
  done < <(find "$TMP_DIR" -type f -name "*.so" -print0)

  if [[ "$found" -eq 0 ]]; then
    echo "ERROR: No arm64-v8a .so files found in archive" >&2
    exit 1
  fi
  echo "OK : copied $found JNI libs"
}

# 1. Zipformer-Modell
ZIPFORMER_TARBALL="$TMP_DIR/zipformer.tar.bz2"
if [[ -s "$ZIPFORMER_MODEL_DIR/encoder-epoch-99-avg-1.int8.onnx" ]] && \
   [[ -s "$ZIPFORMER_MODEL_DIR/tokens.txt" ]]; then
  echo "OK : Zipformer model files already present"
else
  fetch "$ZIPFORMER_TARBALL_URL" "$ZIPFORMER_TARBALL"
  extract_zipformer "$ZIPFORMER_TARBALL" "$ZIPFORMER_MODEL_DIR"
fi

# 2. Silero VAD
if [[ -s "$ASSETS_DIR/silero_vad.onnx" ]]; then
  echo "OK : silero_vad.onnx already present"
else
  fetch "$SILERO_VAD_URL" "$ASSETS_DIR/silero_vad.onnx"
fi

# 3. Android JNI Libs
SHERPA_ANDROID_TARBALL="$TMP_DIR/sherpa-android.tar.bz2"
if [[ -s "$JNI_DIR/libonnxruntime.so" ]] && \
   [[ -s "$JNI_DIR/libsherpa-onnx-jni.so" ]]; then
  echo "OK : JNI libs already present"
else
  fetch "$SHERPA_ANDROID_TARBALL_URL" "$SHERPA_ANDROID_TARBALL"
  extract_android_jni "$SHERPA_ANDROID_TARBALL" "$JNI_DIR"
fi

# Abschlussprüfung
test -f "$JNI_DIR/libsherpa-onnx-jni.so"
test -f "$JNI_DIR/libonnxruntime.so"
test -f "$ZIPFORMER_MODEL_DIR/encoder-epoch-99-avg-1.int8.onnx"
test -f "$ZIPFORMER_MODEL_DIR/tokens.txt"
test -f "$ASSETS_DIR/silero_vad.onnx"
echo "OK : Alle Abhängigkeiten vorhanden."
