#!/usr/bin/env bash
# scripts/fetch-nats-server.sh and scripts/check-nats-archives.sh over a fake
# pin and fake upstream archives served by file://. Each case prints `ok
# <case>`; the first failure prints `FAIL <case>: <why>` and exits 1.
#
# Covered: the pinned archive and binary sha256 are checked before anything is
# packed; a missing nats-server (no pin row, no download, no binary in the
# archive), a sha mismatch and missing or empty notices all fail the fetch;
# the archive check refuses a release archive lacking nats-server or either
# notice file, per platform.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
fetch=$here/../scripts/fetch-nats-server.sh
check=$here/../scripts/check-nats-archives.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL $1: $2" >&2; exit 1; }
sum() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

version=v9.9.9
up=$work/upstream/$version
mkdir -p "$up" "$work/pin" "$work/stage"
# The upstream archives of every platform the pin names: a fake nats-server
# inside `nats-server-<version>-<platform>/`.
rows=
for platform in linux-amd64 linux-arm64 darwin-amd64 darwin-arm64 windows-amd64; do
    name=nats-server-$version-$platform
    exe=nats-server; ext=tar.gz
    [ "$platform" = windows-amd64 ] && { exe=nats-server.exe; ext=zip; }
    mkdir -p "$work/src/$name"
    printf 'fake nats-server %s\n' "$platform" > "$work/src/$name/$exe"
    chmod +x "$work/src/$name/$exe"
    printf 'upstream licence\n' > "$work/src/$name/LICENSE"
    if [ "$ext" = zip ]; then
        (cd "$work/src" && python3 -I -c 'import sys,zipfile; z=zipfile.ZipFile(sys.argv[1],"w"); [z.write(p) for p in sys.argv[2:]]; z.close()' "$up/$name.zip" "$name/$exe" "$name/LICENSE")
    else
        tar -czf "$up/$name.$ext" -C "$work/src" "$name"
    fi
    rows="$rows
sha256-$platform=$(sum "$up/$name.$ext")
binary-sha256-$platform=$(sum "$work/src/$name/$exe")"
done
{ echo '# fake pin'; echo "version=$version"; printf '%s\n' "$rows" | sed '/^$/d'; } > "$work/pin/nats-server.pin"
printf 'the licence\n' > "$work/pin/nats-server.LICENSE"
printf 'the notices\n' > "$work/pin/nats-server.NOTICES"
export NATS_BASE_URL="file://$work/upstream"
pin=$work/pin/nats-server.pin

# Run the fetch: rc and the combined output in $rc, $out.
run() { rc=0; out=$("$fetch" "$@" 2>&1) || rc=$?; }
refuses() { # <case> <message part> <args...>
    local case=$1 part=$2; shift 2
    rm -rf "$work/o"; run "$@" "$work/o"
    [ "$rc" -ne 0 ] || fail "$case" "succeeded: $out"
    grep -qF -- "$part" <<< "$out" || fail "$case" "no '$part' in: $out"
    [ ! -e "$work/o/nats-server" ] && [ ! -e "$work/o/nats-server.exe" ] || fail "$case" "left a nats-server behind"
}

# Usage-demonstrating case first: each platform's fetch lays out the three files.
for spec in linux:x86_64:nats-server:linux-amd64 linux:arm64:nats-server:linux-arm64 \
    macos:x86_64:nats-server:darwin-amd64 macos:arm64:nats-server:darwin-arm64 \
    windows:x86_64:nats-server.exe:windows-amd64; do
    IFS=: read -r os arch exe platform <<< "$spec"
    rm -rf "$work/o"; run "$pin" "$os" "$arch" "$work/o"
    [ "$rc" -eq 0 ] || fail "fetch $platform" "exit $rc: $out"
    [ "$(cat "$work/o/$exe")" = "fake nats-server $platform" ] || fail "fetch $platform" "wrong binary in $exe"
    [ "$(cat "$work/o/nats-server.LICENSE")" = "the licence" ] || fail "fetch $platform" "no licence"
    [ "$(cat "$work/o/nats-server.NOTICES")" = "the notices" ] || fail "fetch $platform" "no notices"
    echo "ok fetch $platform"
done

# A sha mismatch of the archive fails before anything is packed.
cp "$up/nats-server-$version-linux-amd64.tar.gz" "$work/good"
echo tampered >> "$up/nats-server-$version-linux-amd64.tar.gz"
refuses archive-sha "the pin says" "$pin" linux x86_64
cp "$work/good" "$up/nats-server-$version-linux-amd64.tar.gz"
echo "ok archive sha mismatch refused"

# The archive is as pinned but the binary in it is not the pinned binary.
sed 's/^binary-sha256-linux-amd64=.*/binary-sha256-linux-amd64=0000000000000000000000000000000000000000000000000000000000000000/' "$pin" > "$work/pin/bad-binary.pin"
refuses binary-sha "binary" "$work/pin/bad-binary.pin" linux x86_64
echo "ok binary sha mismatch refused"

# No row for the platform, a pin with no version, no pin.
grep -v '^sha256-linux-amd64=' "$pin" > "$work/pin/no-row.pin"
refuses no-row "names no linux-amd64" "$work/pin/no-row.pin" linux x86_64
grep -v '^version=' "$pin" > "$work/pin/no-version.pin"
refuses no-version "version" "$work/pin/no-version.pin" linux x86_64
refuses no-pin "no pin" "$work/pin/absent.pin" linux x86_64
refuses bad-platform "no pinned build" "$pin" plan9 mips
echo "ok missing pin rows refused"

# The upstream archive is gone (a missing nats-server): the download fails.
mv "$up/nats-server-$version-darwin-arm64.tar.gz" "$work/gone"
refuses no-download "download" "$pin" macos arm64
mv "$work/gone" "$up/nats-server-$version-darwin-arm64.tar.gz"
echo "ok missing download refused"

# Missing or empty notices fail the fetch (Apache-2.0 section 4).
for f in LICENSE NOTICES; do
    mv "$work/pin/nats-server.$f" "$work/gone"
    refuses "no-$f" "nats-server.$f" "$pin" linux x86_64
    : > "$work/pin/nats-server.$f"
    refuses "empty-$f" "nats-server.$f" "$pin" linux x86_64
    mv "$work/gone" "$work/pin/nats-server.$f"
done
echo "ok missing or empty notices refused"

# The archive check: release archives (what package-binary makes) each hold
# nats-server (.exe on Windows) with both notices.
mkdir -p "$work/dist"
pack() { # <name> <exe> [files to leave out...]: a unix tar.gz or windows zip
    local name=$1 exe=$2; shift 2
    rm -rf "$work/pk"; mkdir -p "$work/pk"
    printf 'ctxloom\n' > "$work/pk/demo"
    for f in "$exe" nats-server.LICENSE nats-server.NOTICES; do
        case " $* " in *" $f "*) ;; *) printf 'x\n' > "$work/pk/$f" ;; esac
    done
    case "$name" in
        *.zip) (cd "$work/pk" && python3 -I -c 'import sys,os,zipfile; z=zipfile.ZipFile(sys.argv[1],"w"); [z.write(p) for p in sorted(os.listdir("."))]; z.close()' "$work/dist/$name") ;;
        *) tar -czf "$work/dist/$name" -C "$work/pk" . ;;
    esac
}
pack demo-1.0.0-linux-x86_64.tar.gz nats-server
pack demo-1.0.0-macos-arm64.tar.gz nats-server
pack demo-1.0.0-windows-x86_64.zip nats-server.exe
echo debug > "$work/dist/demo-1.0.0-linux-x86_64.debug"
echo dsym > "$work/dist/demo-1.0.0-macos-arm64.dSYM.zip"
rc=0; out=$("$check" "$work/dist" demo 2>&1) || rc=$?
[ "$rc" -eq 0 ] || fail archives "exit $rc: $out"
for a in linux-x86_64.tar.gz macos-arm64.tar.gz windows-x86_64.zip; do
    grep -qF "demo-1.0.0-$a" <<< "$out" || fail archives "$a not reported checked: $out"
done
echo "ok archives holding all three files pass (debug files and dSYM zips are not archives)"

broken() { # <case> <archive> <exe> <left-out file>
    pack "$2" "$3" "$4"
    rc=0; out=$("$check" "$work/dist" demo 2>&1) || rc=$?
    [ "$rc" -ne 0 ] || fail "$1" "passed: $out"
    grep -qF -- "$4" <<< "$out" || fail "$1" "does not name $4: $out"
    grep -qF -- "$2" <<< "$out" || fail "$1" "does not name $2: $out"
    pack "$2" "$3"
}
broken linux-no-server demo-1.0.0-linux-x86_64.tar.gz nats-server nats-server
broken macos-no-licence demo-1.0.0-macos-arm64.tar.gz nats-server nats-server.LICENSE
broken windows-no-server demo-1.0.0-windows-x86_64.zip nats-server.exe nats-server.exe
broken windows-no-notices demo-1.0.0-windows-x86_64.zip nats-server.exe nats-server.NOTICES
echo "ok an archive lacking nats-server or a notice file fails the check"

# A flavour's archive is checked too; a release with no archive at all fails.
pack demo-purge-1.0.0-linux-x86_64.tar.gz nats-server nats-server.NOTICES
rc=0; out=$("$check" "$work/dist" demo 2>&1) || rc=$?
{ [ "$rc" -ne 0 ] && grep -qF demo-purge-1.0.0 <<< "$out"; } || fail flavour "the purge archive was not checked: $out"
rm "$work/dist/demo-purge-1.0.0-linux-x86_64.tar.gz"
mkdir "$work/empty"
rc=0; out=$("$check" "$work/empty" demo 2>&1) || rc=$?
[ "$rc" -ne 0 ] || fail no-archives "a release without archives passed"
echo "ok flavour archives checked, no archives fails"
