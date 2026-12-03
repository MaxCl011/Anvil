#!/usr/bin/env bash
set -euo pipefail

# Standalone builder to compile CodeWeavers' latest public CrossOver Wine source
# and install it directly into Anvil's Engines directory.
# Requires >= 15 GB free disk space, Xcode CLT, mingw-w64, bison, and flex.

VERSION="${1:-26.3.0}"
URL="https://media.codeweavers.com/pub/crossover/source/crossover-sources-${VERSION}.tar.gz"
ANVIL_ROOT="$HOME/Library/Application Support/Anvil"
FW_DIR="$ANVIL_ROOT/Engines/SharedFrameworks"
ENGINE_DIR="$ANVIL_ROOT/Engines/crossover-src-${VERSION}"
WORK_DIR="$(mktemp -d /tmp/anvil-cx-build.XXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT

FREE_KB=$(df -k "$HOME" | tail -1 | awk '{print $4}')
FREE_GB=$((FREE_KB / 1048576))
if (( FREE_GB < 15 )); then
  echo "❌ Need at least 15 GB free disk space (currently ${FREE_GB} GB free)."
  exit 1
fi

for cmd in clang x86_64-w64-mingw32-gcc bison flex make; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "❌ Missing build dependency: $cmd (install via Homebrew: brew install mingw-w64 bison flex)"
    exit 1
  fi
done

echo "⬇️  Downloading $URL..."
curl -fL --progress-bar "$URL" -o "$WORK_DIR/crossover-sources.tar.gz"

echo "📦 Extracting..."
tar -xzf "$WORK_DIR/crossover-sources.tar.gz" -C "$WORK_DIR"
rm -f "$WORK_DIR/crossover-sources.tar.gz"

mkdir -p "$WORK_DIR/build" "$ENGINE_DIR/wine"
cd "$WORK_DIR/build"

export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
export CC="clang"
export CXX="clang++"
export CFLAGS="-O2 -arch x86_64"
export LDFLAGS="-L$FW_DIR -Wl,-rpath,@loader_path/../../"

echo "⚙️  Configuring CrossOver ${VERSION} Wine (WoW64)..."
"$WORK_DIR/sources/wine/configure" \
  --prefix="$ENGINE_DIR/wine" \
  --enable-win64 \
  --enable-archs=i386,x86_64 \
  --disable-tests \
  --without-x \
  --without-oss \
  --without-pulse \
  --without-alsa

CORES=$(sysctl -n hw.ncpu)
echo "🔨 Compiling on ${CORES} cores..."
make -j"$CORES"
make install

if [[ -d "$FW_DIR" ]]; then
  for f in "$FW_DIR"/*; do
    name="$(basename "$f")"
    [[ ! -e "$ENGINE_DIR/$name" ]] && ln -sf "$f" "$ENGINE_DIR/$name"
    [[ ! -e "$ENGINE_DIR/wine/lib/$name" ]] && ln -sf "$f" "$ENGINE_DIR/wine/lib/$name"
  done
fi

echo "✅ Installed CrossOver ${VERSION} Wine to $ENGINE_DIR/wine"
echo "   Open Anvil → Engines & Layers → Import Local Wine… and pick $ENGINE_DIR/wine"
