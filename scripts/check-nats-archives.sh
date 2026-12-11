#!/usr/bin/env bash
# The release self-test: every release archive in <dist> for <bin>
# (`<bin>-*.tar.gz`, `<bin>-*.zip`, other flavours' included; not a
# `.dSYM.zip`) holds nats-server (nats-server.exe in a zip), nats-server.LICENSE
# and nats-server.NOTICES. Fails, naming each archive and what it lacks, when
# any does not or when there is no archive.
#
#   check-nats-archives.sh <dist dir> <bin>
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: check-nats-archives.sh <dist dir> <bin>" >&2; exit 1; }
dist=$1 bin=$2
listing() { # <archive>: its member names, one per line
    case "$1" in
        *.zip) if command -v unzip >/dev/null; then unzip -Z1 "$1"; else 7z l -ba -slt "$1" | sed -n 's/^Path = //p'; fi ;;
        *) tar -tzf "$1" ;;
    esac
}
bad=0 n=0
while IFS= read -r archive; do
    n=$((n + 1))
    names=$(listing "$archive" | sed 's|^\./||')
    exe=nats-server
    case "$archive" in *.zip) exe=nats-server.exe ;; esac
    missing=
    for f in "$exe" nats-server.LICENSE nats-server.NOTICES; do
        grep -qxF "$f" <<< "$names" || missing="$missing $f"
    done
    if [ -n "$missing" ]; then
        echo "FAIL $(basename "$archive") lacks:$missing" >&2
        bad=1
    else
        echo "ok   $(basename "$archive") holds $exe, nats-server.LICENSE, nats-server.NOTICES"
    fi
done < <(find "$dist" -maxdepth 1 -type f \( -name "$bin-*.tar.gz" -o -name "$bin-*.zip" \) ! -name '*.dSYM.zip' | sort)
[ "$n" -gt 0 ] || { echo "FAIL no $bin archive in $dist" >&2; exit 1; }
exit "$bad"
