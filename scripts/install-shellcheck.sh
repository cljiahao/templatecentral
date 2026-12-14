#!/usr/bin/env bash
# scripts/install-shellcheck.sh — install or check the shellcheck release pinned in scripts/shellcheck-version.txt.
# Usage: bash scripts/install-shellcheck.sh --check
#        bash scripts/install-shellcheck.sh --install <dir>
#   --check           exit 0 when `shellcheck` on PATH reports exactly the pinned version. Exit 1 with a message
#                     naming both versions and the install command when it is another version or not installed.
#                     scripts/preflight.sh runs this before its shellcheck checks. It never downloads.
#   --install <dir>   download the pinned release tarball from github.com/koalaman/shellcheck, check its sha256
#                     against the one in the version file, and put the binary at <dir>/shellcheck. CI runs this.
# Exit 0 done, 1 refused (version mismatch, missing tool, sha256 mismatch, unsupported platform, bad version
#   file), 2 bad usage.
#
# Design: fail closed. The version and each sha256 come only from the version file (SHELLCHECK_VERSION_FILE
#   points at another file, for the tests). The tarball is hashed before it is unpacked, and the unpacked binary
#   must report the pinned version before it is installed. No key, no token, no third-party action. The
#   download host can be changed (SHELLCHECK_BASE_URL, for the tests); a changed host cannot get past the hash.
# Not caught: findings that differ between the OS or CPU builds of the same version (CI runs linux x86_64, a
#   Mac runs darwin); a local shellcheck that reports the pinned version but was patched.
set -uo pipefail
export LC_ALL=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2> /dev/null && pwd)" || {
  echo "install-shellcheck: cannot find the repository root" >&2
  exit 2
}
VERSION_FILE="${SHELLCHECK_VERSION_FILE:-$ROOT/scripts/shellcheck-version.txt}"
BASE_URL="${SHELLCHECK_BASE_URL:-https://github.com/koalaman/shellcheck/releases/download}"

die() {
  echo "install-shellcheck: $*" >&2
  exit 1
}

# field <key>: the value of the one `key=value` line (the key is matched literally), else a refusal.
field() {
  local v
  v=$(awk -v k="$1" 'index($0, k "=") == 1 { n++ } END { print n + 0 }' "$VERSION_FILE" 2> /dev/null) || true
  [ "${v:-0}" = 1 ] || die "$VERSION_FILE must hold exactly one $1= line"
  awk -v k="$1" 'index($0, k "=") == 1 { print substr($0, length(k) + 2) }' "$VERSION_FILE"
}

[ -r "$VERSION_FILE" ] || die "cannot read $VERSION_FILE"
PIN=$(field version) || exit 1
case "$PIN" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) die "the pinned version is not x.y.z: $PIN" ;;
esac

# reported_version <shellcheck binary>: the version it prints, empty when it prints none.
reported_version() {
  "$1" --version 2> /dev/null | sed -n 's/^version: //p'
}

mode="${1:-}"
case "$mode" in
  --check)
    [ "$#" -eq 1 ] || { echo "usage: bash scripts/install-shellcheck.sh --check | --install <dir>" >&2; exit 2; }
    fix="download the pinned release, check its sha256 and put it first on PATH: bash scripts/install-shellcheck.sh --install \"\$HOME/.local/shellcheck-$PIN\" && export PATH=\"\$HOME/.local/shellcheck-$PIN:\$PATH\""
    command -v shellcheck > /dev/null 2>&1 || die "shellcheck is not installed; the repo pins $PIN. To install it, $fix"
    have=$(reported_version shellcheck)
    [ "$have" = "$PIN" ] || die "local shellcheck is ${have:-of unknown version} but the repo pins $PIN, so a green local check does not predict CI. To fix, $fix"
    echo "shellcheck $have matches the pin"
    ;;
  --install)
    [ "$#" -eq 2 ] && [ -n "$2" ] || { echo "usage: bash scripts/install-shellcheck.sh --check | --install <dir>" >&2; exit 2; }
    dest="$2"
    case "$(uname -s)-$(uname -m)" in
      Linux-x86_64) plat=linux.x86_64 ;;
      Darwin-arm64) plat=darwin.aarch64 ;;
      Darwin-x86_64) plat=darwin.x86_64 ;;
      *) die "no pinned shellcheck build for $(uname -s)-$(uname -m)" ;;
    esac
    want=$(field "sha256.$plat") || exit 1
    case "$want" in
      *[!0-9a-f]* | "") die "sha256.$plat is not a hex digest" ;;
    esac
    [ "${#want}" -eq 64 ] || die "sha256.$plat is not 64 hex characters"
    if command -v sha256sum > /dev/null 2>&1; then
      sha_of() { sha256sum "$1" | awk '{ print $1 }'; }
    elif command -v shasum > /dev/null 2>&1; then
      sha_of() { shasum -a 256 "$1" | awk '{ print $1 }'; }
    else
      die "neither sha256sum nor shasum is installed"
    fi
    command -v curl > /dev/null 2>&1 || die "curl is not installed"
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/shellcheck-install.XXXXXX") || die "cannot make a temporary directory"
    trap 'rm -rf "$tmp"' EXIT
    tgz="shellcheck-v$PIN.$plat.tar.gz"
    curl -fsSL --retry 3 -o "$tmp/$tgz" "$BASE_URL/v$PIN/$tgz" || die "download failed: $BASE_URL/v$PIN/$tgz"
    got=$(sha_of "$tmp/$tgz")
    [ "$got" = "$want" ] || die "sha256 mismatch for $tgz: expected $want, got $got. The download was not unpacked."
    mkdir "$tmp/x" || die "cannot make a temporary directory"
    tar -xzf "$tmp/$tgz" -C "$tmp/x" "shellcheck-v$PIN/shellcheck" || die "the tarball has no shellcheck-v$PIN/shellcheck"
    bin="$tmp/x/shellcheck-v$PIN/shellcheck"
    [ -x "$bin" ] || die "the unpacked shellcheck is not executable"
    have=$(reported_version "$bin")
    [ "$have" = "$PIN" ] || die "the unpacked shellcheck reports ${have:-no version}, not $PIN"
    mkdir -p "$dest" || die "cannot create $dest"
    cp "$bin" "$dest/shellcheck" || die "cannot write $dest/shellcheck"
    chmod +x "$dest/shellcheck"
    echo "installed shellcheck $PIN ($plat) at $dest/shellcheck"
    ;;
  *)
    echo "usage: bash scripts/install-shellcheck.sh --check | --install <dir>" >&2
    exit 2
    ;;
esac
