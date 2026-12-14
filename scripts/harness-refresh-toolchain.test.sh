#!/usr/bin/env bash
# Behavioural test: a project with an older harness and none of the toolchain ends a harness-refresh.sh --apply with the tools configured.
# One ok/FAIL line per assertion. Run from the repo root; foreground only.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
SCRIPT="$ROOT/skills/migrate/general/harness-refresh.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/refreshtool.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
ok() { echo "ok   $1"; }
no() { echo "FAIL $1"; fail=1; }
has() { if grep -qF -- "$2" "$3" 2>/dev/null; then ok "$1"; else no "$1: [$2] not in $3"; fi; }
lacks() { if grep -qF -- "$2" "$3" 2>/dev/null; then no "$1: [$2] found in $3"; else ok "$1"; fi; }
mkdir -p "$T/bin" "$T/nodebin"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/$b"; chmod +x "$T/bin/$b"; done
ln -s "$(command -v node)" "$T/nodebin/node"
for c in python3 python3.14 python3.13 python3.12 python3.11; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c "import tomllib" >/dev/null 2>&1; then ln -s "$(command -v "$c")" "$T/nodebin/python3"; break; fi
done
[ -e "$T/nodebin/python3" ] || { echo "FAIL no python3 with tomllib (3.11+)"; exit 1; }
RUNPATH="$T/bin:$T/nodebin:/usr/bin:/bin"

# seed <dir> <stack>: a scaffolded project that is then cut back to an old harness with none of the toolchain
seed() {
  local d=$1 s=$2 p skill
  mkdir -p "$d"
  for p in base stack agents settings late; do TC_STACK=$s TC_PART=$p bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s part $p"; fail=1; return 1; }; done
  TC_STACK=$s TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s ci"; fail=1; return 1; }
  case "$s" in
    nextjs) echo 'export default {}' >"$d/next.config.ts" ;;
    vite-react) echo 'export default {}' >"$d/vite.config.ts" ;;
    nestjs) : ;;
    fastapi) echo 'fastapi' >"$d/requirements.txt" ;;
  esac
  printf '@AGENTS.md\n' >"$d/CLAUDE.md"
  case "$s" in fastapi) skill=api-verify ;; nestjs) skill=nest-verify ;; nextjs) skill=next-verify ;; *) skill=vite-verify ;; esac
  mkdir -p "$d/.claude/skills/$skill"; printf -- '---\nname: %s\n---\n' "$skill" >"$d/.claude/skills/$skill/SKILL.md"
  if [ "$s" = nextjs ]; then mkdir -p "$d/.claude/skills/next-migrate"; printf -- '---\nname: next-migrate\n---\n' >"$d/.claude/skills/next-migrate/SKILL.md"; fi
  TC_STACK=$s TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s manifest"; fail=1; return 1; }
  if [ "$s" = fastapi ]; then
    printf '[tool.ruff]\nline-length = 100\n\n[tool.ruff.lint]\nselect = ["E", "F"]\n' >"$d/pyproject.toml"
    printf 'fastapi\n' >"$d/requirements.txt"; printf 'ruff\n' >"$d/requirements-dev.txt"
    printf '{\n  "typeCheckingMode": "strict"\n}\n' >"$d/pyrightconfig.json"
  else
    printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "eslint": "9.0.0"\n  }\n}\n' >"$d/package.json"
    printf 'import js from "@eslint/js";\n\nexport default [\n  js.configs.recommended,\n];\n' >"$d/eslint.config.mjs"
    printf 'packages:\n  - "."\n\nminimumReleaseAgeExclude:\n  - some-pkg\n' >"$d/pnpm-workspace.yaml"
    rm -f "$d/knip.jsonc" "$d/scripts/check-route-logging.mjs"
  fi
  (cd "$d" && git init -q -b main && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm seed)
}
refresh() { local d=$1; PATH="$RUNPATH" bash "$SCRIPT" "$d" --apply --allow-dirty 2>&1; }

for st in nextjs vite-react nestjs; do
  echo "== $st"
  seed "$T/$st" "$st" || continue
  out=$(refresh "$T/$st")
  d=$T/$st
  has "$st: complexity rule applied (item 1)" "sonarjs" "$d/eslint.config.mjs"
  has "$st: knip declared (item 2)" '"knip"' "$d/package.json"
  has "$st: lefthook declared (item 2)" '"lefthook"' "$d/package.json"
  has "$st: prettier declared (item 2)" '"prettier"' "$d/package.json"
  has "$st: jscpd declared (item 2)" '"jscpd"' "$d/package.json"
  has "$st: knip config written (item 2)" '"entry"' "$d/knip.jsonc"
  has "$st: prepare script (item 2)" 'lefthook install' "$d/package.json"
  has "$st: lefthook allowBuilds decision (item 2)" 'lefthook: false' "$d/pnpm-workspace.yaml"
  has "$st: seeded scripts ignored by eslint (item 3)" 'check-comments' "$d/eslint.config.mjs"
  has "$st: plugin base copies ignored by eslint (item 3)" "'.claude/.harness-base/**'" "$d/eslint.config.mjs"
  lacks "$st: no directory glob over the seeded hooks (item 3)" "'.claude/hooks/**'" "$d/eslint.config.mjs"
  has "$st: minimumReleaseAge ordering (item 5)" 'minimumReleaseAge: ' "$d/pnpm-workspace.yaml"
  has "$st: release-age exclude recorded (item 5)" 'some-pkg' "$d/.claude/release-age-exclude.txt"
  case "$out" in *"Release-age exemption"*"some-pkg"*) ok "$st: output names the recorded exemption" ;; *) no "$st: output does not name the exemption" ;; esac
  out2=$(refresh "$d")
  c1=$(cat "$d/package.json" "$d/eslint.config.mjs" "$d/pnpm-workspace.yaml" "$d/.claude/release-age-exclude.txt" | cksum)
  out3=$(refresh "$d")
  c2=$(cat "$d/package.json" "$d/eslint.config.mjs" "$d/pnpm-workspace.yaml" "$d/.claude/release-age-exclude.txt" | cksum)
  if [ "$c1" = "$c2" ]; then ok "$st: a second refresh changes no byte"; else no "$st: second refresh changed files"; fi
  [ -n "$out2$out3" ] || true
done
has "nextjs: route logging check shipped (item 4)" 'route' "$T/nextjs/scripts/check-route-logging.mjs"
has "nextjs: route logging check recorded" 'scripts/check-route-logging.mjs' "$T/nextjs/.claude/harness.json"
if [ ! -e "$T/vite-react/scripts/check-route-logging.mjs" ]; then ok "vite-react: no route logging check"; else no "vite-react got check-route-logging.mjs"; fi

echo "== release age floor"
seed "$T/age" nextjs && printf 'minimumReleaseAge: 60\nallowBuilds:\n  sharp: true\n' >"$T/age/pnpm-workspace.yaml" && refresh "$T/age" >/dev/null
has "a release age under the floor is raised" 'minimumReleaseAge: 10080' "$T/age/pnpm-workspace.yaml"
has "allowBuilds keeps the project entry" 'sharp: true' "$T/age/pnpm-workspace.yaml"
has "allowBuilds gains lefthook" 'lefthook: false' "$T/age/pnpm-workspace.yaml"

echo "== package.json shapes (items 156, 157)"
# The toolchain part is run on its own: the adopt part that precedes it in a refresh has its own package.json rules.
TOOL="$ROOT/skills/migrate/general/refresh-toolchain.sh"; SHARED="$ROOT/skills/scaffold/shared"
toolchain() { PATH="$RUNPATH" bash "$TOOL" "$1" nextjs "$SHARED" 2>&1; }
mkdir -p "$T/bad"; printf '{ "name": "broken",\n  "devDependencies": {\n' >"$T/bad/package.json"; printf 'packages:\n  - "."\n' >"$T/bad/pnpm-workspace.yaml"
bad_sum=$(cksum <"$T/bad/package.json")
out=$(toolchain "$T/bad"); rc=$?
if [ "$rc" -eq 0 ]; then ok "unparseable package.json: the toolchain part exits 0"; else no "unparseable package.json: exit $rc: $out"; fi
if [ "$bad_sum" = "$(cksum <"$T/bad/package.json")" ]; then ok "unparseable package.json is left untouched"; else no "unparseable package.json was rewritten"; fi
case "$out" in *"package.json is not valid JSON"*"declare lefthook, prettier and knip"*) ok "unparseable package.json prints the manual step" ;; *) no "unparseable package.json: no NOTE in output: $out" ;; esac
case "$out" in *SyntaxError*) no "unparseable package.json leaks a raw SyntaxError: $out" ;; *) ok "unparseable package.json prints no raw SyntaxError" ;; esac
has "the rest of the toolchain still applies (pnpm-workspace.yaml)" 'lefthook: false' "$T/bad/pnpm-workspace.yaml"
mkdir -p "$T/uns"; printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "zod": "3.0.0",\n    "eslint": "9.0.0",\n    "axios": "1.0.0"\n  }\n}\n' >"$T/uns/package.json"
toolchain "$T/uns" >/dev/null
order=$(node -e 'console.log(Object.keys(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).devDependencies).join(","))' "$T/uns/package.json")
case "$order" in zod,eslint,axios,*) ok "unsorted devDependencies keep their order, new keys are appended" ;; *) no "devDependencies were reordered: $order" ;; esac
has "unsorted fixture still gains knip" '"knip"' "$T/uns/package.json"

echo "== fastapi"
seed "$T/fa" fastapi
out=$(refresh "$T/fa")
has "fastapi: complexity rule (item 1)" 'C901' "$T/fa/pyproject.toml"
has "fastapi: lefthook dev tool (item 2)" 'lefthook' "$T/fa/requirements-dev.txt"
has "fastapi: ruff excludes the seeded helpers (item 6)" 'scripts/check-comments.py' "$T/fa/pyproject.toml"
has "fastapi: ruff excludes py-env (item 6)" 'scripts/py-env.py' "$T/fa/pyproject.toml"
has "fastapi: ruff excludes the harness mirror (item 6)" '".claude/.harness-base"' "$T/fa/pyproject.toml"
has "fastapi: project line-length kept" 'line-length = 100' "$T/fa/pyproject.toml"
has "fastapi: pyright excludes the seeded helpers (item 6)" 'scripts/assertless_tests_py.py' "$T/fa/pyrightconfig.json"
has "fastapi: pyright strict kept" '"strict"' "$T/fa/pyrightconfig.json"
if python3 -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "$T/fa/pyproject.toml" 2>/dev/null || "$T/nodebin/python3" -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "$T/fa/pyproject.toml"; then ok "fastapi: pyproject.toml still parses"; else no "fastapi: pyproject.toml does not parse"; fi
c1=$(cat "$T/fa/pyproject.toml" "$T/fa/pyrightconfig.json" "$T/fa/requirements-dev.txt" | cksum)
refresh "$T/fa" >/dev/null
c2=$(cat "$T/fa/pyproject.toml" "$T/fa/pyrightconfig.json" "$T/fa/requirements-dev.txt" | cksum)
if [ "$c1" = "$c2" ]; then ok "fastapi: a second refresh changes no byte"; else no "fastapi: second refresh changed files"; fi

echo "== pyright exclude keeps the harness mirror out (item 164)"
mkdir -p "$T/pyx"; printf '{\n  "exclude": ["build"],\n  "typeCheckingMode": "strict"\n}\n' >"$T/pyx/pyrightconfig.json"
PATH="$RUNPATH" bash "$ROOT/skills/migrate/general/refresh-toolchain.sh" "$T/pyx" fastapi "$ROOT/skills/scaffold/shared" >/dev/null 2>&1
has "pyright: an explicit exclude gains the harness mirror" '.claude/.harness-base' "$T/pyx/pyrightconfig.json"
has "pyright: the project's own exclude entry is kept" '"build"' "$T/pyx/pyrightconfig.json"
has "pyright: a refreshed fastapi project excludes the harness mirror" '.claude/.harness-base' "$T/fa/pyrightconfig.json"

echo "== unsupported shape prints a manual step"
seed "$T/odd" nextjs
printf 'import js from "@eslint/js";\nexport default wrap(js.configs.recommended);\n' >"$T/odd/eslint.config.mjs"
out=$(refresh "$T/odd")
case "$out" in *"ignores: ['scripts/"*) ok "open shape: manual ignore note printed" ;; *) no "open shape: no manual ignore note" ;; esac

if [ "$fail" -eq 0 ]; then echo "all ok"; else echo "FAILED"; exit 1; fi
