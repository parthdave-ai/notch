#!/bin/bash
# Rebuild the offline arm64 decoders shipped in the app. Ordinary app builds unpack the checked-in archive.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.9.5 -o "$work/source.tgz"
(cd "$work" && echo 'ff1a9053feb509ff9d7729703355541ae9690073a6b1c40eb692c962e0dc1720  source.tgz' | shasum -a 256 -c - && tar -xzf source.tgz)
flags="-ffile-prefix-map=$work=."
cmake -S "$work/whisper.cpp-1.9.5" -B "$work/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_C_FLAGS="$flags" -DCMAKE_CXX_FLAGS="$flags" \
    -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod -DGGML_METAL_EMBED_LIBRARY=ON -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF
cmake --build "$work/build" --config Release --target whisper-cli parakeet-cli -j 6
for engine in whisper parakeet; do
    binary="$work/build/bin/$engine-cli"
    strip -x "$binary"
    codesign --force --sign - --identifier "local.notch.speech.$engine" "$binary"
    codesign --verify --strict "$binary"
    if otool -L "$binary" | tail -n +2 | grep -vE '^[[:space:]]+(/System/Library/|/usr/lib/)'; then exit 1; fi
done
COPYFILE_DISABLE=1 tar -C "$work/build/bin" -czf "$work/runtime.tgz" whisper-cli parakeet-cli
mv "$work/runtime.tgz" Resources/SpeechRuntime.tgz
