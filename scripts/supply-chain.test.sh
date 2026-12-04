#!/usr/bin/env bash
# scripts/supply-chain.test.sh — tests for the seeded check-supply-chain, check-workflows, check-env-example and
# check-dockerfile scripts: each blocks a bad input and allows a good one, and each passes on the real stack templates.
# Usage: bash scripts/supply-chain.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
SC="$SH/template/scripts"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "supply-chain.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "supply-chain.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/sct.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# run <dir> <script> [args]: sets OUT and EC from running one seeded script inside a fixture directory.
run() {
  local d=$1 s=$2
  shift 2
  OUT=$(cd "$d" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS PATH="$NOHL:$PATH" bash "$SC/$s" "$@" 2>&1)
  EC=$?
}

# A PATH folder that shadows hadolint with a failing-free stub so the static rules are tested alone.
NOHL="$T/stubs"
mkdir -p "$NOHL"
printf '#!/bin/sh\nexit 0\n' > "$NOHL/hadolint"
chmod +x "$NOHL/hadolint"

# fixture <name>: a fresh directory seeded from a real stack template; echoes the path.
fixture() {
  local d="$T/$1"
  rm -rf "$d"
  mkdir -p "$d/.claude"
  echo "$d"
}

# ── check-supply-chain.sh ─────────────────────────────────────────────────────

NEXT="$SH/../nextjs/template"
sc_pnpm() {
  D=$(fixture "$1")
  cp "$NEXT/package.json" "$NEXT/pnpm-workspace.yaml" "$D/"
}
sc_pnpm sc-good
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain passes on the seeded pnpm settings ($OUT)"

sc_pnpm sc-age
sed 's/^minimumReleaseAge: .*/minimumReleaseAge: 60/' "$NEXT/pnpm-workspace.yaml" > "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks a low release age"
has "minimumReleaseAge" "$OUT" "supply-chain names the release age setting"

sc_pnpm sc-noage
grep -v '^minimumReleaseAge' "$NEXT/pnpm-workspace.yaml" > "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks a missing release age"

sc_pnpm sc-excl
printf 'minimumReleaseAgeExclude:\n  - left-pad\n' >> "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks minimumReleaseAgeExclude"
has "minimumReleaseAgeExclude" "$OUT" "supply-chain names the exclude setting"

sc_pnpm sc-builds
printf 'dangerouslyAllowAllBuilds: true\n' >> "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks dangerouslyAllowAllBuilds"

sc_pnpm sc-npmrc
printf 'ignore-scripts=false\n' > "$D/.npmrc"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks an .npmrc that re-enables install scripts"

sc_pnpm sc-frozen
mkdir -p "$D/.github/workflows"
printf 'jobs:\n  a:\n    steps:\n      - run: pnpm install\n' > "$D/.github/workflows/ci.yml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks a CI pnpm install that is not frozen"
has "--frozen-lockfile" "$OUT" "supply-chain says to add --frozen-lockfile"
printf 'jobs:\n  a:\n    steps:\n      - run: pnpm install --frozen-lockfile\n' > "$D/.github/workflows/ci.yml"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain allows a frozen CI pnpm install ($OUT)"

sc_pnpm sc-host
printf "packages:\n  left-pad@1.0.0:\n    resolution: {tarball: https://evil.example.com/left-pad.tgz}\n" > "$D/pnpm-lock.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks a lockfile host outside the default registry"
has "evil.example.com" "$OUT" "supply-chain names the foreign host"
printf 'evil.example.com\n' > "$D/.claude/registry-hosts.txt"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain allows a host listed in registry-hosts.txt ($OUT)"
printf '%b' "packages:\n  left-pad@1.0.0:\n    resolution: {tarball: https://registry.npmjs.org/left-pad/-/left-pad-1.0.0.tgz}\n" > "$D/pnpm-lock.yaml"
rm -f "$D/.claude/registry-hosts.txt"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain allows the default registry ($OUT)"

# A deprecated: message may hold links. They are prose, not a registry host; a real foreign tarball stays refused.
sc_pnpm sc-deprecated
LOCK_OK="packages:\n  eslint@8.0.0:\n    resolution: {tarball: https://registry.npmjs.org/eslint/-/eslint-8.0.0.tgz}\n"
printf '%b' "$LOCK_OK" > "$D/pnpm-lock.yaml"
run "$D" check-supply-chain.sh
check 0 "$EC" "control: a lockfile with only the default registry passes ($OUT)"
printf '%b' "${LOCK_OK}    deprecated: This version is no longer supported. See https://eslint.org/version-support\n" > "$D/pnpm-lock.yaml"
run "$D" check-supply-chain.sh
check 0 "$EC" "a deprecated: link is not a registry host ($OUT)"
printf '%b' "${LOCK_OK}    deprecated: >-\n      Moved, see https://nextjs.org/blog\n      and https://eslint.org/docs\n" > "$D/pnpm-lock.yaml"
run "$D" check-supply-chain.sh
check 0 "$EC" "a deprecated: block scalar with links is not a registry host ($OUT)"
printf '%b' "${LOCK_OK}    deprecated: >-\n      Moved, see https://nextjs.org/blog\n  left-pad@1.0.0:\n    resolution: {tarball: https://evil.example.com/left-pad.tgz}\n    deprecated: see https://eslint.org/docs\n" > "$D/pnpm-lock.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "a foreign tarball next to deprecated: text is still refused"
has "evil.example.com" "$OUT" "the foreign tarball host is named"
if [[ "$OUT" == *"eslint.org"* || "$OUT" == *"nextjs.org"* ]]; then check no yes "a deprecated: link is never named as a host ($OUT)"; else check ok ok "a deprecated: link is never named as a host"; fi

# Only a plain, quoted or block scalar under packages: is skipped; anything else, even on a deprecated: line, is scanned or refused.
EV="https://evil.example.com/x.tgz"
sc_lock() { # sc_lock <expected exit> <label> <lock content as printf %b>
  printf '%b' "$3" > "$D/pnpm-lock.yaml"
  run "$D" check-supply-chain.sh
  check "$1" "$EC" "$2 ($OUT)"
}
PK="packages:\n  evil@1.0.0:\n"
sc_lock 1 "an anchored flow mapping on a deprecated: line is refused" "${PK}    deprecated: &r {tarball: $EV}\n    resolution: *r\n"
has "deprecated:" "$OUT" "the refused anchor names the deprecated: line"
sc_lock 1 "a deprecated: anchor feeding a merge key is refused" "${PK}    deprecated: &a\n      resolution: {tarball: $EV}\n    <<: *a\n"
sc_lock 1 "a flow mapping hidden after a plain deprecated: value is refused" "${PK}    deprecated: x, resolution: {tarball: $EV}\n"
sc_lock 1 "an alias to a resolution anchored elsewhere is refused" "${PK}    resolution: &r {tarball: $EV}\n  b@1.0.0:\n    resolution: *r\n"
has "evil.example.com" "$OUT" "an anchored resolution is scanned where it is defined"
sc_lock 1 "text after a quoted deprecated: message is refused" "${PK}    deprecated: \"moved\" $EV\n"
sc_lock 1 "an unterminated quoted deprecated: message is refused" "${PK}    deprecated: \"moved $EV\n"
sc_lock 1 "a deprecated: block mapping is refused" "${PK}    deprecated:\n      resolution: {tarball: $EV}\n"
sc_lock 1 "an importer dependency named deprecated is scanned" "importers:\n  .:\n    dependencies:\n      deprecated:\n        specifier: $EV\n        version: $EV\n"
has "evil.example.com" "$OUT" "the importer dependency host is named"
sc_lock 1 "a top-level importer key named deprecated is scanned" "importers:\n  deprecated:\n    resolution: {tarball: $EV}\n"
sc_lock 1 "a tab-indented deprecated: line is scanned, not skipped" "${PK}\t\tdeprecated: see https://eslint.org/docs\n"
sc_lock 0 "a quoted deprecated: message with a link passes" "${PK}    resolution: {tarball: https://registry.npmjs.org/e.tgz}\n    deprecated: 'See https://eslint.org/docs: moved'\n"
sc_lock 0 "a double-quoted deprecated: message with a link passes" "${PK}    resolution: {tarball: https://registry.npmjs.org/e.tgz}\n    deprecated: \"See https://eslint.org/docs: moved\"\n"
sc_lock 0 "a block scalar deprecated: message followed by a resolution passes" "${PK}    deprecated: |\n      See https://eslint.org/docs\n\n      and https://nextjs.org/blog\n    resolution: {tarball: https://registry.npmjs.org/e.tgz}\n"
sc_lock 1 "a foreign tarball right after a block scalar deprecated: is refused" "${PK}    deprecated: |\n      See https://eslint.org/docs\n    resolution: {tarball: $EV}\n"
sc_lock 0 "a CRLF lockfile with a deprecated: link passes" "packages:\r\n  e@1.0.0:\r\n    resolution: {tarball: https://registry.npmjs.org/e.tgz}\r\n    deprecated: \"See https://eslint.org/docs\"\r\n"
sc_lock 1 "a CRLF lockfile with a foreign tarball is refused" "packages:\r\n  e@1.0.0:\r\n    resolution: {tarball: $EV}\r\n    deprecated: \"See https://eslint.org/docs\"\r\n"
# a deprecated:-looking line is a key only when no flow collection or quote is open, and pnpm plain scalars pass.
BS="\\\\"
RG="resolution: {tarball: https://registry.npmjs.org/e.tgz}"
sc_lock 1 "a deprecated: line inside a quoted multi-line flow mapping is refused" "${PK}    resolution: {integrity: sha512-x, tarball: \"https:${BS}/${BS}/${BS}\n    deprecated:x@evil.example.com/x.tgz\"\n    }\n"
sc_lock 1 "a flow mapping over three lines with deprecated: in the middle is refused" "${PK}    resolution: {integrity: sha512-x,\n    deprecated: foo,\n    tarball: $EV}\n"
sc_lock 1 "a multi-line single-quoted scalar hiding a deprecated: line is refused" "${PK}    note: 'abc\n    deprecated: ok\n    resolution: {tarball: $EV}'\n"
sc_lock 1 "a block-style resolution with a foreign tarball is refused" "${PK}    resolution:\n      integrity: sha512-x\n      tarball: $EV\n"
sc_lock 1 "escaped slashes hiding :// are refused" "${PK}    resolution: {tarball: \"https:${BS}/${BS}/evil.example.com/x.tgz\"}\n"
sc_lock 1 "a second top-level packages: key is refused" "packages:\n  a@1.0.0:\n    $RG\npackages:\n  b@1.0.0:\n    deprecated: see $EV\n"
sc_lock 1 "a fake packages: line inside a quote is refused" "importers:\n  .: \"x\npackages:\n  b@1.0.0:\n    deprecated: see $EV\n"
sc_lock 1 "a deprecated: key under snapshots: is scanned" "snapshots:\n  e@1.0.0:\n    deprecated: see $EV\n"
sc_lock 1 "a mapping after a deprecated: colon fails closed" "${PK}    deprecated: x: $EV\n"
for hdr in '|' '>' '|-' '|+' '|2'; do
  sc_lock 1 "a '$hdr' block scalar followed by a dedented foreign resolution is refused" "${PK}    deprecated: $hdr\n      See https://eslint.org/docs\n    resolution: {tarball: $EV}\n"
done
sc_lock 1 "a BOM lockfile with a foreign tarball is refused" "\xef\xbb\xbfpackages:\n  e@1.0.0:\n    resolution: {tarball: $EV}\n"
sc_lock 0 "a plain deprecated: message with [] and a link passes" "${PK}    $RG\n    deprecated: use foo[bar] instead, see https://example.com\n"
sc_lock 0 "a plain deprecated: message with {} passes" "${PK}    $RG\n    deprecated: use {foo} instead\n"
sc_lock 0 "a plain deprecated: message with backticks and {} passes" "${PK}    $RG\n    deprecated: use \`foo{}\`\n"
sc_lock 0 "a comment line holding a URL passes" "${PK}    # see https://evil.example.com/docs\n    $RG\n"
sc_lock 0 "a clean control passes" "${PK}    $RG\n    engines: {node: '>=12'}\n    cpu: [x64]\n    hasBin: true\n"
sc_lock 0 "a BOM lockfile with a deprecated: link passes" "\xef\xbb\xbfpackages:\n  e@1.0.0:\n    $RG\n    deprecated: see https://eslint.org/docs\n"
sc_lock 0 "a lockfile v6 layout with a real deprecation passes" "lockfileVersion: '6.0'\n\npackages:\n\n  /e@1.0.0:\n    resolution: {integrity: sha512-x}\n    engines: {node: '>=12'}\n    deprecated: This version has a security vulnerability. See https://github.com/x/y/security/advisories/GHSA-xxxx-xxxx-xxxx\n    dev: true\n\n  /f@2.0.0:\n    resolution: {integrity: sha512-y}\n    dev: true\n"
sc_lock 0 "a lockfile v9 layout with a real deprecation passes" "lockfileVersion: '9.0'\n\nimporters:\n\n  .:\n    dependencies:\n      e:\n        specifier: ^1.0.0\n        version: 1.0.0\n\npackages:\n\n  e@1.0.0:\n    resolution: {integrity: sha512-x}\n    deprecated: 'Moved to @x/e: see https://x.dev/migrate'\n\nsnapshots:\n\n  e@1.0.0: {}\n"

# pnpm writes a two-document lockfile: a leading ---, the packageManagerDependencies document, one more ---, then the project lockfile. Fixture: a real lockfile from the pinned pnpm, trimmed. Both documents go through every rule; any other layout is refused.
TWO="$REPO_ROOT/tests/fixtures/supply-chain/pnpm-two-doc.lock.yaml"
sc_file() { # sc_file <expected exit> <label> <lock content>
  printf '%s\n' "$3" > "$D/pnpm-lock.yaml"
  run "$D" check-supply-chain.sh
  check "$1" "$EC" "$2 ($OUT)"
}
BAD_ENTRY="  evil@1.0.0:\n    resolution: {tarball: $EV}"
sc_pnpm sc-two-doc
sc_file 0 "the real two-document pnpm lockfile passes" "$(cat "$TWO")"
sc_file 1 "a foreign tarball in document two is refused" "$(cat "$TWO"; printf '%b' "$BAD_ENTRY")"
has "evil.example.com" "$OUT" "document two: names the foreign host"
sc_file 1 "a foreign tarball in document one is refused" "$(E="$(printf '%b' "$BAD_ENTRY")" awk '{ print } /hasBin: true/ && !d { print ""; print ENVIRON["E"]; d = 1 }' "$TWO")"
has "evil.example.com" "$OUT" "document one: names the foreign host"
sc_file 1 "a second packages: key inside document one is refused" "$(awk '/^---$/ { n++ } n == 2 && !d { print "packages:"; print ""; d = 1 } { print }' "$TWO")"
has "second top-level packages: key" "$OUT" "second packages: key is named"
sc_file 1 "a second packages: key inside document two is refused" "$(cat "$TWO"; printf 'packages:\n')"
sc_file 1 "a third document is refused" "$(cat "$TWO"; printf -- '---\nlockfileVersion: %s\n' "'9.0'")"
has "document layout" "$OUT" "a third document names the layout and the fix"
has "pnpm install" "$OUT" "the layout message names the fix"
sc_file 1 "a document with no leading --- and a mid-file --- is refused" "$(awk '!(NR == 1 && /^---$/)' "$TWO")"
sc_file 1 "a --- with trailing text is refused" "$(sed 's/^---$/--- # x/' "$TWO")"
sc_file 1 "a document end marker is refused" "$(cat "$TWO"; printf '...\n')"
# in_pk <entries>: the fixture with the entries added to the end of document two's packages: section.
in_pk() { E="$(printf '%b' "$1")" awk '/^snapshots:/ { n++ } n == 2 && !d { print ENVIRON["E"]; print ""; d = 1 } { print }' "$TWO"; }
sc_file 1 "a column-0 --- inside a block scalar is a document break and counts as a third document" "$(in_pk '  x@1.0.0:\n    resolution: {integrity: sha512-x}\n    deprecated: |\n      first\n---\n      second')"
sc_file 0 "an indented --- inside a block scalar is text, not a document break" "$(in_pk "  x@1.0.0:\n    resolution: {integrity: sha512-x}\n    deprecated: |\n      first\n      ---\n      see https://eslint.org/docs\n")"
sc_file 1 "a foreign tarball after an indented --- in a block scalar is still refused" "$(in_pk "  x@1.0.0:\n    deprecated: |\n      first\n      ---\n  y@1.0.0:\n    resolution: {tarball: $EV}")"
sc_file 1 "reordered documents without a leading --- are refused" "$(awk '/^---$/ { n++; next } n == 2 { print }' "$TWO"; printf -- '---\n'; awk '/^---$/ { n++; next } n == 1 { print }' "$TWO")"
sc_file 0 "reordered documents behind a leading --- are accepted: both are scanned the same" "$(printf -- '---\n'; awk '/^---$/ { n++; next } n == 2 { print }' "$TWO"; printf -- '---\n'; awk '/^---$/ { n++; next } n == 1 { print }' "$TWO")"
sc_file 1 "a foreign tarball in the reordered first document is refused" "$(printf -- '---\n'; awk '/^---$/ { n++; next } n == 2 { print }' "$TWO"; printf '%b' "$BAD_ENTRY"; printf -- '\n---\n'; awk '/^---$/ { n++; next } n == 1 { print }' "$TWO")"
sc_file 0 "a leading --- on a single document passes" "$(printf -- '---\n'; awk '/^---$/ { n++; next } n == 2 { print }' "$TWO")"

# Format drift: the fixture is a real lockfile from the pinned pnpm. Bumping packageManager in a TS stack fails here until the fixture is regenerated from a real install with that pnpm (offline, no install).
PIN=$(awk '/^        version:/ { print $2; exit }' "$TWO")
for st in nextjs vite-react nestjs; do
  has "\"packageManager\": \"pnpm@$PIN\"" "$(cat "$SH/../$st/template/package.json")" "$st pins the pnpm that wrote tests/fixtures/supply-chain/pnpm-two-doc.lock.yaml (regenerate it with a real install when you bump the pin)"
done

D=$(fixture sc-py)
printf 'fastapi==0.1.0 \\\n    --hash=sha256:%s\n' "$(printf 'a%.0s' {1..64})" > "$D/requirements.txt"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain allows a hashed requirements.txt ($OUT)"
printf 'fastapi==0.1.0\n' > "$D/requirements.txt"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks a requirements.txt entry without hashes"
printf 'fastapi>=0.1\n' > "$D/requirements.txt"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks an unpinned requirements.txt entry"
printf 'fastapi==0.1.0 \\\n    --hash=sha256:%s\n' "$(printf 'a%.0s' {1..64})" > "$D/requirements.txt"
mkdir -p "$D/.github/workflows"
printf 'jobs:\n  a:\n    steps:\n      - run: pip install -r requirements.txt\n' > "$D/.github/workflows/ci.yml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks a CI pip install without --require-hashes"
printf 'jobs:\n  a:\n    steps:\n      - run: pip install --require-hashes -r requirements.txt\n' > "$D/.github/workflows/ci.yml"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain allows a CI pip install with --require-hashes ($OUT)"

D=$(fixture sc-dep)
mkdir -p "$D/.github"
cp "$SH/template-ci/github-ts/.github/dependabot.yml" "$D/.github/dependabot.yml"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain allows dependabot with a cooldown on every entry ($OUT)"
grep -v 'cooldown' "$SH/template-ci/github-ts/.github/dependabot.yml" > "$D/.github/dependabot.yml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks dependabot entries without a cooldown"
has "cooldown" "$OUT" "supply-chain names the cooldown"
for q in '"30"' "'30'" '30'; do
  sed "s/default-days: [0-9]*/default-days: $q/" "$SH/template-ci/github-ts/.github/dependabot.yml" > "$D/.github/dependabot.yml"
  run "$D" check-supply-chain.sh
  check 0 "$EC" "supply-chain accepts cooldown default-days: $q ($OUT)"
done
sed 's/default-days: [0-9]*/default-days: "3"/' "$SH/template-ci/github-ts/.github/dependabot.yml" > "$D/.github/dependabot.yml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks a quoted cooldown below the floor"
has "below the floor" "$OUT" "supply-chain reports the quoted cooldown value, not no cooldown"

sc_pnpm sc-scp
printf "packages:\n  a@1.0.0:\n    resolution: {repo: git@Evil.Example.com:u/r.git}\n" > "$D/pnpm-lock.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks an scp-style git host"
has "pnpm-lock.yaml:3" "$OUT" "supply-chain reports the line of a mixed-case host"
has "evil.example.com" "$OUT" "supply-chain names the scp host"

sc_pnpm sc-cmds
mkdir -p "$D/.github/workflows"
cmd_case() { # cmd_case <0|1> <command>
  printf 'jobs:\n  a:\n    steps:\n      - run: %s\n' "$2" > "$D/.github/workflows/ci.yml"
  run "$D" check-supply-chain.sh
  check "$1" "$EC" "supply-chain install command [$2] ($OUT)"
}
for c in 'pnpm --dir x install' 'pnpm -C web i' 'pnpm install --frozen-lockfile=false' 'pnpm install --no-frozen-lockfile' 'uv sync --frozen=false' 'pip install -r ./requirements.txt' 'pip install --requirement requirements.txt' 'pip install -rrequirements.txt' 'pnpm install && pnpm install --frozen-lockfile' 'uv pip install -r requirements.txt' 'python -m pip install -r requirements.txt'; do
  cmd_case 1 "$c"
done
for c in 'pnpm --dir x install --frozen-lockfile' 'pnpm install --frozen-lockfile=true' 'pip install --require-hashes -r ./requirements.txt' 'pip install --require-hashes --requirement requirements.txt' 'pip install -r requirements-dev.txt' 'uv sync --locked' 'uv pip install --require-hashes -r requirements.txt' 'npm ci' 'pnpm add -g foo' 'pnpm install --frozen-lockfile && pip install --require-hashes -r requirements.txt'; do
  cmd_case 0 "$c"
done

for form in 'strictDepBuilds: False' 'strictDepBuilds: FALSE' "strictDepBuilds: 'false'" '"minimumReleaseAgeExclude":' '"dangerouslyAllowAllBuilds": TRUE' '"ignoreScripts": false'; do
  sc_pnpm sc-yaml
  printf '%s\n' "$form" >> "$D/pnpm-workspace.yaml"
  run "$D" check-supply-chain.sh
  check 1 "$EC" "supply-chain blocks the YAML form [$form]"
done
sc_pnpm sc-crlf
sed 's/$/\r/' "$NEXT/pnpm-workspace.yaml" > "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain rejects a CRLF pnpm-workspace.yaml"
has "CRLF" "$OUT" "supply-chain says the file is CRLF"
D=$(fixture sc-subdir)
mkdir -p "$D/web"
printf '{}\n' > "$D/web/package.json"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain passes a root with only a subdirectory frontend ($OUT)"
has "web/package.json" "$OUT" "supply-chain prints that a subdirectory frontend is not checked"
D=$(fixture sc-nopy)
run "$D" check-supply-chain.sh
has "no requirements.txt" "$OUT" "supply-chain prints why the hashed-install check did not run"

D=$(fixture sc-cool)
mkdir -p "$D/.github"
for days in 0 3; do
  sed "s/default-days: [0-9]*/default-days: $days/" "$SH/template-ci/github-ts/.github/dependabot.yml" > "$D/.github/dependabot.yml"
  run "$D" check-supply-chain.sh
  check 1 "$EC" "supply-chain blocks a dependabot cooldown of $days days"
  has "default-days" "$OUT" "supply-chain names default-days"
done
sed "s/default-days: [0-9]*/default-days: 14/" "$SH/template-ci/github-ts/.github/dependabot.yml" > "$D/.github/dependabot.yml"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain allows a longer dependabot cooldown ($OUT)"

# ── check-workflows.sh ────────────────────────────────────────────────────────

SHA=$(printf 'b%.0s' {1..40})
wf() { # wf <name> <body>: a fixture with one workflow file
  D=$(fixture "$1")
  mkdir -p "$D/.github/workflows"
  printf '%s\n' "$2" > "$D/.github/workflows/ci.yml"
}
GOOD="name: ci
on: [pull_request]
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@$SHA # v1
        with:
          persist-credentials: false
      - run: echo hi"
wf wf-good "$GOOD"
run "$D" check-workflows.sh
check 0 "$EC" "workflows passes a hardened workflow ($OUT)"
wf wf-lr "${GOOD//echo hi/TC_LOCAL_RUN=1 pipx run diff-cover}"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks a pipeline that sets TC_LOCAL_RUN"
has "TC_LOCAL_RUN" "$OUT" "workflows names TC_LOCAL_RUN in the failure"
wf wf-lr-comment "$GOOD
# TC_LOCAL_RUN=1"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks TC_LOCAL_RUN even in a comment"
wf wf-tag "${GOOD//@$SHA # v1/@v4}"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks an action pinned to a tag"
has "40-character" "$OUT" "workflows says to pin a SHA"
wf wf-prt "${GOOD//\[pull_request\]/[pull_request_target]}"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks pull_request_target"
wf wf-noperm "${GOOD//permissions:
  contents: read
/}"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks a missing permissions block"
wf wf-write "${GOOD//contents: read/contents: write}"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks write permissions at the top level"
wf wf-inject "$GOOD
      - run: echo \${{ github.event.pull_request.title }}"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks event data inside a run script"
has "env:" "$OUT" "workflows says to pass event data through env"
wf wf-env "$GOOD
      - run: echo \"\$TITLE\"
        env:
          TITLE: \${{ github.event.pull_request.title }}"
run "$D" check-workflows.sh
check 0 "$EC" "workflows allows event data passed through env ($OUT)"
wf wf-persist "${GOOD//        with:
          persist-credentials: false
/}"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks a checkout that persists credentials"
wf wf-push "${GOOD//        with:
          persist-credentials: false
/}
      - run: git push"
run "$D" check-workflows.sh
check 0 "$EC" "workflows allows persisted credentials in a job that pushes ($OUT)"

az() { # az <name> <body>
  D=$(fixture "$1")
  printf '%s\n' "$2" > "$D/azure-pipelines.yml"
}
az az-good "steps:
  - checkout: self
    persistCredentials: false
  - script: echo hi"
run "$D" check-workflows.sh
check 0 "$EC" "workflows passes a hardened Azure pipeline ($OUT)"
az az-persist "steps:
  - checkout: self
    persistCredentials: true
  - script: echo hi"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks Azure persistCredentials: true"
az az-inject "steps:
  - script: echo \$(Build.SourceBranchName)"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks a branch name expanded in an Azure script"
az az-env "steps:
  - script: echo \"\$BRANCH\"
    env:
      BRANCH: \$(Build.SourceBranchName)"
run "$D" check-workflows.sh
check 0 "$EC" "workflows allows a branch name mapped through env ($OUT)"

wf wf-jobwa "$GOOD
  b:
    runs-on: ubuntu-latest
    permissions: write-all
    steps:
      - run: echo hi"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks job-level permissions: write-all"
has "write-all" "$OUT" "workflows names write-all"
for ctx in 'inputs.name' 'github.ref_name' 'github.head_ref' 'github.actor' 'steps.x.outputs.y'; do
  wf wf-ctx "$GOOD
      - run: echo \${{ $ctx }}"
  run "$D" check-workflows.sh
  check 1 "$EC" "workflows blocks \${{ $ctx }} inside run"
done
wf wf-gs "$GOOD
      - uses: actions/github-script@$SHA # v7
        with:
          script: |
            const t = '\${{ github.event.issue.title }}'"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks event data inside a github-script script"
wf wf-gs1 "$GOOD
      - uses: actions/github-script@$SHA # v7
        with:
          script: core.info('\${{ github.head_ref }}')"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks event data in a one-line github-script"
wf wf-gsok "$GOOD
      - uses: actions/github-script@$SHA # v7
        with:
          script: |
            core.info(process.env.TITLE)
        env:
          TITLE: \${{ github.event.issue.title }}"
run "$D" check-workflows.sh
check 0 "$EC" "workflows allows github-script that reads event data from env ($OUT)"
wf wf-quoted "${GOOD//        with:
          persist-credentials: false
/}"
sed -i.bak "s|uses: actions/checkout@|uses: \"actions/checkout@|; s|checkout@$SHA # v1|checkout@$SHA\" # v1|" "$D/.github/workflows/ci.yml"
rm -f "$D/.github/workflows/ci.yml.bak"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks a quoted checkout that persists credentials ($OUT)"
D=$(fixture wf-nofile)
run "$D" check-workflows.sh .github/workflows/none.yml
check 1 "$EC" "workflows rejects an argument that is not a file"
has "not a regular file" "$OUT" "workflows says the argument is not a file"
mkdir -p "$D/adir"
run "$D" check-workflows.sh adir
check 1 "$EC" "workflows rejects a directory argument"

az az-push-step "jobs:
  - job: a
    steps:
      - checkout: self
        persistCredentials: true
      - script: git push origin HEAD
  - job: b
    steps:
      - checkout: self
        persistCredentials: true
      - script: echo hi"
run "$D" check-workflows.sh
check 1 "$EC" "workflows keeps the Azure persistCredentials exemption to the job that pushes"
az az-push-ok "jobs:
  - job: a
    steps:
      - checkout: self
        persistCredentials: true
      - script: git push origin HEAD"
run "$D" check-workflows.sh
check 0 "$EC" "workflows allows persistCredentials in the job that pushes ($OUT)"
az az-push-before "jobs:
  - job: a
    steps:
      - script: git push origin HEAD
      - checkout: self
        persistCredentials: true"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks persistCredentials when the push comes before the checkout"
az az-inline "steps:
  - task: AzureCLI@2
    inputs:
      inlineScript: echo \$(Build.SourceBranch)"
run "$D" check-workflows.sh
check 1 "$EC" "workflows blocks a branch macro in an inlineScript"

# A GitHub workflow is judged by its content when its path is not under .github/workflows.
D=$(fixture wf-nopath)
printf 'on: [push]\npermissions: write-all\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n' > "$D/build.yml"
OUT=$(cd "$D" && bash "$SC/check-workflows.sh" build.yml 2>&1)
check 1 "$?" "workflows applies the GitHub rules to a workflow passed by a path outside .github/workflows ($OUT)"
has "write-all" "$OUT" "workflows reports write-all for a workflow outside .github/workflows"
D=$(fixture wf-composite)
mkdir -p "$D/.github/actions/x"
cat > "$D/.github/actions/x/action.yml" <<'EOF'
name: x
runs:
  using: composite
  steps:
    - run: echo "${{ github.event.issue.title }}"
      shell: bash
EOF
run "$D" check-workflows.sh
check 1 "$EC" "workflows checks composite actions by default ($OUT)"
has "action.yml" "$OUT" "workflows names the composite action file"
printf 'name: x\nruns:\n  using: composite\n  steps:\n    - run: echo hi\n      shell: bash\n' > "$D/.github/actions/x/action.yml"
run "$D" check-workflows.sh
check 0 "$EC" "workflows passes a clean composite action without a permissions block ($OUT)"

# A plain multi-line scalar after run: is still a script.
HEAD="${GOOD%      - run: echo hi}"
wfs() { # wfs <name> <steps>: the hardened header plus extra steps; @SHA@ becomes a pinned SHA
  local steps=${2//@SHA@/$SHA}
  wf "$1" "$HEAD$steps"
}
S_PLAIN=$(cat <<'EOF'
      - run: echo hi
          echo "${{ github.event.pull_request.title }}"
EOF
)
wfs wf-plain "$S_PLAIN"
run "$D" check-workflows.sh
check 1 "$EC" "workflows scans the continuation lines of a plain multi-line run value ($OUT)"
S_PLAIN_ENV=$(cat <<'EOF'
      - run: echo hi
        env:
          T: ${{ github.event.pull_request.title }}
EOF
)
wfs wf-plain-env "$S_PLAIN_ENV"
run "$D" check-workflows.sh
check 0 "$EC" "workflows allows event data under env: after a plain run value ($OUT)"
# github-script: the script key decides nothing by line order within the step.
S_GS_BEFORE=$(cat <<'EOF'
      - name: s
        with:
          script: |
            core.info("${{ github.event.pull_request.title }}")
        uses: actions/github-script@@SHA@ # v7
EOF
)
wfs wf-gs-before "$S_GS_BEFORE"
run "$D" check-workflows.sh
check 1 "$EC" "workflows scans github-script when script: comes before uses: ($OUT)"
S_GS_AFTER=$(cat <<'EOF'
      - uses: actions/github-script@@SHA@ # v7
        with:
          script: |
            core.info("${{ github.event.pull_request.title }}")
EOF
)
wfs wf-gs-after "$S_GS_AFTER"
run "$D" check-workflows.sh
check 1 "$EC" "workflows scans github-script when uses: comes first ($OUT)"
S_GS_OK=$(cat <<'EOF'
      - name: s
        with:
          script: |
            core.info("hi")
        uses: actions/github-script@@SHA@ # v7
      - run: echo "${{ github.event.number }}"
EOF
)
wfs wf-gs-ok "$S_GS_OK"
run "$D" check-workflows.sh
check 0 "$EC" "workflows passes a safe github-script step and a plain run after it ($OUT)"

# ── check-env-example.sh ──────────────────────────────────────────────────────

ee() { # ee <name> <example body> <source body>
  D=$(fixture "$1")
  mkdir -p "$D/src"
  printf '%s\n' "$2" > "$D/.env.example"
  printf '%s\n' "$3" > "$D/src/a.ts"
}
ee ee-good "API_URL=
# OPTIONAL_KEY=" "const a = process.env.API_URL; const b = process.env.OPTIONAL_KEY;"
run "$D" check-env-example.sh
check 0 "$EC" "env-example passes when the code and the example agree ($OUT)"
ee ee-missing "API_URL=" "const a = process.env.API_URL; const b = process.env.NEW_ONE;"
run "$D" check-env-example.sh
check 1 "$EC" "env-example blocks a variable the code reads that the example lacks"
has "NEW_ONE" "$OUT" "env-example names the missing variable"
ee ee-extra "API_URL=
STALE=" "const a = process.env.API_URL;"
run "$D" check-env-example.sh
check 1 "$EC" "env-example blocks an example key no code reads"
has "STALE" "$OUT" "env-example names the stale key"
ee ee-builtin "API_URL=" "const a = process.env.API_URL; const b = process.env.NODE_ENV;"
run "$D" check-env-example.sh
check 0 "$EC" "env-example ignores runtime-set names ($OUT)"
ee ee-real "API_URL=" "const a = process.env.API_URL; const b = process.env.SECRET_ONLY_HERE;"
printf 'SECRET_ONLY_HERE=1\n' > "$D/.env"
run "$D" check-env-example.sh
check 1 "$EC" "env-example never reads a real .env: a key only the .env has is still missing ($OUT)"
has "SECRET_ONLY_HERE" "$OUT" "env-example names the key the .env alone had"
ee ee-destr "API_URL=" "const { API_URL, OTHER_ONE: x = 'd' } = process.env;"
run "$D" check-env-example.sh
check 1 "$EC" "env-example reads a destructured process.env"
has "OTHER_ONE" "$OUT" "env-example names the destructured variable"
ee ee-destr-ml "API_URL=" "const {
  API_URL,
  MULTI_LINE,
} = process.env;"
run "$D" check-env-example.sh
check 1 "$EC" "env-example reads a multi-line destructured process.env"
has "MULTI_LINE" "$OUT" "env-example names the multi-line destructured variable"
ee ee-optional "API_URL=" "const a = process.env.API_URL; const b = process.env?.OPT_CHAIN;"
run "$D" check-env-example.sh
check 1 "$EC" "env-example reads optional chaining process.env?.X"
has "OPT_CHAIN" "$OUT" "env-example names the optional-chaining variable"
ee ee-pyspace "API_URL=" "import os
a = os.environ.get( \"API_URL\")
b = os.environ.get( \"PY_SPACED\")"
printf '%s\n' "$(cat "$D/src/a.ts")" > "$D/src/a.py"
rm "$D/src/a.ts"
run "$D" check-env-example.sh
check 1 "$EC" "env-example reads os.environ.get with a space after the paren"
has "PY_SPACED" "$OUT" "env-example names the spaced os.environ.get variable"
ee ee-export "export API_URL=
# export OPT_KEY =" "const a = process.env.API_URL; const b = process.env.OPT_KEY;"
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts export NAME= and NAME = lines ($OUT)"
ee ee-spaced-eq "API_URL = http://x" "const a = process.env.API_URL;"
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts NAME = value ($OUT)"
ee ee-scanned "API_URL=" "const a = process.env.API_URL;"
run "$D" check-env-example.sh
has "scanned src" "$OUT" "env-example prints the directories it scanned"
ee ee-outside "API_URL=" "const a = process.env.API_URL;"
mkdir -p "$D/server"
printf 'const x = process.env.SERVER_ONLY;\n' > "$D/server/index.ts"
run "$D" check-env-example.sh
check 0 "$EC" "env-example still passes when source sits outside the scanned directories ($OUT)"
has "source exists outside the scanned directories (server)" "$OUT" "env-example warns about source outside the scanned directories"
ee ee-aux "API_URL=" "const a = process.env.API_URL;"
mkdir -p "$D/test/api" "$D/tests" "$D/docs" "$D/scripts" "$D/.claude/hooks"
for x in test/api tests docs scripts .claude/hooks; do printf 'const y = 1;\n' > "$D/$x/a.ts"; done
run "$D" check-env-example.sh
check 0 "$EC" "env-example passes with test, tests, docs, scripts and .claude directories ($OUT)"
if [[ "$OUT" == *"outside the scanned"* ]]; then FAIL=$((FAIL + 1)); echo "FAIL: env-example warns about test, docs or scripts directories: $OUT"; else PASS=$((PASS + 1)); fi
D=$(fixture ee-none)
run "$D" check-env-example.sh
check 1 "$EC" "env-example blocks a missing .env.example"

# ── check-env-example.sh: adopted-project false positives and the cases that stay refused ──

eed() { # eed <name> <example body>: a fixture dir with a .env.example and no source yet
  D=$(fixture "$1")
  printf '%s\n' "$2" > "$D/.env.example"
}
wr() { # wr <relative path> <body>: writes one file into $D
  mkdir -p "$D/$(dirname "$1")"
  printf '%s\n' "$2" > "$D/$1"
}
eed ee-zod "DATABASE_URL=
JWT_SECRET="
wr src/config/schema.ts 'const schema = z.object({
  DATABASE_URL: z.string(),
  JWT_SECRET: z.string(),
});
export const config = schema.parse(process.env);'
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts keys read through a zod schema outside an env*.ts file ($OUT)"
eed ee-pydantic "DATABASE_URL=
JWT_SECRET="
wr src/core/config.py 'class Settings(BaseSettings):
    database_url: str
    jwt_secret: str = "x"'
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts keys read through lowercase pydantic fields ($OUT)"
eed ee-nest-config "DATABASE_URL="
wr src/a.ts 'const url = this.config.getOrThrow("DATABASE_URL");'
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts a key read through ConfigService.getOrThrow ($OUT)"
eed ee-stale-comment "API_URL=
STALE_C="
wr src/a.ts '// STALE_C was removed
const a = process.env.API_URL;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example still blocks a key that only a comment mentions"
has "STALE_C" "$OUT" "env-example names the key only a comment mentions"
eed ee-builtin-doc "NODE_ENV=development
PORT=3000
API_URL="
wr src/a.ts 'const a = process.env.API_URL; const b = process.env.NODE_ENV; const c = process.env.PORT;'
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts runtime-set names listed in .env.example ($OUT)"
eed ee-runtime "API_URL="
wr src/a.ts 'const a = process.env.API_URL; const p = process.env.PORT; const h = process.env.HOSTNAME; const v = process.env.VERCEL_URL; const n = process.env.npm_package_version; const f = process.env.NEXT_PHASE;'
wr src/b.py 'import os
x = os.environ.get("PYTHONPATH")
y = os.environ.get("VIRTUAL_ENV")'
run "$D" check-env-example.sh
check 1 "$EC" "env-example still refuses an unlisted read of a platform-provided name"
for n in PORT HOSTNAME VERCEL_URL npm_package_version NEXT_PHASE PYTHONPATH VIRTUAL_ENV; do
  has "reads $n " "$OUT" "env-example names the unlisted platform-provided read $n"
done
eed ee-runtime-listed "API_URL=
PORT=3000
HOSTNAME=
VERCEL_URL=
PYTHONPATH="
wr src/a.ts 'const a = process.env.API_URL;'
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts platform-provided names listed in .env.example that no code reads ($OUT)"
eed ee-near-builtin "API_URL="
wr src/a.ts 'const a = process.env.API_URL; const b = process.env.PORT_SECRET; const c = process.env.NODE_ENV_KEY; const d = process.env.VERCEL_TOKEN;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example runtime list is exact: PORT_SECRET, NODE_ENV_KEY and VERCEL_TOKEN stay refused"
has "PORT_SECRET" "$OUT" "env-example names PORT_SECRET"
has "NODE_ENV_KEY" "$OUT" "env-example names NODE_ENV_KEY"
has "VERCEL_TOKEN" "$OUT" "env-example names VERCEL_TOKEN"
eed ee-comments "API_URL="
wr src/a.ts '// reads process.env.IN_LINE_COMMENT
/**
 * Uses process.env.IN_BLOCK_COMMENT
 */
/* process.env.IN_ONE_LINE_BLOCK */
const a = process.env.API_URL;'
wr src/b.py '# os.environ.get("IN_PY_COMMENT")
x = 1'
run "$D" check-env-example.sh
check 0 "$EC" "env-example ignores a name that only a whole-line comment mentions ($OUT)"
eed ee-hide "API_URL="
wr src/a.ts '/* note */ const a = process.env.AFTER_ONE_LINE_BLOCK;
/*
 note
*/ const b = process.env.AFTER_BLOCK_CLOSE;
const u = "http://example.com" + process.env.AFTER_URL_SLASHES;
const t = 1; // trailing process.env.IN_TRAILING_COMMENT
// comment
const c = process.env.AFTER_LINE_COMMENT;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example probe: reads next to a comment are still refused"
for n in AFTER_ONE_LINE_BLOCK AFTER_BLOCK_CLOSE AFTER_URL_SLASHES IN_TRAILING_COMMENT AFTER_LINE_COMMENT; do
  has "reads $n " "$OUT" "env-example probe still names $n"
done
eed ee-testdirs "API_URL="
wr src/a.ts 'const a = process.env.API_URL;'
wr src/__tests__/x.ts 'process.env.IN_TESTS_DIR = "1";'
wr src/__mocks__/m.ts 'process.env.IN_MOCKS_DIR = "1";'
wr src/foo_test.py 'import os
os.environ.get("IN_UNDERSCORE_TEST")'
wr src/types.d.ts 'declare const x: typeof process.env.IN_DECLARATION;'
run "$D" check-env-example.sh
check 0 "$EC" "env-example ignores __tests__, __mocks__, *_test.py and .d.ts files ($OUT)"
eed ee-classvar "DATABASE_URL="
wr src/core/config.py 'class Settings(BaseSettings):
    DATABASE_URL: str = "x"
    API_V1_STR: ClassVar[str] = "/api"'
run "$D" check-env-example.sh
check 0 "$EC" "env-example does not treat a pydantic ClassVar constant as a variable ($OUT)"
eed ee-pyfield-true "DATABASE_URL="
wr src/core/config.py 'class Settings(BaseSettings):
    DATABASE_URL: str = "x"
    NEW_SECRET: str = ""'
run "$D" check-env-example.sh
check 1 "$EC" "env-example still blocks an unlisted uppercase pydantic field"
has "NEW_SECRET" "$OUT" "env-example names the unlisted pydantic field"
for st in "fastapi|src/api/a.py|import os; x = os.environ.get(\"UNDOC_FASTAPI\")" "nestjs|src/main.ts|const { UNDOC_NEST } = process.env;" "nextjs|src/app/page.tsx|const k = process.env.UNDOC_NEXT;" "vite-react|src/lib/a.ts|const k = import.meta.env.VITE_UNDOC_VITE;"; do
  IFS='|' read -r stk file body <<< "$st"
  eed "ee-true-$stk" "API_URL="
  wr "$file" "$body"
  run "$D" check-env-example.sh
  check 1 "$EC" "env-example refuses an undocumented read in a $stk source file"
  has "UNDOC_" "$OUT" "env-example names the undocumented $stk variable"
done
eed ee-mono-shared "API_URL="
wr backend/src/a.ts 'const a = process.env.API_URL;'
wr frontend/src/b.ts 'const b = import.meta.env.API_URL;'
run "$D" check-env-example.sh
check 0 "$EC" "env-example reads backend/ and frontend/ against the root .env.example ($OUT)"
has "scanned backend/src frontend/src" "$OUT" "env-example prints the monorepo directories it scanned"
wr backend/src/c.ts 'const c = process.env.MONO_NEW;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example refuses an undocumented read under backend/"
has "MONO_NEW" "$OUT" "env-example names the undocumented backend variable"
D=$(fixture ee-mono-own)
wr backend/.env.example 'API_URL='
wr frontend/.env.example 'VITE_X='
wr backend/src/a.ts 'const a = process.env.API_URL;'
wr frontend/src/b.ts 'const b = import.meta.env.VITE_X;'
run "$D" check-env-example.sh
check 0 "$EC" "env-example checks each of backend/ and frontend/ against its own .env.example ($OUT)"
wr frontend/src/c.ts 'const c = import.meta.env.VITE_NEW;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example refuses an undocumented read under frontend/ with its own example"
has "frontend/.env.example does not list it" "$OUT" "env-example names the frontend example to fix"
D=$(fixture ee-mono-outside)
wr .env.example 'API_URL='
wr backend/src/a.ts 'const a = process.env.API_URL;'
wr backend/main.py 'x = 1'
run "$D" check-env-example.sh
has "outside the scanned directories (backend)" "$OUT" "env-example still warns about code beside backend/src"
D=$(fixture ee-miss-fix)
wr src/a.ts 'const a = process.env.API_URL; const b = process.env.OTHER_ONE; const c = process.env.NODE_ENV;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example blocks a missing .env.example when the code reads variables"
has "Create it with: printf '%s=\\n' API_URL OTHER_ONE > .env.example" "$OUT" "env-example names the exact command that creates the missing .env.example"
D=$(fixture ee-miss-fix-empty)
wr src/a.ts 'const a = 1;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example blocks a missing .env.example when the code reads nothing"
has "Create it with: : > .env.example" "$OUT" "env-example names the command that creates an empty .env.example"
D=$(fixture ee-miss-mono)
wr backend/src/a.ts 'const a = process.env.API_URL;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example blocks a monorepo with no .env.example anywhere"
has "Create it with: printf '%s=\\n' API_URL > .env.example" "$OUT" "env-example names the root .env.example for a monorepo"

eed ee-cv-comment "DATABASE_URL="
wr src/core/config.py 'class Settings(BaseSettings):
    DATABASE_URL: str = "x"
    NEW_SECRET: str = ""  # ClassVar'
run "$D" check-env-example.sh
check 1 "$EC" "env-example refuses a pydantic field whose trailing comment says ClassVar"
has "NEW_SECRET" "$OUT" "env-example names the field with a ClassVar comment"
eed ee-cv-field "DATABASE_URL="
wr src/core/config.py 'class Settings(BaseSettings):
    DATABASE_URL: str = "x"
    NEW_S: str = Field("x", description="not a ClassVar")'
run "$D" check-env-example.sh
check 1 "$EC" "env-example refuses a pydantic field whose Field description says ClassVar"
has "NEW_S " "$OUT" "env-example names the field with a ClassVar description"
eed ee-cv-real "DATABASE_URL="
wr src/core/config.py 'class Settings(BaseSettings):
    DATABASE_URL: str = "x"
    X: ClassVar[str] = "a"
    Y: typing.ClassVar[str]
    Z:ClassVar[int] = 1'
run "$D" check-env-example.sh
check 0 "$EC" "env-example skips ClassVar and typing.ClassVar annotations ($OUT)"
eed ee-empty-list "DATABASE_URL="
wr src/core/config.py 'class Settings(BaseSettings):
    DATABASE_URL: str = "x"
    ORIGINS: list[str] = []'
run "$D" check-env-example.sh
check 0 "$EC" "env-example skips a field that defaults to an empty list ($OUT)"
wr src/core/config.py 'class Settings(BaseSettings):
    DATABASE_URL: str = "x"
    ORIGINS: list[str] = []  # from the environment
    OPTS: dict[str, str] = Field(default={})'
run "$D" check-env-example.sh
check 1 "$EC" "env-example refuses an empty-list field with a trailing comment, and a Field default"
has "ORIGINS" "$OUT" "env-example names the empty-list field with a trailing comment"
has "OPTS" "$OUT" "env-example names the Field(default={}) field"
eed ee-stale-case "URL=
API_URL="
wr src/a.ts 'const url = process.env.API_URL;'
run "$D" check-env-example.sh
check 1 "$EC" "env-example key URL is stale when code only has a variable named url"
has "sets URL but" "$OUT" "env-example names the stale key URL"
eed ee-stale-pyfield "URL=
API_URL="
wr src/a.ts 'const a = process.env.API_URL;'
wr src/core/config.py 'class Settings(BaseSettings):
    url: str = "x"'
run "$D" check-env-example.sh
check 0 "$EC" "env-example accepts key URL read through a lowercase pydantic field url ($OUT)"

# ── check-dockerfile.sh ───────────────────────────────────────────────────────

DIG=$(printf 'c%.0s' {1..64})
df() { # df <name> <body>
  D=$(fixture "$1")
  printf '%s\n' "$2" > "$D/Dockerfile"
}
GOODDF="FROM node:26-alpine@sha256:$DIG AS build
RUN echo build
FROM node:26-alpine@sha256:$DIG
USER 1000
CMD [\"node\"]"
df df-good "$GOODDF"
run "$D" check-dockerfile.sh
check 0 "$EC" "dockerfile passes a pinned non-root image ($OUT)"
df df-nodigest "${GOODDF//@sha256:$DIG/}"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks an image with no digest"
has "pinned by digest" "$OUT" "dockerfile says to pin a digest"
df df-latest "FROM node:latest@sha256:$DIG
USER 1000"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks :latest"
df df-root "${GOODDF//USER 1000/USER root}"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks USER root"
df df-nouser "${GOODDF//USER 1000/}"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks a final stage with no USER"
df df-add "${GOODDF//CMD/ADD https://example.com/x.tgz /x
CMD}"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks ADD from a URL"
df df-arg "ARG BASE=node:26-alpine@sha256:$DIG
FROM \${BASE}
USER 1000"
run "$D" check-dockerfile.sh
check 0 "$EC" "dockerfile resolves an ARG default that carries the digest ($OUT)"
df df-arg-bad "ARG BASE=node:26-alpine
FROM \${BASE}
USER 1000"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks an ARG default with no digest"
D=$(fixture df-none)
run "$D" check-dockerfile.sh
check 0 "$EC" "dockerfile passes when no Dockerfile exists ($OUT)"

df df-user00 "${GOODDF//USER 1000/USER 00}"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks USER 00"
df df-user0000 "${GOODDF//USER 1000/USER 0000:0}"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks USER 0000:0"
df df-addjson "${GOODDF//CMD/ADD [\"https://example.com/x.tgz\", \"/x\"]
CMD}"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks a JSON-form ADD from a URL"
df df-default "FROM \${IMG:-node:20}
USER 1000"
run "$D" check-dockerfile.sh
check 1 "$EC" "dockerfile blocks an ARG default form with no digest"
has "base image node:20 is not pinned" "$OUT" "dockerfile message names the resolved default image"
df df-default-ok "ARG IMG=node:26-alpine@sha256:$DIG
FROM \${IMG:-node:20}
USER 1000"
run "$D" check-dockerfile.sh
check 0 "$EC" "dockerfile uses the ARG value over its :- default ($OUT)"
df df-heredoc "FROM node:26-alpine@sha256:$DIG
RUN <<EOF
echo hello
FROM bogus-image
EOF
USER 1000"
run "$D" check-dockerfile.sh
check 0 "$EC" "dockerfile ignores a FROM inside a RUN heredoc ($OUT)"

# hadolint stubs: a failing stub fails the gate, and the gate strips every way to loosen it.
FAILHL="$T/failhl"
mkdir -p "$FAILHL"
printf '#!/bin/sh\necho "stub finding" >&2\nexit 1\n' > "$FAILHL/hadolint"
chmod +x "$FAILHL/hadolint"
df df-hlfail "$GOODDF"
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS PATH="$FAILHL:$PATH" bash "$SC/check-dockerfile.sh" 2>&1)
check 1 "$?" "dockerfile fails when hadolint reports a finding"
has "Fix them" "$OUT" "dockerfile says to fix hadolint findings"
SPYHL="$T/spyhl"
mkdir -p "$SPYHL"
cat > "$SPYHL/hadolint" <<'STUB'
#!/bin/sh
printf 'ARGS=%s IGN=%s THR=%s\n' "$*" "${HADOLINT_IGNORE:-none}" "${HADOLINT_FAILURE_THRESHOLD:-none}" > "$SPY_OUT"
exit 0
STUB
chmod +x "$SPYHL/hadolint"
df df-hlargs "$GOODDF"
printf 'ignored:\n  - DL3008\n' > "$D/.hadolint.yaml"
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS SPY_OUT="$T/spy.txt" HADOLINT_IGNORE=DL3008 HADOLINT_FAILURE_THRESHOLD=none PATH="$SPYHL:$PATH" bash "$SC/check-dockerfile.sh" 2>&1)
check 0 "$?" "dockerfile runs a clean stub ($OUT)"
SPY=$(cat "$T/spy.txt")
has "--disable-ignore-pragma" "$SPY" "dockerfile turns off inline ignore pragmas"
has "--config" "$SPY" "dockerfile passes its own hadolint config"
has "IGN=none" "$SPY" "dockerfile unsets HADOLINT_IGNORE"
has "THR=none" "$SPY" "dockerfile unsets HADOLINT_FAILURE_THRESHOLD"

# CI=false is not CI.
df df-cifalse "$GOODDF"
OUT=$(cd "$D" && env -u TF_BUILD -u GITHUB_ACTIONS CI=false PATH="/usr/bin:/bin" /bin/bash "$SC/check-dockerfile.sh" 2>&1)
check 0 "$?" "dockerfile treats CI=false as a local run ($OUT)"
OUT=$(cd "$D" && env -u TF_BUILD -u GITHUB_ACTIONS CI=false PATH="/usr/bin:/bin" /bin/bash "$SC/check-secret-scanner.sh" 2>&1)
check 0 "$?" "secret scanner treats CI=false as a local run ($OUT)"
OUT=$(cd "$D" && env -u TF_BUILD -u GITHUB_ACTIONS CI=true PATH="/usr/bin:/bin" /bin/bash "$SC/check-secret-scanner.sh" 2>&1)
check 1 "$?" "secret scanner fails in CI=true"
OUT=$(cd "$D" && env -u CI -u TF_BUILD GITHUB_ACTIONS=true PATH="/usr/bin:/bin" /bin/bash "$SC/check-secret-scanner.sh" 2>&1)
check 1 "$?" "secret scanner fails on GitHub Actions without gitleaks"
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS TF_BUILD=True PATH="/usr/bin:/bin" /bin/bash "$SC/check-secret-scanner.sh" 2>&1)
check 1 "$?" "secret scanner fails on Azure without gitleaks"

# hadolint absent: a local run warns and passes, a CI run fails.
df df-nohl "$GOODDF"
NOHL_PATH="/usr/bin:/bin"
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS PATH="$NOHL_PATH" /bin/bash "$SC/check-dockerfile.sh" 2>&1)
check 0 "$?" "dockerfile without hadolint passes locally ($OUT)"
has "WARNING" "$OUT" "dockerfile warns loudly when hadolint is missing"
has "brew install hadolint" "$OUT" "dockerfile names the install command"
OUT=$(cd "$D" && env CI=true PATH="$NOHL_PATH" /bin/bash "$SC/check-dockerfile.sh" 2>&1)
check 1 "$?" "dockerfile without hadolint fails in CI"
OUT=$(cd "$D" && env -u CI TF_BUILD=True PATH="$NOHL_PATH" /bin/bash "$SC/check-dockerfile.sh" 2>&1)
check 1 "$?" "dockerfile without hadolint fails on Azure"

# ── the real stack templates ──────────────────────────────────────────────────

for stack in nextjs nestjs vite-react fastapi; do
  TD="$SH/../$stack/template"
  [[ -f "$TD/Dockerfile" ]] || continue
  OUT=$(cd "$TD" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS PATH="$NOHL:$PATH" bash "$SC/check-dockerfile.sh" 2>&1)
  check 0 "$?" "dockerfile passes on the $stack template ($OUT)"
  if [[ -f "$TD/.env.example" ]]; then
    OUT=$(cd "$TD" && bash "$SC/check-env-example.sh" 2>&1)
    check 0 "$?" "env-example passes on the $stack template ($OUT)"
    if [[ "$OUT" == *"outside the scanned directories"* ]]; then FAIL=$((FAIL + 1)); echo "FAIL: env-example warns falsely on the $stack template: $OUT"; else PASS=$((PASS + 1)); fi
  fi
  if [[ -f "$TD/pnpm-workspace.yaml" ]]; then
    OUT=$(cd "$TD" && bash "$SC/check-supply-chain.sh" 2>&1)
    check 0 "$?" "supply-chain passes on the $stack template ($OUT)"
  fi
done

for ci in github-ts github-py; do
  W="$SH/template-ci/$ci/.github/workflows/ci.yml"
  OUT=$(bash "$SC/check-workflows.sh" "$W" 2>&1)
  check 0 "$?" "workflows passes on the $ci template ($OUT)"
done
for f in "$SH/template-ci/azure/azure-pipelines/templatecentral-gates.yml" "$SH/template-ci/azure-ts/azure-pipelines.yml" "$SH/template-ci/azure-py/azure-pipelines.yml"; do
  OUT=$(bash "$SC/check-workflows.sh" "$f" 2>&1)
  check 0 "$?" "workflows passes on $(basename "$(dirname "$f")")/$(basename "$f") ($OUT)"
done

# A workspace file over one pipe buffer with the setting on line 1 is still read: the match must not depend on the writer finishing.
sc_pnpm sc-big-excl
{ printf 'minimumReleaseAgeExclude:\n  - left-pad\n'; cat "$NEXT/pnpm-workspace.yaml"; for ((i = 0; i < 4000; i++)); do printf '# padding line number %05d to push the file past sixty-four kilobytes\n' "$i"; done; } > "$D/pnpm-workspace.yaml"
size=$(wc -c < "$D/pnpm-workspace.yaml" | tr -d ' ')
check 1 "$([ "$size" -gt 262144 ] && echo 1 || echo 0)" "big workspace fixture is over 256 KB ($size)"
run "$D" check-supply-chain.sh
check 1 "$EC" "supply-chain blocks minimumReleaseAgeExclude on line 1 of a big file"
has "minimumReleaseAgeExclude" "$OUT" "big file: names the exclude setting"

sc_pnpm sc-big-ok
{ cat "$NEXT/pnpm-workspace.yaml"; for ((i = 0; i < 4000; i++)); do printf '# padding line number %05d to push the file past sixty-four kilobytes\n' "$i"; done; } > "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain passes a big clean workspace file ($OUT)"

# A lockfile with many hosts: an allow-listed host is found whichever line it is on. The foreign-host case is a named clean control (the old code named it too, since nothing there reads a pipeline status); the allow-list cases below are the ones that fail on the old script.
sc_pnpm sc-big-hosts
{ for ((i = 0; i < 3000; i++)); do printf '  l%05d@1.0.0:\n    resolution: {tarball: https://registry.npmjs.org/l%05d.tgz}\n' "$i" "$i"; done; printf '  x@1.0.0:\n    resolution: {tarball: https://evil.example.com/x.tgz}\n'; } > "$D/pnpm-lock.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "control: supply-chain blocks a foreign host at the end of a big lockfile"
has "evil.example.com" "$OUT" "big lockfile: names the foreign host"
{ for ((i = 0; i < 6000; i++)); do printf 'host%05d.example.net\n' "$i"; done; printf 'evil.example.com\n'; } > "$D/.claude/registry-hosts.txt"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain finds a host at the end of a big allow-list ($OUT)"
{ printf 'evil.example.com\n'; for ((i = 0; i < 6000; i++)); do printf 'host%05d.example.net\n' "$i"; done; } > "$D/.claude/registry-hosts.txt"
run "$D" check-supply-chain.sh
check 0 "$EC" "supply-chain finds a host on line 1 of a big allow-list ($OUT)"

# ── minimumReleaseAgeExclude and .claude/release-age-exclude.txt ───────────
# scx <name> <exclude yaml> <list lines>: the seeded pnpm settings plus the exclude block and the seeded (empty) allow-list with the lines appended.
scx() {
  sc_pnpm "$1"
  printf '%s\n' "$2" >> "$D/pnpm-workspace.yaml"
  cp "$SH/template/.claude/release-age-exclude.txt" "$D/.claude/release-age-exclude.txt"
  if [ -n "${3-}" ]; then printf '%s\n' "$3" >> "$D/.claude/release-age-exclude.txt"; fi
}
sc_pnpm scx-clean
cp "$SH/template/.claude/release-age-exclude.txt" "$D/.claude/release-age-exclude.txt"
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: the seeded empty allow-list and no exclude passes ($OUT)"
check "" "$(grep -vE '^[[:space:]]*(#|$)' "$SH/template/.claude/release-age-exclude.txt")" "release-age: the seeded allow-list holds no entry"
scx scx-fresh 'minimumReleaseAgeExclude:
  - left-pad' ""
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: an entry is refused on a scaffold whose allow-list is empty"
has "left-pad" "$OUT" "release-age: names the refused entry"
has ".claude/release-age-exclude.txt" "$OUT" "release-age: names the allow-list file"
# The shapes a real project holds, each listed exactly: all pass.
many=""
list=""
for ((i = 1; i <= 25; i++)); do many="$many  - pkg-$i
"; list="$list""pkg-$i
"; done
scx scx-block "minimumReleaseAgeExclude:
${many}  - '@scope/quoted'
  # a comment between entries
  - \"dq@1.2.3\"
  - plain   # trailing comment" "${list}@scope/quoted
dq@1.2.3
plain"
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: a 29-entry block list with scoped, quoted, versioned and commented entries passes when listed ($OUT)"
scx scx-flow 'minimumReleaseAgeExclude: [a, "@s/b", '"'c@2.0.0-rc.1'"']' "a
@s/b
c@2.0.0-rc.1"
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: an inline list passes when listed ($OUT)"
scx scx-flow-empty 'minimumReleaseAgeExclude: []' ""
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: an empty list passes ($OUT)"
# One entry not listed, among many: refused and named, the listed ones are not.
scx scx-one-new "minimumReleaseAgeExclude:
${many}  - extra-one" "$list"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: one unlisted entry among 26 is refused"
has "extra-one" "$OUT" "release-age: names the unlisted entry"
case "$OUT" in *"'pkg-3'"*) check "no" "yes" "release-age: a listed entry is not named" ;; *) check "ok" "ok" "release-age: a listed entry is not named" ;; esac
# A version entry must equal the list line exactly: the bare name does not cover it.
scx scx-ver 'minimumReleaseAgeExclude:
  - a@1.2.3' "a"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: name@1.2.3 is not covered by the bare name in the list"
scx scx-ver2 'minimumReleaseAgeExclude:
  - a' "a@1.2.3"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: the bare name is not covered by name@1.2.3 in the list"
# Wildcards and ranges stay refused, in the yaml and also when listed.
for w in '*' '@scope/*' 'pkg-*' 'a?' 'a@^1.0.0' 'a@~1.2.3' 'a@1.x' 'a@>=1.0.0' 'a@1.2.3 || 2.0.0' 'a@latest'; do
  scx scx-wild "minimumReleaseAgeExclude:
  - '$w'" "$w"
  run "$D" check-supply-chain.sh
  check 1 "$EC" "release-age: '$w' is refused even when the allow-list lists it"
  has "exact package name" "$OUT" "release-age: '$w' says what is allowed"
done
scx scx-wild-list 'minimumReleaseAgeExclude:
  - a' "a
*"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a wildcard line in the allow-list is refused though the yaml entry is exact"
has "release-age-exclude.txt line" "$OUT" "release-age: names the bad allow-list line"
# Missing allow-list with an entry: fail closed and name the file.
scx scx-nolist 'minimumReleaseAgeExclude:
  - a' "a"
rm "$D/.claude/release-age-exclude.txt"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: an entry with no allow-list file is refused"
has "release-age-exclude.txt is missing" "$OUT" "release-age: names the missing file and the fix"
# Forms the check cannot read are refused, never skipped.
scx scx-scalar 'minimumReleaseAgeExclude: a' "a"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a scalar value is refused"
scx scx-dup 'minimumReleaseAgeExclude:
  - a
minimumReleaseAgeExclude:
  - b' "a
b"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: the key set twice is refused"
scx scx-indent 'foo:
  minimumReleaseAgeExclude:
    - a' "a"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: the key nested under another key is refused"
scx scx-flowmap '{minimumReleaseAgeExclude: [a]}' "a"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: the key inside a flow map is refused"
scx scx-nested 'minimumReleaseAgeExclude:
  - a
    continued' "a"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: an entry with a continuation line is refused"
# The key in the other two places pnpm reads it is refused, listed or not.
scx scx-pkgjson '' "a"
printf '{"name":"x","pnpm":{"minimumReleaseAgeExclude":["a"]}}\n' > "$D/package.json"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: the key in package.json is refused even when its entry is listed"
has "package.json" "$OUT" "release-age: names package.json and says to move the entries"
scx scx-npmrc '' "a"
printf 'minimum-release-age-exclude[]=a\n' > "$D/.npmrc"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: the key in .npmrc is refused even when its entry is listed"
has ".npmrc" "$OUT" "release-age: names .npmrc"
scx scx-npmrc-comment '' ""
printf '# minimum-release-age-exclude[]=a\n' > "$D/.npmrc"
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: a commented .npmrc line is not a setting ($OUT)"
# --list-excludes prints what the adopt step records, and refuses what it cannot.
scx scx-list "minimumReleaseAgeExclude:
${many}  - '@scope/quoted'" ""
OUT=$(cd "$D" && bash "$SC/check-supply-chain.sh" --list-excludes 2>&1)
EC=$?
check 0 "$EC" "release-age: --list-excludes exits 0 on exact entries"
check 26 "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "release-age: --list-excludes prints one line per entry"
has "@scope/quoted" "$OUT" "release-age: --list-excludes unquotes an entry"
scx scx-list-wild "minimumReleaseAgeExclude:
  - '*'" ""
OUT=$(cd "$D" && bash "$SC/check-supply-chain.sh" --list-excludes 2>&1)
EC=$?
check 1 "$EC" "release-age: --list-excludes refuses a wildcard"

# A top-level key must be one plain "Key:" line: an escaped, complex, merge or second-document key could hide the exclude key from the check. Each refusal below lists its entry, so only the key guard can refuse it.
scx scx-esc-x '"minimumReleaseAgeE\x78clude": [left-pad]' "left-pad"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: an \\x78-escaped exclude key is refused even with its entry listed ($OUT)"
has "Only plain letter keys" "$OUT" "release-age: the escaped key refusal names the shape"
scx scx-esc-41 '"minimumRelease\x41geExclude": [left-pad]' "left-pad"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: an \\x41-escaped exclude key is refused even with its entry listed ($OUT)"
scx scx-merge 'base: &a
  "minimumRelease\x41geExclude": ["*"]
<<: *a' ""
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a top-level merge key that pulls in an escaped exclude key is refused ($OUT)"
scx scx-complex '? "minimumRelease\x41geExclude"
: ["*"]' ""
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a complex ? key that holds an escaped exclude key is refused ($OUT)"
scx scx-doc2 'minimumReleaseAgeExclude: [left-pad]
---
foo: 1' "left-pad"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a second YAML document is refused ($OUT)"
scx scx-flowmap '{"minimumRelease\x41geExclude": [left-pad]}' "left-pad"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a top-level flow mapping with an escaped exclude key is refused ($OUT)"
scx scx-tab "foo$(printf '\t'): 1" ""
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a tab before the colon of a top-level key is refused ($OUT)"
scx scx-bom '# comment' ""
{ printf '\357\273\277# comment\n'; cat "$D/pnpm-workspace.yaml"; } > "$D/pw.new" && mv "$D/pw.new" "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a byte order mark at the start of the file is refused ($OUT)"
scx scx-digit-key 'store-dir2x: 1' ""
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a top-level key with a digit or hyphen is refused ($OUT)"
has 'the top-level key "store-dir2x: 1" is refused' "$OUT" "release-age: the refusal names the key"
has "Only plain letter keys" "$OUT" "release-age: the refusal says only plain letter keys are accepted"
# Value forms refused by the value check, not by the key guard.
scx scx-alias 'x: &x [left-pad]
minimumReleaseAgeExclude: *x' "left-pad"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: an alias value is refused ($OUT)"
scx scx-anchor 'minimumReleaseAgeExclude: &x [left-pad]' "left-pad"
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: an anchored list value is refused ($OUT)"
scx scx-sq "'minimumReleaseAgeExclude': ['*']" ""
run "$D" check-supply-chain.sh
check 1 "$EC" "release-age: a single-quoted key with a wildcard is refused ($OUT)"
scx scx-sq-ok "'minimumReleaseAgeExclude': [left-pad]" "left-pad"
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: control: a single-quoted key with a listed entry passes ($OUT)"
scx scx-normal "packages:
  - 'apps/*'
  - \"@scope/name\"
catalog:
  '@scope/name': ^1.0.0
  left-pad: 1.0.0
# a comment

minimumReleaseAgeExclude: [left-pad]" "left-pad"
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: control: packages, a catalog with scoped keys, comments and a listed entry pass ($OUT)"
sc_pnpm scx-lead
{ printf -- '---\n'; cat "$D/pnpm-workspace.yaml"; } > "$D/pw.new" && mv "$D/pw.new" "$D/pnpm-workspace.yaml"
run "$D" check-supply-chain.sh
check 0 "$EC" "release-age: control: one leading --- passes ($OUT)"
OUT=$(cd "$D" && bash "$SC/check-supply-chain.sh" --list-excludes 2>&1)
check 0 "$?" "release-age: --list-excludes accepts a clean workspace file"
scx scx-esc-le '"minimumReleaseAgeE\x78clude": [left-pad]' "left-pad"
OUT=$(cd "$D" && bash "$SC/check-supply-chain.sh" --list-excludes 2>&1)
check 1 "$?" "release-age: --list-excludes refuses an escaped key ($OUT)"

scx scx-crlf 'minimumReleaseAgeExclude: [left-pad]' "left-pad"
sed -i.bak 's/$/\r/' "$D/pnpm-workspace.yaml"; rm -f "$D/pnpm-workspace.yaml.bak"
OUT=$(cd "$D" && bash "$SC/check-supply-chain.sh" --list-excludes 2>&1)
check 1 "$?" "release-age: --list-excludes refuses a CRLF file ($OUT)"
has "CRLF" "$OUT" "release-age: --list-excludes names the CRLF problem"
scx scx-crlf-ok 'minimumReleaseAgeExclude: [left-pad]' "left-pad"
OUT=$(cd "$D" && bash "$SC/check-supply-chain.sh" --list-excludes 2>&1)
check 0 "$?" "release-age: control: --list-excludes accepts the same file with LF endings"
has "left-pad" "$OUT" "release-age: control: --list-excludes prints the entry"
echo "supply-chain.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
