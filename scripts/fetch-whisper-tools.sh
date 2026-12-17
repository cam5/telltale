#!/bin/sh
# Puts whisper-cli and the Silero VAD file into $1, for Telltale.app's Resources (TEL-23).
# whisper-cli is built from a pinned whisper.cpp tag (MIT), statically, with the Metal shaders embedded, so it is one file.
# The VAD file is the ggml conversion of Silero VAD v5.1.2 (MIT) from ggml-org/whisper-vad at a pinned commit, checked
# against the SHA-256 Hugging Face publishes for it. Both are cached under $2 (default: the build folder) between builds.
# This runs when the app is built, never when it runs.
set -eu
OUT="$1"; CACHE="${2:-${TELLTALE_BUILD:-$HOME/Library/Caches/telltale/build}/whisper-tools}"
TAG=v1.9.6; COMMIT=96ec4d9823e9d0211944172da35f9f29134af990
VAD_COMMIT=9ffd54a1e1ee413ddf265af9913beaf518d1639b; VAD=ggml-silero-v5.1.2.bin
VAD_SHA=29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf
mkdir -p "$OUT" "$CACHE"

if [ ! -x "$CACHE/whisper-cli" ]; then
  rm -rf "$CACHE/src"
  git clone --quiet --depth 1 --branch "$TAG" https://github.com/ggml-org/whisper.cpp.git "$CACHE/src"
  [ "$(git -C "$CACHE/src" rev-parse HEAD)" = "$COMMIT" ] || { echo "whisper.cpp $TAG is not commit $COMMIT" >&2; exit 1; }
  cmake -S "$CACHE/src" -B "$CACHE/src/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_METAL_EMBED_LIBRARY=ON \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_BUILD_EXAMPLES=ON -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 >/dev/null
  cmake --build "$CACHE/src/build" --target whisper-cli -j 4 >/dev/null
  cp "$CACHE/src/build/bin/whisper-cli" "$CACHE/whisper-cli"
fi
if [ ! -f "$CACHE/$VAD" ] || [ "$(shasum -a 256 "$CACHE/$VAD" | cut -d' ' -f1)" != "$VAD_SHA" ]; then
  curl -fsSL -o "$CACHE/$VAD.part" "https://huggingface.co/ggml-org/whisper-vad/resolve/$VAD_COMMIT/$VAD"
  [ "$(shasum -a 256 "$CACHE/$VAD.part" | cut -d' ' -f1)" = "$VAD_SHA" ] || { rm -f "$CACHE/$VAD.part"; echo "$VAD does not match its checksum" >&2; exit 1; }
  mv "$CACHE/$VAD.part" "$CACHE/$VAD"
fi
cp "$CACHE/whisper-cli" "$CACHE/$VAD" "$OUT/"
