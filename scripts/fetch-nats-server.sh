#!/usr/bin/env bash
# Fetch the nats-server a caller pins and lay it out for packing:
#
#   fetch-nats-server.sh <pin file> <linux|macos|windows> <x86_64|arm64> <out dir>
#
# The pin file is the CALLER's (ctxloom's `nats-server.pin`, read in place: this
# repository holds none of its values). It names `version=`, and per platform
# `sha256-<platform>=` (the upstream archive's SHA-256) and
# `binary-sha256-<platform>=` (the nats-server file inside it), platform being
# linux-amd64, linux-arm64, darwin-amd64, darwin-arm64 or windows-amd64. The
# archive is downloaded, and its SHA-256, then the extracted binary's, must
# match the pin before anything is written to <out dir>: a mismatch, a missing
# row, a failed download, or a missing or empty `nats-server.LICENSE` or
# `nats-server.NOTICES` beside the pin (Apache-2.0 section 4) fails with
# nothing laid out.
#
# <out dir> gets `nats-server` (`nats-server.exe` on Windows),
# `nats-server.LICENSE` and `nats-server.NOTICES`, the last two copied from the
# pin's own directory (or NATS_NOTICES_DIR).
# NATS_BASE_URL overrides upstream's release download URL (the self-test's).
set -euo pipefail
fail() { echo "FAIL fetch-nats-server: $*" >&2; exit 1; }
[ $# -eq 4 ] || fail "usage: fetch-nats-server.sh <pin file> <linux|macos|windows> <x86_64|arm64> <out dir>"
pin=$1 os=$2 arch=$3 out=$4
[ -f "$pin" ] || fail "no pin at $pin"
notices=${NATS_NOTICES_DIR:-$(dirname "$pin")}
base=${NATS_BASE_URL:-https://github.com/nats-io/nats-server/releases/download}

case "$os-$arch" in
    linux-x86_64) platform=linux-amd64 ;;
    linux-arm64) platform=linux-arm64 ;;
    macos-x86_64) platform=darwin-amd64 ;;
    macos-arm64) platform=darwin-arm64 ;;
    windows-x86_64) platform=windows-amd64 ;;
    *) fail "no pinned build for $os-$arch" ;;
esac
row() { sed -n "s/^$1=//p" "$pin" | tr -d '\r'; }
version=$(row version)
sha=$(row "sha256-$platform")
binsha=$(row "binary-sha256-$platform")
[ -n "$version" ] || fail "$pin names no version"
[ -n "$sha" ] && [ -n "$binsha" ] || fail "$pin names no $platform build (sha256 and binary-sha256 rows)"
for f in LICENSE NOTICES; do
    [ -s "$notices/nats-server.$f" ] || fail "no nats-server.$f (or it is empty) in $notices: a redistributed binary ships its notices"
done

sum() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
name=nats-server-$version-$platform
ext=tar.gz exe=nats-server
if [ "$os" = windows ]; then ext=zip exe=nats-server.exe; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

curl -fsSL --retry 3 -o "$work/$name.$ext" "$base/$version/$name.$ext" ||
    fail "could not download $base/$version/$name.$ext"
got=$(sum "$work/$name.$ext")
[ "$got" = "$sha" ] || fail "$name.$ext is $got, the pin says $sha"
mkdir "$work/x"
if [ "$ext" = zip ]; then
    if command -v 7z >/dev/null; then
        7z x -bso0 -bsp0 -o"$work/x" "$work/$name.$ext" "$name/$exe" >/dev/null || fail "$name.$ext holds no $exe"
    else
        unzip -q "$work/$name.$ext" "$name/$exe" -d "$work/x" || fail "$name.$ext holds no $exe"
    fi
else
    tar -xzf "$work/$name.$ext" -C "$work/x" "$name/$exe" || fail "$name.$ext holds no $exe"
fi
[ -f "$work/x/$name/$exe" ] || fail "$name.$ext holds no $exe"
got=$(sum "$work/x/$name/$exe")
[ "$got" = "$binsha" ] || fail "the binary in $name.$ext is $got, the pin's binary-sha256 says $binsha"

mkdir -p "$out"
install -m 0755 "$work/x/$name/$exe" "$out/$exe"
install -m 0644 "$notices/nats-server.LICENSE" "$out/nats-server.LICENSE"
install -m 0644 "$notices/nats-server.NOTICES" "$out/nats-server.NOTICES"
echo "ok   nats-server $version $platform (archive and binary sha256 as pinned) -> $out"
