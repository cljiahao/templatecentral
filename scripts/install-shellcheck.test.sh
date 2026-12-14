#!/usr/bin/env bash
# scripts/install-shellcheck.test.sh — tests for scripts/install-shellcheck.sh and scripts/shellcheck-version.txt.
# No network: the installer downloads from a file:// directory holding a fake release tarball.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL="$REPO_ROOT/scripts/install-shellcheck.sh"
REAL_VERSION_FILE="$REPO_ROOT/scripts/shellcheck-version.txt"
T=$(mktemp -d "${TMPDIR:-/tmp}/install-shellcheck-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
PASS=0
FAIL=0
check() { # check <want> <got> <description>
  if [ "$1" = "$2" ]; then
    PASS=$((PASS + 1))
    echo "  pass: $3"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $3 — expected [$1], got [$2]"
  fi
}

PIN=$(sed -n 's/^version=//p' "$REAL_VERSION_FILE")
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) PLAT=linux.x86_64 ;;
  Darwin-arm64) PLAT=darwin.aarch64 ;;
  Darwin-x86_64) PLAT=darwin.x86_64 ;;
  *) PLAT="" ;;
esac
sha_of() { if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | awk '{ print $1 }'; else shasum -a 256 "$1" | awk '{ print $1 }'; fi; }

# mk_release <dir> <version the fake binary reports>: a file:// release dir with a tarball for this platform.
mk_release() {
  local d="$1" rep="$2"
  mkdir -p "$d/pkg/shellcheck-v$PIN" "$d/rel/v$PIN"
  printf '#!/usr/bin/env bash\necho "ShellCheck - shell script analysis tool"\necho "version: %s"\n' "$rep" > "$d/pkg/shellcheck-v$PIN/shellcheck"
  chmod +x "$d/pkg/shellcheck-v$PIN/shellcheck"
  tar -czf "$d/rel/v$PIN/shellcheck-v$PIN.$PLAT.tar.gz" -C "$d/pkg" "shellcheck-v$PIN"
}
# mk_vfile <path> <sha256>: a version file with the pinned version and this platform's digest.
mk_vfile() { printf 'version=%s\nsha256.%s=%s\n' "$PIN" "$PLAT" "$2" > "$1"; }
# run_install <version file> <release dir> <dest>: sets OUT and RC.
run_install() {
  OUT=$(SHELLCHECK_VERSION_FILE="$1" SHELLCHECK_BASE_URL="file://$2/rel" bash "$INSTALL" --install "$3" 2>&1)
  RC=$?
}

echo "case 1: the real version file"
check 1 "$(grep -c '^version=[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*$' "$REAL_VERSION_FILE")" "one x.y.z version line"
for p in linux.x86_64 darwin.aarch64 darwin.x86_64; do
  check 1 "$(grep -c "^sha256\.$p=[0-9a-f]\{64\}$" "$REAL_VERSION_FILE")" "one 64-hex digest for $p"
done

if [ -z "$PLAT" ]; then
  echo "SKIPPED: no pinned build for $(uname -s)-$(uname -m); the install cases did not run here"
else
  echo "case 2: a release whose sha256 matches installs"
  mk_release "$T/ok" "$PIN"
  mk_vfile "$T/ok/vfile" "$(sha_of "$T/ok/rel/v$PIN/shellcheck-v$PIN.$PLAT.tar.gz")"
  run_install "$T/ok/vfile" "$T/ok" "$T/ok/dest"
  check 0 "$RC" "exit 0"
  check "$PIN" "$("$T/ok/dest/shellcheck" --version | sed -n 's/^version: //p')" "the installed binary reports the pinned version"

  echo "case 3: a tampered sha256 fails and installs nothing"
  good=$(sha_of "$T/ok/rel/v$PIN/shellcheck-v$PIN.$PLAT.tar.gz")
  bad="${good%?}$([ "${good: -1}" = 0 ] && echo 1 || echo 0)"
  mk_vfile "$T/ok/vbad" "$bad"
  run_install "$T/ok/vbad" "$T/ok" "$T/ok/dest-bad"
  check 1 "$RC" "exit 1"
  check 1 "$(printf '%s\n' "$OUT" | grep -c 'sha256 mismatch')" "the message says sha256 mismatch"
  check no "$([ -e "$T/ok/dest-bad/shellcheck" ] && echo yes || echo no)" "no binary was installed"

  echo "case 4: a tarball with the right sha256 but another version inside fails"
  mk_release "$T/old" "0.9.0"
  mk_vfile "$T/old/vfile" "$(sha_of "$T/old/rel/v$PIN/shellcheck-v$PIN.$PLAT.tar.gz")"
  run_install "$T/old/vfile" "$T/old" "$T/old/dest"
  check 1 "$RC" "exit 1"
  check no "$([ -e "$T/old/dest/shellcheck" ] && echo yes || echo no)" "no binary was installed"

  echo "case 5: a missing download fails"
  mkdir -p "$T/none/rel"
  run_install "$T/ok/vfile" "$T/none" "$T/none/dest"
  check 1 "$RC" "exit 1"
  check no "$([ -e "$T/none/dest/shellcheck" ] && echo yes || echo no)" "no binary was installed"

  echo "case 6: a bad version file fails closed"
  printf 'version=%s\n' "$PIN" > "$T/ok/vnosha"
  run_install "$T/ok/vnosha" "$T/ok" "$T/ok/dest-nosha"
  check 1 "$RC" "no digest line: exit 1"
  mk_vfile "$T/ok/vshort" "abc123"
  run_install "$T/ok/vshort" "$T/ok" "$T/ok/dest-short"
  check 1 "$RC" "a short digest: exit 1"
  { cat "$T/ok/vfile"; echo "version=0.1.0"; } > "$T/ok/vdup"
  run_install "$T/ok/vdup" "$T/ok" "$T/ok/dest-dup"
  check 1 "$RC" "two version lines: exit 1"
  run_install "$T/ok/does-not-exist" "$T/ok" "$T/ok/dest-missing"
  check 1 "$RC" "no version file: exit 1"
  printf 'version=%s\nsha256%s=%s\n' "$PIN" "$(printf '%s' "$PLAT" | tr . x | sed 's/^/x/')" "$(sha_of "$T/ok/rel/v$PIN/shellcheck-v$PIN.$PLAT.tar.gz")" > "$T/ok/vregex"
  run_install "$T/ok/vregex" "$T/ok" "$T/ok/dest-regex"
  check 1 "$RC" "a digest key that matches the real key only as a regex (dots as any char): exit 1"
  check no "$([ -e "$T/ok/dest-regex/shellcheck" ] && echo yes || echo no)" "no binary was installed"
fi

echo "case 7: --check"
mkdir -p "$T/bin" "$T/tools"
for t in bash sed grep awk cat dirname uname; do ln -s "$(command -v "$t")" "$T/tools/$t"; done
stub() { printf '#!/usr/bin/env bash\necho "ShellCheck - shell script analysis tool"\necho "version: %s"\n' "$1" > "$T/bin/shellcheck"; chmod +x "$T/bin/shellcheck"; }
stub "$PIN"
OUT=$(PATH="$T/bin:$T/tools" bash "$INSTALL" --check 2>&1)
check 0 "$?" "the pinned version passes"
stub "0.9.0"
OUT=$(PATH="$T/bin:$T/tools" bash "$INSTALL" --check 2>&1)
RC=$?
check 1 "$RC" "0.9.0 fails"
check 1 "$(printf '%s\n' "$OUT" | grep -c "0.9.0.*$PIN")" "the message names both versions"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'install-shellcheck.sh --install')" "the message says how to install the pinned one"
stub "$(printf '%s' "$PIN" | sed 's/\./x/; s/\./y/')"
OUT=$(PATH="$T/bin:$T/tools" bash "$INSTALL" --check 2>&1)
check 1 "$?" "a version that matches the pin only as a regex (0x12y0 for 0.12.0) fails"
stub "99.0.0"
OUT=$(PATH="$T/bin:$T/tools" bash "$INSTALL" --check 2>&1)
check 1 "$?" "a newer version fails too"
rm "$T/bin/shellcheck"
OUT=$(PATH="$T/bin:$T/tools" bash "$INSTALL" --check 2>&1)
RC=$?
check 1 "$RC" "a missing shellcheck fails closed"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'not installed')" "the message says it is not installed"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/shellcheck"
chmod +x "$T/bin/shellcheck"
OUT=$(PATH="$T/bin:$T/tools" bash "$INSTALL" --check 2>&1)
check 1 "$?" "a shellcheck that prints no version fails"

echo "case 8: usage"
bash "$INSTALL" > /dev/null 2>&1
check 2 "$?" "no argument: exit 2"
bash "$INSTALL" --install > /dev/null 2>&1
check 2 "$?" "--install without a directory: exit 2"
bash "$INSTALL" --check extra > /dev/null 2>&1
check 2 "$?" "--check with an extra argument: exit 2"

echo
echo "install-shellcheck.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
