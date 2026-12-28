#!/usr/bin/env bash
# Собирает детерминированный архив исходников для PKGBUILD и обновляет
# sha256sums в PKGBUILD. Запускать из packaging/arch или откуда угодно.
#
# В архив попадают только Cargo.toml, Cargo.lock, src/ и файлы пакета
# (юниты, manpage, примеры). test/ с тестовыми секретами, target/, логи и UI
# туда не попадают.
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(cd -- "$here/../.." && pwd)

pkgver=$(sed -n 's/^pkgver=//p' "$here/PKGBUILD" | head -n1)
if [[ -z "$pkgver" ]]; then
    echo "ошибка: в PKGBUILD не найден pkgver" >&2
    exit 1
fi

cargo_ver=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$root/Cargo.toml" | head -n1)
if [[ "$cargo_ver" != "$pkgver" ]]; then
    echo "ошибка: pkgver=$pkgver, а version в Cargo.toml=$cargo_ver" >&2
    echo "приведите их к одному значению перед сборкой пакета" >&2
    exit 1
fi

name="lifeless-vpn-$pkgver"
out="$here/$name.tar.gz"

work=$(mktemp -d "${TMPDIR:-/tmp}/lifeless-mksrc.XXXXXX")
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/$name/packaging/arch"
cp -a "$root/Cargo.toml" "$root/Cargo.lock" "$work/$name/"
cp -a "$root/src" "$work/$name/src"

cp -a "$here/lifeless-vpn.service" "$here/lifeless-vpn-tcp.service" \
    "$here/lifeless.1" "$work/$name/packaging/arch/"
cp -a "$here/examples" "$work/$name/packaging/arch/examples"

# Фиксируем mtime и владельца, чтобы sha256 зависел только от содержимого.
find "$work/$name" -exec touch -h -d @0 {} +
tar --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner \
    -C "$work" -cf - "$name" | gzip -9n > "$out"

sum=$(sha256sum "$out" | cut -d' ' -f1)
sed -i "s|^sha256sums=.*|sha256sums=('$sum')|" "$here/PKGBUILD"

echo "архив:  $out"
echo "sha256: $sum"
echo "PKGBUILD обновлён: sha256sums=('$sum')"
