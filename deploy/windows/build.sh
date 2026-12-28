#!/usr/bin/env bash
# Сборка Windows-приложения Lifeless VPN (Lifeless.exe + lifeless.exe +
# sing-box.exe + конфиги + скрипты установки) и упаковка dist/windows.
#
# Требуется Linux-хост с:
#   - Rust toolchain + target x86_64-pc-windows-gnu (rustup target add ...)
#   - llvm-mingw (x86_64-w64-mingw32-clang, lld) и nasm (для aws-lc-sys)
#   - .NET SDK 10 (EnableWindowsTargeting=true)
#   - распакованный sing-box windows-amd64 (sing-box.exe + libcronet.dll)
#
# Пути можно переопределить переменными окружения:
#   RUSTUP_HOME, CARGO_HOME, DOTNET, LLVM_MINGW, NASM_DIR, SING_BOX_WIN_DIR,
#   BUILD_DIR (по умолчанию /tmp/opencode), DIST_DIR.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WIN_DIR="$ROOT/deploy/windows"
BUILD_DIR="${BUILD_DIR:-/tmp/opencode}"
DIST_DIR="${DIST_DIR:-$ROOT/dist/windows}"
RUST_TARGET="x86_64-pc-windows-gnu"

pick_dir() {
    local p
    for p in "$@"; do
        if [ -d "$p" ]; then
            printf '%s' "$p"
            return 0
        fi
    done
    return 1
}

# --- тулчейн ---------------------------------------------------------------

if [ -z "${RUSTUP_HOME:-}" ]; then
    RUSTUP_HOME="$(pick_dir "$BUILD_DIR/rustup" "$HOME/.rustup")" || RUSTUP_HOME="$HOME/.rustup"
fi
if [ -z "${CARGO_HOME:-}" ]; then
    CARGO_HOME="$(pick_dir "$BUILD_DIR/cargo" "$HOME/.cargo")" || CARGO_HOME="$HOME/.cargo"
fi
export RUSTUP_HOME CARGO_HOME

if [ -z "${DOTNET:-}" ]; then
    if [ -x "$BUILD_DIR/dotnet/dotnet" ]; then
        DOTNET="$BUILD_DIR/dotnet/dotnet"
    else
        DOTNET="$(command -v dotnet)"
    fi
fi
[ -x "$DOTNET" ] || { echo "Не найден dotnet (DOTNET=$DOTNET)" >&2; exit 1; }

LLVM_MINGW="${LLVM_MINGW:-$(pick_dir "$BUILD_DIR/llvm-mingw" /opt/llvm-mingw /usr || true)}"
NASM_DIR="${NASM_DIR:-$(pick_dir "$BUILD_DIR/nasm/usr/bin" /usr/bin || true)}"
SING_BOX_WIN_DIR="${SING_BOX_WIN_DIR:-$(pick_dir "$BUILD_DIR/singbox/sing-box-1.14.11-windows-amd64" || true)}"

PATH="$CARGO_HOME/bin:${LLVM_MINGW:+$LLVM_MINGW/bin}:${NASM_DIR:+$NASM_DIR}:$PATH"
export PATH

if [ -n "$LLVM_MINGW" ] && [ -x "$LLVM_MINGW/bin/x86_64-w64-mingw32-clang" ]; then
    MINGW_CC="$LLVM_MINGW/bin/x86_64-w64-mingw32-clang"
    MINGW_CXX="$LLVM_MINGW/bin/x86_64-w64-mingw32-clang++"
    MINGW_AR="$LLVM_MINGW/bin/x86_64-w64-mingw32-ar"
    MINGW_LIB="$LLVM_MINGW/x86_64-w64-mingw32/lib"

    # В llvm-mingw нет libgcc/libgcc_eh: Rust для windows-gnu линкует -lgcc и
    # -lgcc_eh. Подкладываем копии libunwind.a через обёртку линкера.
    if [ ! -f "$MINGW_LIB/libgcc.a" ] && [ -f "$MINGW_LIB/libunwind.a" ]; then
        COMPAT_DIR="$ROOT/target/mingw-compat"
        mkdir -p "$COMPAT_DIR"
        cp -f "$MINGW_LIB/libunwind.a" "$COMPAT_DIR/libgcc.a"
        cp -f "$MINGW_LIB/libunwind.a" "$COMPAT_DIR/libgcc_eh.a"
        LINKER_WRAP="$ROOT/target/win-linker.sh"
        cat > "$LINKER_WRAP" <<EOF
#!/bin/sh
exec "$MINGW_CC" "\$@" -L"$COMPAT_DIR"
EOF
        chmod +x "$LINKER_WRAP"
        export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER="$LINKER_WRAP"
    fi
    export CC_x86_64_pc_windows_gnu="$MINGW_CC"
    export CXX_x86_64_pc_windows_gnu="$MINGW_CXX"
    export AR_x86_64_pc_windows_gnu="$MINGW_AR"
else
    echo "llvm-mingw не найден — используется x86_64-w64-mingw32-clang из PATH" >&2
    export CC_x86_64_pc_windows_gnu="${CC_x86_64_pc_windows_gnu:-x86_64-w64-mingw32-clang}"
    export CXX_x86_64_pc_windows_gnu="${CXX_x86_64_pc_windows_gnu:-x86_64-w64-mingw32-clang++}"
    export AR_x86_64_pc_windows_gnu="${AR_x86_64_pc_windows_gnu:-x86_64-w64-mingw32-ar}"
fi
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER="${CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER:-x86_64-w64-mingw32-clang}"

[ -n "$SING_BOX_WIN_DIR" ] && [ -f "$SING_BOX_WIN_DIR/sing-box.exe" ] || {
    echo "Не найден sing-box.exe (SING_BOX_WIN_DIR=$SING_BOX_WIN_DIR)" >&2
    exit 1
}

# --- 1. lifeless.exe для Windows -------------------------------------------

echo "==> Сборка lifeless.exe ($RUST_TARGET)"
(
    cd "$ROOT"
    cargo build --release --target "$RUST_TARGET"
)
LL_EXE="$ROOT/target/$RUST_TARGET/release/lifeless.exe"
[ -f "$LL_EXE" ] || { echo "Не найден $LL_EXE" >&2; exit 1; }

# --- 2. WPF-оболочка -------------------------------------------------------

echo "==> Публикация Lifeless.exe (WPF, self-contained win-x64)"
PUBLISH_DIR="$ROOT/target/winapp-publish"
rm -rf "$PUBLISH_DIR"
DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 \
DOTNET_CLI_HOME="${DOTNET_CLI_HOME:-$ROOT/target/dotnet-home}" \
"$DOTNET" publish "$WIN_DIR/app/LifelessTray/LifelessTray.csproj" \
    -c Release -r win-x64 --self-contained true \
    -p:PublishSingleFile=true \
    -p:IncludeNativeLibrariesForSelfExtract=true \
    -p:EnableCompressionInSingleFile=true \
    -o "$PUBLISH_DIR"
[ -f "$PUBLISH_DIR/Lifeless.exe" ] || { echo "Не найден $PUBLISH_DIR/Lifeless.exe" >&2; exit 1; }
# Не оставляем bin/obj внутри deploy/: всё собранное лежит в target/.
rm -rf "$WIN_DIR/app/LifelessTray/bin" "$WIN_DIR/app/LifelessTray/obj"

# --- 3. Сборка dist/windows -----------------------------------------------

echo "==> Сборка $DIST_DIR"
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR/config"

cp -f "$PUBLISH_DIR/Lifeless.exe" "$DIST_DIR/Lifeless.exe"
cp -f "$LL_EXE" "$DIST_DIR/lifeless.exe"
cp -f "$SING_BOX_WIN_DIR/sing-box.exe" "$DIST_DIR/sing-box.exe"
[ -f "$SING_BOX_WIN_DIR/libcronet.dll" ] && cp -f "$SING_BOX_WIN_DIR/libcronet.dll" "$DIST_DIR/libcronet.dll"
[ -f "$SING_BOX_WIN_DIR/LICENSE" ] && cp -f "$SING_BOX_WIN_DIR/LICENSE" "$DIST_DIR/LICENSE"

cp -f "$WIN_DIR/config/sing-box.json" "$DIST_DIR/config/sing-box.json"
for f in client-quic.conf client.conf; do
    if [ -f "$WIN_DIR/config/$f" ]; then
        cp -f "$WIN_DIR/config/$f" "$DIST_DIR/config/$f"
    else
        echo "ВНИМАНИЕ: нет $WIN_DIR/config/$f — профиль не попадёт в пакет" >&2
    fi
done

cp -f "$WIN_DIR/install.ps1" "$DIST_DIR/install.ps1"
cp -f "$WIN_DIR/uninstall.ps1" "$DIST_DIR/uninstall.ps1"
cp -f "$WIN_DIR/README.md" "$DIST_DIR/README.md"
cp -f "$WIN_DIR/AGENTS.md" "$DIST_DIR/AGENTS.md"

# --- 4. zip ---------------------------------------------------------------

ZIP="$ROOT/dist/lifeless-windows-x64.zip"
rm -f "$ZIP"
mkdir -p "$ROOT/dist"
if command -v zip >/dev/null 2>&1; then
    (cd "$ROOT/dist" && zip -qr "$(basename "$ZIP")" windows)
elif command -v 7z >/dev/null 2>&1; then
    (cd "$ROOT/dist" && 7z a -tzip "$(basename "$ZIP")" windows >/dev/null)
else
    echo "ВНИМАНИЕ: zip/7z не найдены — архив не создан" >&2
fi

echo
echo "Готово:"
ls -lh "$DIST_DIR"
[ -f "$ZIP" ] && ls -lh "$ZIP"
echo "Профили в пакете содержат ключи доступа — не публикуйте архив."
