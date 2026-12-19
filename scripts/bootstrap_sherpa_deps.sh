#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

JNI_DEST="$ROOT_DIR/app/src/main/jniLibs/arm64-v8a"
ASSETS_DIR="$ROOT_DIR/app/src/main/assets"
MODEL_NAME="sherpa-onnx-zipformer-en-2023-04-01"
MODEL_DIR="$ASSETS_DIR/$MODEL_NAME"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$JNI_DEST" "$ASSETS_DIR"

SHERPA_VERSION="1.12.23"
ANDROID_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/v${SHERPA_VERSION}/sherpa-onnx-v${SHERPA_VERSION}-android.tar.bz2"
FALLBACK_ANDROID_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.12.7/sherpa-onnx-v1.12.7-android.tar.bz2"
MODEL_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/${MODEL_NAME}.tar.bz2"
VAD_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx"

download() {
  local url="$1"
  local out="$2"
  echo "DL: $url"
  curl -fL --retry 3 --retry-delay 2 -o "$out" "$url"
}

extract_jni_from_dir() {
  local src_dir="$1"
  local found=0

  # Falls AAR/JAR enthalten sind, diese entpacken
  while IFS= read -r -d '' archive; do
    unzip -o -q "$archive" -d "${archive}.extracted" || true
  done < <(find "$src_dir" -type f \( -name "*.aar" -o -name "*.jar" \) -print0)

  # Alle arm64-v8a .so suchen und kopieren
  while IFS= read -r -d '' sofile; do
    cp -f "$sofile" "$JNI_DEST/"
    found=$((found + 1))
  done < <(find "$src_dir" -type f -path "*arm64-v8a*" -name "*.so" -print0)

  if [ "$found" -eq 0 ]; then
    # Fallback: irgendeine .so suchen (falls kein arm64-v8a im Pfad steht)
    while IFS= read -r -d '' sofile; do
      cp -f "$sofile" "$JNI_DEST/"
      found=$((found + 1))
    done < <(find "$src_dir" -type f -name "*.so" -print0)
  fi

  echo "OK : copied $found JNI libs from $src_dir"
}

echo "=== 1. Android JNI Libs ==="
if [ -f "$JNI_DEST/libsherpa-onnx-jni.so" ] && [ -f "$JNI_DEST/libonnxruntime.so" ]; then
  echo "OK : JNI libs already present"
else
  mkdir -p "$TMP_DIR/android"
  if download "$ANDROID_URL" "$TMP_DIR/android.tar.bz2"; then
    tar -xjf "$TMP_DIR/android.tar.bz2" -C "$TMP_DIR/android"
    extract_jni_from_dir "$TMP_DIR/android"
  fi

  if [ ! -f "$JNI_DEST/libsherpa-onnx-jni.so" ] || [ ! -f "$JNI_DEST/libonnxruntime.so" ]; then
    echo "Fallback Android archive..."
    rm -rf "$TMP_DIR/android" "$TMP_DIR/android.tar.bz2"
    mkdir -p "$TMP_DIR/android"
    download "$FALLBACK_ANDROID_URL" "$TMP_DIR/android.tar.bz2"
    tar -xjf "$TMP_DIR/android.tar.bz2" -C "$TMP_DIR/android"
    extract_jni_from_dir "$TMP_DIR/android"
  fi

  if [ ! -f "$JNI_DEST/libsherpa-onnx-jni.so" ] || [ ! -f "$JNI_DEST/libonnxruntime.so" ]; then
    echo "ERROR: JNI libs fehlen weiterhin" >&2
    ls -la "$JNI_DEST" || true
    exit 1
  fi
fi

echo "=== 2. Zipformer STT Modell ==="
if [ -f "$MODEL_DIR/encoder-epoch-99-avg-1.int8.onnx" ] && [ -f "$MODEL_DIR/tokens.txt" ]; then
  echo "OK : STT model already present"
else
  download "$MODEL_URL" "$TMP_DIR/model.tar.bz2"
  tar -xjf "$TMP_DIR/model.tar.bz2" -C "$ASSETS_DIR"
fi

echo "=== 3. Silero VAD ==="
if [ -f "$ASSETS_DIR/silero_vad.onnx" ]; then
  echo "OK : silero_vad.onnx already present"
else
  download "$VAD_URL" "$ASSETS_DIR/silero_vad.onnx"
fi
# Kopie in den Modellordner, falls die App es dort sucht
cp -f "$ASSETS_DIR/silero_vad.onnx" "$MODEL_DIR/silero_vad.onnx" 2>/dev/null || true

echo "=== 4. Ergebnis prüfen ==="
ls -lh "$JNI_DEST"
ls -lh "$MODEL_DIR"
test -f "$JNI_DEST/libsherpa-onnx-jni.so"
test -f "$JNI_DEST/libonnxruntime.so"
test -f "$MODEL_DIR/encoder-epoch-99-avg-1.int8.onnx"
test -f "$MODEL_DIR/tokens.txt"
test -f "$ASSETS_DIR/silero_vad.onnx"
echo "OK : Alle Abhängigkeiten vorhanden."
