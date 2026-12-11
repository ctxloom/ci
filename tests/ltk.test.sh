#!/usr/bin/env bash
# The ltk on PATH is the Rust port, not the Go one setup-ltk used to install:
# the Rust ltk's version line is 0.1.x (the Go line was 0.7.x), it has
# `locks check`, and it reads a schema_version 1 config.
set -euo pipefail

ltk=${LTK:-ltk}
fail() { echo "FAIL: $*" >&2; exit 1; }

v=$("$ltk" version --format text)
[[ "$v" =~ ^0\.1\.[0-9]+$ ]] || fail "ltk version is '$v', not the Rust port's 0.1.x"

"$ltk" locks check --help | grep -q 'ltk locks check' || fail "ltk has no 'locks check'"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/.ltk"
printf 'schema_version: 1\nrules: []\n' > "$dir/.ltk/config.yaml"
out=$(cd "$dir" && "$ltk" locks check) || fail "locks check failed on a clean project: $out"
grep -q '"ok": true' <<<"$out" || fail "locks check did not report ok: $out"
echo "ok: ltk $v"
