#!/usr/bin/env bash
# Behavioural test: a project with an older harness and none of the toolchain ends a harness-refresh.sh --apply with the tools configured.
# One ok/FAIL line per assertion. Run from the repo root; foreground only.
set -u
HERE=${PC_SCRIPT_DIR:-$(cd "$(dirname "$0")" && pwd)}
ROOT=$(cd "$HERE/.." && pwd)
# shellcheck source=scripts/parallel-cases.sh
source "$HERE/parallel-cases.sh" || { echo "harness-refresh-toolchain.test: scripts/parallel-cases.sh missing" >&2; exit 2; }
PC_COUNT_LABEL=harness-refresh-toolchain.test
pc_chunked  # cuts this file at its #@pc-chunk markers and runs the pieces side by side
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
SCRIPT="$ROOT/skills/migrate/general/harness-refresh.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/refreshtool.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
ok() { echo "ok   $1"; }
eq() { if [ "$1" = "$2" ]; then ok "$3"; else no "$3: expected [$1] got [$2]"; fi; }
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
    mkdir -p "$d/src" "$d/test"; : >"$d/src/.keep"; : >"$d/test/.keep"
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

# The old hook manager's name is spelled in two halves so the skills lint (which greps skills/ only) is not the reason this file avoids it.
OLDHM="hus""ky"
TOOL="$ROOT/skills/migrate/general/refresh-toolchain.sh"; SHARED="$ROOT/skills/scaffold/shared"
toolchain() { PATH="$RUNPATH" bash "$TOOL" "$1" nextjs "$SHARED" 2>&1; }
PYT=$T/nodebin/python3
tomlq() { "$PYT" -I -c 'import sys,tomllib; d=tomllib.load(open(sys.argv[1],"rb")); print(eval(sys.argv[2]))' "$1" "$2" 2>&1; }
TPL=$ROOT/skills/scaffold/fastapi/template/pyproject.toml
mkdir -p "$T/stub"; printf '#!/usr/bin/env bash\nexit 0\n' >"$T/stub/complexipy"; chmod +x "$T/stub/complexipy"
gate() { (cd "$1" && env -u CI PATH="$T/stub:$T/nodebin:/usr/bin:/bin" bash scripts/check-py-sonar.sh 2>&1); }
RULE="  { rules: { 'sonarjs/cognitive-complexity': ['error', 15] } },"
tcfix() { # name, body [, stack]: a seeded project (nextjs unless a stack is given) whose eslint config is the given text
  seed "$T/$1" "${3:-nextjs}" && printf '%s\n' "$2" >"$T/$1/eslint.config.mjs"
}
untouched() { # name, label: the config is byte-identical after a refresh and the manual note is printed
  local before after o
  before=$(cksum <"$T/$1/eslint.config.mjs"); o=$(refresh "$T/$1"); after=$(cksum <"$T/$1/eslint.config.mjs")
  if [ "$before" = "$after" ]; then ok "$2: the config is not written"; else no "$2: the config was changed"; fi
  case "$o" in *"ignores: ['scripts/"*) ok "$2: the manual ignore note is printed" ;; *) no "$2: no manual ignore note: $o" ;; esac
}
stack_checks() { # <stack>: seed a project of that stack, refresh it three times and check each result
  local st=$1 d out out2 out3 c1 c2
  echo "== $st"
  seed "$T/$st" "$st" || return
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
}
#@pc-preamble-end
stack_checks nextjs
has "nextjs: route logging check shipped (item 4)" 'route' "$T/nextjs/scripts/check-route-logging.mjs"
has "nextjs: route logging check recorded" 'scripts/check-route-logging.mjs' "$T/nextjs/.claude/harness.json"

#@pc-chunk
stack_checks vite-react
if [ ! -e "$T/vite-react/scripts/check-route-logging.mjs" ]; then ok "vite-react: no route logging check"; else no "vite-react got check-route-logging.mjs"; fi

#@pc-chunk
stack_checks nestjs

#@pc-chunk
echo "== release age floor"
seed "$T/age" nextjs && printf 'minimumReleaseAge: 60\nallowBuilds:\n  sharp: true\n' >"$T/age/pnpm-workspace.yaml" && refresh "$T/age" >/dev/null
has "a release age under the floor is raised" 'minimumReleaseAge: 10080' "$T/age/pnpm-workspace.yaml"
has "allowBuilds keeps the project entry" 'sharp: true' "$T/age/pnpm-workspace.yaml"
has "allowBuilds gains lefthook" 'lefthook: false' "$T/age/pnpm-workspace.yaml"

#@pc-chunk
echo "== package.json shapes (items 156, 157)"
# The toolchain part is run on its own: the adopt part that precedes it in a refresh has its own package.json rules.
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
mkdir -p "$T/srt"; printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "axios": "1.0.0",\n    "eslint": "9.0.0",\n    "vitest": "3.0.0"\n  }\n}\n' >"$T/srt/package.json"
toolchain "$T/srt" >/dev/null
order=$(node -e 'console.log(Object.keys(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).devDependencies).join(","))' "$T/srt/package.json")
case "$order" in axios,eslint,knip,lefthook,prettier,vitest) ok "sorted devDependencies stay sorted after the new keys go in" ;; *) no "sorted devDependencies were left unsorted: $order" ;; esac

#@pc-chunk
echo "== eslint ignores that hide project code, and the old hook manager"
seed "$T/ign" nextjs
d=$T/ign
mkdir -p "$d/public" "$d/vendor-lib" "$d/.claude/hooks/local" "$d/backend/src" "$d/apps/web" "$d/packages/api"
echo 'var d = 1;' >"$d/backend/src/m.js"; echo 'var e = 1;' >"$d/apps/web/m.js"; echo 'var f = 1;' >"$d/packages/api/m.js"
echo 'var a = 1;' >"$d/public/app.js"; echo 'var b = 1;' >"$d/vendor-lib/x.js"; echo 'var c = 1;' >"$d/.claude/hooks/local/mine.js"
printf 'import js from "@eslint/js";\n\nexport default [\n  js.configs.recommended,\n  { ignores: [\n    "public/**",\n    ".claude/hooks/**",\n    "node_modules/**",\n    "src/**",\n    "backend/src/**",\n    "apps/web/**",\n    "packages/api/**",\n  ] },\n];\n' >"$d/eslint.config.mjs"
printf '{\n  "name": "fixture",\n  "scripts": {\n    "prepare": "%s install"\n  },\n  "devDependencies": {\n    "eslint": "9.0.0",\n    "%s": "9.1.0",\n    "lint-staged": "15.0.0"\n  },\n  "lint-staged": { "*.ts": "eslint" }\n}\n' "$OLDHM" "$OLDHM" >"$d/package.json"
printf '# Contributing\nRun the %s hook.\n' "$OLDHM" >"$d/CONTRIBUTING.md"
mkdir -p "$d/.$OLDHM"; echo 'npx lint-staged' >"$d/.$OLDHM/pre-commit"
(cd "$d" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm fixture)
out=$(toolchain "$d")
lacks "hooks glob narrowed: the directory glob is gone" "'.claude/hooks/**'" "$d/eslint.config.mjs"
lacks "hooks glob narrowed: no double-quoted glob left" '".claude/hooks/**"' "$d/eslint.config.mjs"
has "hooks glob narrowed: a seeded hook is named" ".claude/hooks/" "$d/eslint.config.mjs"
has "hooks glob narrowed: the base copies are ignored" "'.claude/.harness-base/**'" "$d/eslint.config.mjs"
lacks "hooks glob narrowed: the project hook stays linted" "local/mine.js" "$d/eslint.config.mjs"
case "$out" in *"Narrowed the ignore .claude/hooks/**"*) ok "narrowing is reported" ;; *) no "narrowing not reported: $out" ;; esac
has "other ignore recorded: public" "public" "$d/.claude/complexity-ignore-allow.txt"
af=$d/.claude/complexity-ignore-allow.txt
if grep -qxF 'public' "$af"; then ok "public is written as an exact line"; else no "public is not an exact line of the allow file"; fi
for e in src backend/src apps/web packages/api; do
  if grep -qxF -- "$e" "$af"; then no "$e was written to the allow file"; else ok "$e is not written to the allow file"; fi
  case "$out" in *"ignores $e ("*"project code"*) ok "$e is named as project code" ;; *) no "$e is not named: $out" ;; esac
done
case "$out" in *"public"*"complexity-ignore-allow.txt"*) ok "the allow entry is reported with the commit step" ;; *) no "allow entry not reported: $out" ;; esac
mkdir -p "$d/src/components/ui"; echo 'export const v = 1;' >"$d/src/components/ui/button.tsx"
printf 'export default [\n  { ignores: ["src/components/ui/**"] },\n];\n' >"$d/eslint.config.mjs"
(cd "$d" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm ui)
out2=$(toolchain "$d")
case "$out2" in *"it cannot be allow-listed"*) no "the vendor shadcn folder is flagged as project code: $out2" ;; *) ok "the vendor shadcn folder ignore is not flagged as project code" ;; esac
if grep -qxF 'src/components/ui' "$d/.claude/complexity-ignore-allow.txt"; then ok "src/components/ui is recorded in the allow file"; else no "src/components/ui not recorded"; fi
has "old hook manager: prepare moves to lefthook" 'lefthook install || true' "$d/package.json"
lacks "old hook manager: dependency removed" "\"$OLDHM\": \"9.1.0\"" "$d/package.json"
lacks "lint-staged dependency removed" '"lint-staged": "15.0.0"' "$d/package.json"
lacks "lint-staged key removed" '"*.ts": "eslint"' "$d/package.json"
case "$out" in *"CONTRIBUTING.md:2"*) ok "leftover doc reference listed" ;; *) no "doc reference not listed: $out" ;; esac
if [ -e "$d/.$OLDHM/pre-commit" ]; then ok "the old hook folder is not deleted"; else no "the old hook folder was deleted"; fi
c1=$(cat "$d/package.json" "$d/eslint.config.mjs" "$d/.claude/complexity-ignore-allow.txt" | cksum)
out2=$(toolchain "$d")
c2=$(cat "$d/package.json" "$d/eslint.config.mjs" "$d/.claude/complexity-ignore-allow.txt" | cksum)
if [ "$c1" = "$c2" ]; then ok "a second run changes no byte"; else no "second run changed files"; fi
case "$out2" in *"Narrowed"*|*"Moved off"*) no "second run repeats a report: $out2" ;; *) ok "a second run reports no change" ;; esac
#@pc-chunk
# lint-staged stays when something else runs it
seed "$T/ls" nextjs
printf '{\n  "name": "f",\n  "scripts": {\n    "prepare": "%s install",\n    "fmt": "lint-staged"\n  },\n  "devDependencies": {\n    "eslint": "9.0.0",\n    "%s": "9.1.0",\n    "lint-staged": "15.0.0"\n  }\n}\n' "$OLDHM" "$OLDHM" >"$T/ls/package.json"
out=$(toolchain "$T/ls")
has "lint-staged kept when a script runs it" '"lint-staged": "15.0.0"' "$T/ls/package.json"
case "$out" in *"lint-staged is kept"*) ok "kept lint-staged is reported" ;; *) no "kept lint-staged not reported: $out" ;; esac

# lint-staged stays when another CI system runs it
for ci in .gitlab-ci.yml Jenkinsfile .circleci/config.yml bitbucket-pipelines.yml; do
  n=$(printf '%s' "$ci" | tr -c '[:lower:]' '_')
  seed "$T/ci$n" nextjs
  printf '{\n  "name": "f",\n  "scripts": {\n    "prepare": "%s install"\n  },\n  "devDependencies": {\n    "eslint": "9.0.0",\n    "%s": "9.1.0",\n    "lint-staged": "15.0.0"\n  }\n}\n' "$OLDHM" "$OLDHM" >"$T/ci$n/package.json"
  mkdir -p "$T/ci$n/$(dirname "$ci")"; echo 'run: npx lint-staged' >"$T/ci$n/$ci"
  out=$(toolchain "$T/ci$n")
  has "lint-staged kept when $ci runs it" '"lint-staged": "15.0.0"' "$T/ci$n/package.json"
  case "$out" in *"lint-staged is kept: $ci"*) ok "$ci is named as the consumer" ;; *) no "$ci not named: $out" ;; esac
done
# the old manager held with no scripts at all: no empty scripts object is added
seed "$T/noscr" nextjs
printf '{\n  "name": "f",\n  "devDependencies": {\n    "%s": "9.1.0"\n  }\n}\n' "$OLDHM" >"$T/noscr/package.json"
toolchain "$T/noscr" >/dev/null
if node -e 'const p=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); process.exit(p.scripts && Object.keys(p.scripts).length===0 ? 1 : 0)' "$T/noscr/package.json"; then ok "no empty scripts object is added"; else no "an empty scripts object was added"; fi

#@pc-chunk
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

echo "== fastapi: seeded rule set, dev tools and tool config (adoption)"
miss=$("$PYT" -I - "$T/fa/pyproject.toml" "$TPL" <<'PY'
import sys, tomllib
mine = tomllib.load(open(sys.argv[1], "rb"))["tool"]["ruff"]["lint"]
want = tomllib.load(open(sys.argv[2], "rb"))["tool"]["ruff"]["lint"]["select"]
have = set(mine.get("select", [])) | set(mine.get("extend-select", []))
print(" ".join(c for c in want if not any(c == h or c.startswith(h) for h in have)))
PY
)
if [ -z "$miss" ]; then ok "fastapi: every seeded ruff rule is selected (extend-select form)"; else no "fastapi: rules missing after refresh: $miss"; fi
got=$(tomlq "$T/fa/pyproject.toml" 'd["tool"]["ruff"]["lint"]["select"]')
case "$got" in "['E', 'F'"*) ok "fastapi: project select kept" ;; *) no "fastapi: project select changed: $got" ;; esac
has "fastapi: tidy-imports table written" 'flake8-tidy-imports' "$T/fa/pyproject.toml"
has "fastapi: banned-api written" 'importlib.import_module' "$T/fa/pyproject.toml"
has "fastapi: pylint max-args written" 'max-args = 7' "$T/fa/pyproject.toml"
has "fastapi: test per-file-ignores written" 'S101' "$T/fa/pyproject.toml"
has "fastapi: pytest pythonpath written" 'pythonpath' "$T/fa/pyproject.toml"
has "fastapi: vulture config written" '[tool.vulture]' "$T/fa/pyproject.toml"
for dep in 'import-linter==2.17' 'vulture>=2.16' 'complexipy>=9.0.0' 'pytest-xdist>=3.8.0'; do has "fastapi: requirements-dev pins $dep" "$dep" "$T/fa/requirements-dev.txt"; done
case "$out" in *importlinter*) ok "fastapi: no src package, so no contract is invented and a NOTE says so" ;; *) no "fastapi: no importlinter NOTE: $out" ;; esac
# importlinter baseline: the seeded layer order cut to the layers present and to the order the imports already keep
mkdir -p "$T/ilA"; seed "$T/ilA" fastapi
rm -rf "$T/ilA/src"
for l in api core models database; do mkdir -p "$T/ilA/src/$l"; : >"$T/ilA/src/$l/__init__.py"; done
printf 'from models.m import X\n' >"$T/ilA/src/api/a.py"
printf 'import os\n' >"$T/ilA/src/core/cfg.py"
printf 'from core.cfg import Y\nfrom database.q import Z\n' >"$T/ilA/src/models/m.py"
out=$(refresh "$T/ilA")
has "fastapi: importlinter contract written" '[[tool.importlinter.contracts]]' "$T/ilA/pyproject.toml"
eq "['api', 'models', 'core']" "$(tomlq "$T/ilA/pyproject.toml" 'd["tool"]["importlinter"]["contracts"][0]["layers"]')" "fastapi: contract layers are the seeded order cut to the layers present, and an upward import drops its layer"
eq "['api', 'models', 'core']" "$(tomlq "$T/ilA/pyproject.toml" 'd["tool"]["importlinter"]["root_packages"]')" "fastapi: root_packages are the contract layers only"
if grep -q ignore_imports "$T/ilA/pyproject.toml"; then no "fastapi: ignore_imports written"; else ok "fastapi: no ignore_imports is ever written"; fi
c1=$(cksum <"$T/ilA/pyproject.toml"); refresh "$T/ilA" >/dev/null
if [ "$c1" = "$(cksum <"$T/ilA/pyproject.toml")" ]; then ok "fastapi: second refresh keeps the contract byte for byte"; else no "fastapi: second refresh changed the contract"; fi
# a core that imports api breaks api > core: core is left out, never ignored
mkdir -p "$T/ilB"; seed "$T/ilB" fastapi
rm -rf "$T/ilB/src"
for l in api core; do mkdir -p "$T/ilB/src/$l"; : >"$T/ilB/src/$l/__init__.py"; done
printf 'import core.cfg\n' >"$T/ilB/src/api/a.py"; printf 'from api.a import q\n' >"$T/ilB/src/core/cfg.py"
out=$(refresh "$T/ilB")
eq "['api']" "$(tomlq "$T/ilB/pyproject.toml" 'd["tool"]["importlinter"]["contracts"][0]["layers"]')" "fastapi: a layer the project already imports upward is left out of the contract"
case "$out" in *"covers only api"*) ok "fastapi: a one-layer contract says it is partial" ;; *) no "fastapi: no partial NOTE: $out" ;; esac
# indirect chain: core reaches api through a non-layer package (helpers), so core is left out; a namespace dir is never a layer but its NOTE is printed
mkdir -p "$T/ilC"; seed "$T/ilC" fastapi
rm -rf "$T/ilC/src"
for l in api models core helpers; do mkdir -p "$T/ilC/src/$l"; : >"$T/ilC/src/$l/__init__.py"; done
mkdir -p "$T/ilC/src/logic"; printf 'from api import a\n' >"$T/ilC/src/logic/l.py"
printf 'import models.m\n' >"$T/ilC/src/api/a.py"; printf 'import os\n' >"$T/ilC/src/models/m.py"
printf 'import helpers.h\n' >"$T/ilC/src/core/cfg.py"; printf 'from api.a import q\n' >"$T/ilC/src/helpers/h.py"
out=$(refresh "$T/ilC")
eq "['api', 'models']" "$(tomlq "$T/ilC/pyproject.toml" 'd["tool"]["importlinter"]["contracts"][0]["layers"]')" "fastapi: a layer that reaches a higher layer through a chain is left out"
case "$out" in *"src/logic has no __init__.py"*) ok "fastapi: a namespace package with a seeded layer name gets a NOTE" ;; *) no "fastapi: no namespace NOTE: $out" ;; esac
# relative imports: core/sub/s.py does "from ...helpers import h" (level 3 inside a subpackage resolves to the top-level package helpers), helpers imports api: core is left out
mkdir -p "$T/ilD"; seed "$T/ilD" fastapi
rm -rf "$T/ilD/src"
for l in api models core helpers; do mkdir -p "$T/ilD/src/$l"; : >"$T/ilD/src/$l/__init__.py"; done
mkdir -p "$T/ilD/src/core/sub"; : >"$T/ilD/src/core/sub/__init__.py"
printf 'from ...helpers import h\n' >"$T/ilD/src/core/sub/s.py"; printf 'from api.a import q\n' >"$T/ilD/src/helpers/h.py"
printf 'import models.m\n' >"$T/ilD/src/api/a.py"; printf 'import os\n' >"$T/ilD/src/models/m.py"
refresh "$T/ilD" >/dev/null
eq "['api', 'models']" "$(tomlq "$T/ilD/pyproject.toml" 'd["tool"]["importlinter"]["contracts"][0]["layers"]')" "fastapi: a relative import that leaves its package counts as a chain link"
# a flat app (modules under src/, no package): an empty package and a placeholder contract on it; a name the project already holds as a module is skipped
flatfx() { local d=$T/$1 f; shift; mkdir -p "$d"; seed "$d" fastapi; rm -rf "$d/src"; mkdir -p "$d/src"; for f in "$@"; do printf 'import os\n' >"$d/src/$f"; done; }
for row in "flat|core|app.py" "flatcore|utils|app.py core.py" "flatutils|constants|app.py core.py utils.py"; do
  IFS='|' read -r n want files <<<"$row"
  # shellcheck disable=SC2086 # the file list splits on spaces
  flatfx "$n" $files
  out=$(refresh "$T/$n")
  eq "['$want']" "$(tomlq "$T/$n/pyproject.toml" 'd["tool"]["importlinter"]["root_packages"]')" "fastapi: $n: the placeholder contract is on src/$want"
  if [ -f "$T/$n/src/$want/__init__.py" ] && [ ! -s "$T/$n/src/$want/__init__.py" ]; then ok "fastapi: $n: src/$want/__init__.py is an empty file"; else no "fastapi: $n: no empty src/$want/__init__.py"; fi
  case "$out" in *"flat app"*"src/$want/__init__.py"*"checks nothing yet"*) ok "fastapi: $n: the NOTE says the contract checks nothing yet" ;; *) no "fastapi: $n: no flat NOTE: $out" ;; esac
  c1=$(cksum <"$T/$n/pyproject.toml"); refresh "$T/$n" >/dev/null
  eq "$c1" "$(cksum <"$T/$n/pyproject.toml")" "fastapi: $n: a second refresh keeps the contract"
done
# a name the project root holds, or the project's python imports, is skipped too
flatfx flatroot app.py; mkdir -p "$T/flatroot/core"; : >"$T/flatroot/utils.py"
refresh "$T/flatroot" >/dev/null
eq constants "$(cd "$T/flatroot/src" && find . -name __init__.py | cut -d/ -f2)" "fastapi: flat: root names are taken"
flatfx flatdep app.py; python3 -m venv --without-pip "$T/flatdep/.venv"
: >"$(echo "$T"/flatdep/.venv/lib/python*/site-packages)/core.py"
refresh "$T/flatdep" >/dev/null
eq utils "$(cd "$T/flatdep/src" && find . -name __init__.py | cut -d/ -f2)" "fastapi: flat: an importable name is taken"
flatfx flatfull app.py core.py utils.py constants.py
out=$(refresh "$T/flatfull")
lacks "fastapi: every placeholder name taken: no contract" '[tool.importlinter]' "$T/flatfull/pyproject.toml"
case "$out" in *"by hand"*) ok "fastapi: every placeholder name taken: the NOTE says to add it by hand" ;; *) no "fastapi: no by-hand NOTE: $out" ;; esac
mkdir -p "$T/fb"; seed "$T/fb" fastapi
printf '[tool.ruff]\nline-length = 100\n\n[tool.ruff.lint]\nselect = ["E", "F"]\nignore = ["S101"]\n\n[tool.pytest.ini_options]\npythonpath = ["app"]\n\n[tool.pyright]\nvenvPath = "."\nvenv = ".env"\npythonVersion = "3.12"\n' >"$T/fb/pyproject.toml"
rm -f "$T/fb/pyrightconfig.json"
out=$(refresh "$T/fb")
has "fastapi: project pythonpath kept" 'pythonpath = ["app"]' "$T/fb/pyproject.toml"
has "fastapi: project ignore kept" 'ignore = ["S101"]' "$T/fb/pyproject.toml"
case "$out" in *"S101"*) ok "fastapi: project ignore of a seeded rule is reported" ;; *) no "fastapi: ignored seeded rule not reported: $out" ;; esac
has "fastapi: pyrightconfig written from [tool.pyright]" '"venv": ".env"' "$T/fb/pyrightconfig.json"
has "fastapi: pyrightconfig keeps the project python" '"pythonVersion": "3.12"' "$T/fb/pyrightconfig.json"
has "fastapi: pyrightconfig strict" '"strict"' "$T/fb/pyrightconfig.json"
has "fastapi: pyrightconfig gets the seeded excludes" 'scripts/assertless_tests_py.py' "$T/fb/pyrightconfig.json"
nohas() { if grep -qF -- "$2" "$3" 2>/dev/null; then no "$1: [$2] found in $3"; else ok "$1"; fi; }
nohas "fastapi: [tool.pyright] removed from pyproject.toml" 'tool.pyright' "$T/fb/pyproject.toml"
case "$out" in *" moved [tool.pyright]"*"Carried into the file: venvPath, venv, pythonVersion"*) ok "fastapi: NOTE names the table that moved and what was carried" ;; *) no "fastapi: no move NOTE: $out" ;; esac
# pyfx <name> <pyproject-content>: a seeded fastapi project with no pyrightconfig.json and that pyproject.toml
pyfx() { mkdir -p "$T/$1"; seed "$T/$1" fastapi; rm -f "$T/$1/pyrightconfig.json"; printf '%s' "$2" >"$T/$1/pyproject.toml"; }
RUFF=$'[tool.ruff]\nline-length = 100\n'
TBL=$'[tool.pyright]\nvenvPath = "."\nvenv = ".env"\n\n[tool.pyright.defineConstant]\nDEBUG = true\n'
POST=$'[tool.ruff.lint]\nselect = ["E", "F"]\n'
# every shape: the pyproject.toml after the refresh equals the one of the same file that never had the table (both refreshed)
same() { # same <name> <with-table> <reference>
  pyfx "$1-w" "$2"; pyfx "$1-r" "$3"; refresh "$T/$1-w" >/dev/null; refresh "$T/$1-r" >/dev/null
  eq "$(cksum <"$T/$1-r/pyproject.toml")" "$(cksum <"$T/$1-w/pyproject.toml")" "fastapi: $1: only the table's bytes are gone"
  c1=$(cat "$T/$1-w/pyproject.toml" "$T/$1-w/pyrightconfig.json" | cksum); out=$(refresh "$T/$1-w")
  eq "$c1" "$(cat "$T/$1-w/pyproject.toml" "$T/$1-w/pyrightconfig.json" | cksum)" "fastapi: $1: a second refresh changes nothing"
  case "$out" in *"[tool.pyright]"*) no "fastapi: $1: second refresh printed a pyright NOTE: $out" ;; *) ok "fastapi: $1: second refresh prints no pyright NOTE" ;; esac
}
same mid "$RUFF"$'\n'"$TBL"$'\n'"$POST" "$RUFF"$'\n'"$POST"
# table at EOF: refresh once without it (the toolchain edits land), append the table after n blank lines, refresh again; only the table and one separating blank line go
eofsame() { # eofsame <name> <base> <appended> <suffix that must remain after the base's refresh>
  pyfx "$1" "$2"; refresh "$T/$1" >/dev/null; cp "$T/$1/pyproject.toml" "$T/$1.base"; printf '%s' "$3" >>"$T/$1/pyproject.toml"; rm -f "$T/$1/pyrightconfig.json"; refresh "$T/$1" >/dev/null
  { cat "$T/$1.base"; printf '%s' "$4"; } >"$T/$1.want"
  eq "$(cksum <"$T/$1.want")" "$(cksum <"$T/$1/pyproject.toml")" "fastapi: $1: only the table and one separating blank line are gone"
  has "fastapi: $1: the file carries the project venv" '"venv": ".env"' "$T/$1/pyrightconfig.json"
}
eofsame eof "$RUFF"$'\n'"$POST" $'\n'"$TBL" ""
eofsame eof-blanks "$RUFF"$'\n'"$POST" $'\n\n\n'"$TBL" $'\n\n'
eofsame eof-crlf $'[tool.ruff]\r\nline-length = 100\r\n\r\n[tool.ruff.lint]\r\nselect = ["E", "F"]\r\n' $'\r\n[tool.pyright]\r\nvenv = ".env"\r\n' ""
same comment "$RUFF"$'\n'"$TBL"$'# ruff lint settings\n'"$POST" "$RUFF"$'\n# ruff lint settings\n'"$POST"
same comment-blank "$RUFF"$'\n'"$TBL"$'\n# ruff lint settings\n'"$POST" "$RUFF"$'\n# ruff lint settings\n'"$POST"
same array "$RUFF"$'\n'"$TBL"$'\n[[tool.mine.item]]\nname = "a"\n' "$RUFF"$'\n[[tool.mine.item]]\nname = "a"\n'
same multiline "$RUFF"$'\n[tool.pyright]\nvenv = ".env"\nexclude = [\n  "build",\n  # a comment inside\n  "dist",\n]\n\n'"$POST" "$RUFF"$'\n'"$POST"
same spaced "$RUFF"$'\n[ tool . pyright ]\nvenv = ".env"\n\n'"$POST" "$RUFF"$'\n'"$POST"
same indented "$RUFF"$'\n  [tool.pyright]\n  venv = ".env"\n\n'"$POST" "$RUFF"$'\n'"$POST"
same subonly "$RUFF"$'\n[tool.pyright.defineConstant]\nDEBUG = true\n\n'"$POST" "$RUFF"$'\n'"$POST"
# CRLF in the middle: line endings of every other line stay
same crlf-mid $'[tool.ruff]\r\nline-length = 100\r\n\r\n[tool.pyright]\r\nvenv = ".env"\r\n\r\n[tool.ruff.lint]\r\nselect = ["E"]\r\n' $'[tool.ruff]\r\nline-length = 100\r\n\r\n[tool.ruff.lint]\r\nselect = ["E"]\r\n'
# basic is never carried; ignore is never carried and the NOTE says so; other keys are named
pyfx basic $'[tool.pyright]\ntypeCheckingMode = "basic"\nignore = ["legacy"]\nreportMissingImports = false\nvenv = ".env"\n'
out=$(refresh "$T/basic")
has "fastapi: basic: the file is strict" '"strict"' "$T/basic/pyrightconfig.json"
nohas "fastapi: basic: no basic in the file" '"basic"' "$T/basic/pyrightconfig.json"
nohas "fastapi: ignore is not copied" 'legacy' "$T/basic/pyrightconfig.json"
case "$out" in *"removed [tool.pyright] from pyproject.toml"*) ok "fastapi: NOTE says removed (not moved) when keys were left behind" ;; *) no "fastapi: removed wording: $out" ;; esac
case "$out" in *" moved [tool.pyright]"*) no "fastapi: NOTE says moved while keys were left behind" ;; *) ok "fastapi: NOTE does not say moved while keys were left behind" ;; esac
case "$out" in *"Not carried over: typeCheckingMode, ignore, reportMissingImports"*) ok "fastapi: NOTE names typeCheckingMode, ignore and the other key as not carried" ;; *) no "fastapi: not-carried list: $out" ;; esac
# fail-safe: a pyright config the line parser cannot remove leaves pyproject.toml byte-identical, still overlays, and never says it moved
for shape in 'quoted|["tool"."pyright"]|["tool"."pyright"]\nvenv = ".env"\n' 'dotted|pyright.venv|[tool]\npyright.venv = ".env"\n' 'inline|pyright = {|[tool]\npyright = { venv = ".env" }\n' 'quotedhdr|["a/b"]|[tool.pyright]\nvenv = ".env"\n\n["a/b"]\nx = 1\n'; do
  n=${shape%%|*}; rest=${shape#*|}; mark=${rest%%|*}; body=$(printf '%b' "${rest#*|}")
  pyfx "fs-$n" "$RUFF"$'\n'"$body"; out=$(refresh "$T/fs-$n")
  has "fastapi: fail-safe $n: the file still carries the project venv" '"venv": ".env"' "$T/fs-$n/pyrightconfig.json"
  has "fastapi: fail-safe $n: the table is still in pyproject.toml" "$mark" "$T/fs-$n/pyproject.toml"
  case "$out" in *"left untouched"*"remove it by hand"*) ok "fastapi: fail-safe $n: NOTE says to remove it by hand" ;; *) no "fastapi: fail-safe $n: NOTE: $out" ;; esac
  case "$out" in *"moved [tool.pyright]"*) no "fastapi: fail-safe $n: NOTE claims a move" ;; *) ok "fastapi: fail-safe $n: NOTE claims no move" ;; esac
done
# invalid TOML with a pyright table: a NOTE, nothing written, nothing removed, the run still exits 0
pyfx bad $'[tool.pyright]\nvenv = \n'
before=$(cat "$T/bad/pyproject.toml"); out=$(refresh "$T/bad")
eq "$before" "$(cat "$T/bad/pyproject.toml")" "fastapi: invalid TOML: pyproject.toml untouched"
if [ -e "$T/bad/pyrightconfig.json" ]; then no "fastapi: invalid TOML: a file was written"; else ok "fastapi: invalid TOML: no file written"; fi
case "$out" in *"not valid TOML"*"nothing was written or removed"*) ok "fastapi: invalid TOML: NOTE printed" ;; *) no "fastapi: invalid TOML: $out" ;; esac
# invalid TOML with a quoted or spaced pyright header: the same NOTE, nothing written
bq=0
for hdr in '[tool."pyright"]' '[ tool . "pyright" ]'; do
  bq=$((bq + 1)); pyfx "badq$bq" "$hdr"$'\nvenv = \n'; before=$(cat "$T/badq$bq/pyproject.toml"); out=$(refresh "$T/badq$bq")
  if [ -e "$T/badq$bq/pyrightconfig.json" ]; then no "fastapi: invalid TOML $hdr: a file was written"; else ok "fastapi: invalid TOML $hdr: no file written"; fi
  eq "$before" "$(cat "$T/badq$bq/pyproject.toml")" "fastapi: invalid TOML $hdr: pyproject.toml untouched"
  case "$out" in *"not valid TOML"*) ok "fastapi: invalid TOML $hdr: NOTE printed" ;; *) no "fastapi: invalid TOML $hdr: $out" ;; esac
done
# a pyrightconfig.json that is a dangling symlink or a directory is no config: nothing written, the table stays, the NOTE names the path
for kind in symlink dir; do
  pyfx "nr-$kind" "$RUFF"$'\n'"$TBL"
  if [ "$kind" = symlink ]; then ln -s "$T/nowhere.json" "$T/nr-$kind/pyrightconfig.json"; else mkdir "$T/nr-$kind/pyrightconfig.json"; fi
  out=$(refresh "$T/nr-$kind")
  has "fastapi: $kind at pyrightconfig.json: the table stays" '[tool.pyright]' "$T/nr-$kind/pyproject.toml"
  case "$out" in *"pyrightconfig.json is not a regular file"*"nothing was written"*) ok "fastapi: $kind at pyrightconfig.json: NOTE names the path" ;; *) no "fastapi: $kind at pyrightconfig.json: $out" ;; esac
done
# a symlink to an existing regular file is no regular config either: the target stays byte-identical, the table stays, the NOTE names the path
pyfx nr-live "$RUFF"$'\n'"$TBL"; printf '{\n  "typeCheckingMode": "strict"\n}\n' >"$T/nr-live.target"; ln -s "$T/nr-live.target" "$T/nr-live/pyrightconfig.json"
want=$(cksum <"$T/nr-live.target"); out=$(refresh "$T/nr-live")
eq "$want" "$(cksum <"$T/nr-live.target")" "fastapi: symlink to a regular file: the target is byte-unchanged"
has "fastapi: symlink to a regular file: the table stays" '[tool.pyright]' "$T/nr-live/pyproject.toml"
case "$out" in *"/nr-live/pyrightconfig.json is not a regular file"*) ok "fastapi: symlink to a regular file: NOTE names the path" ;; *) no "fastapi: symlink to a regular file: $out" ;; esac
if [ -e "$T/nowhere.json" ]; then no "fastapi: the dangling link was written through"; else ok "fastapi: the dangling link was not written through"; fi
# a file already present beside a table: table removed, file kept as it was, NOTE
mkdir -p "$T/pf"; seed "$T/pf" fastapi
printf '[tool.ruff]\nline-length = 100\n\n[tool.pyright]\nvenv = ".other"\n' >"$T/pf/pyproject.toml"
out=$(refresh "$T/pf")
nohas "fastapi: file present: table removed" 'tool.pyright' "$T/pf/pyproject.toml"
nohas "fastapi: file present: file kept as it was" '.other' "$T/pf/pyrightconfig.json"
case "$out" in *"already exists and wins"*"the table was removed"*) ok "fastapi: file present: NOTE printed" ;; *) no "fastapi: file present: no NOTE: $out" ;; esac
mkdir -p "$T/fn"; seed "$T/fn" fastapi
rm -f "$T/fn/pyrightconfig.json"
out=$(refresh "$T/fn")
has "fastapi: neither pyrightconfig.json nor [tool.pyright]: the stack template's file is written" '"strict"' "$T/fn/pyrightconfig.json"
case "$out" in *"Wrote pyrightconfig.json from the stack template"*) ok "fastapi: neither: written from the template, said so" ;; *) no "fastapi: neither: no write line: $out" ;; esac
mkdir -p "$T/fd"; seed "$T/fd" fastapi
printf '[tool.ruff.lint]\nselect = ["E", "F"]\n\n[tool.ruff.lint.per-file-ignores]\n"scripts/*.py" = ["T201"]\n' >"$T/fd/pyproject.toml"
out=$(refresh "$T/fd")
has "fastapi: a project per-file-ignores table gains the test glob" '"test/**/*.py" = ["S101", "S105"]' "$T/fd/pyproject.toml"
has "fastapi: the project's own per-file glob is kept" '"scripts/*.py" = ["T201"]' "$T/fd/pyproject.toml"
mkdir -p "$T/fi"; seed "$T/fi" fastapi
printf '[tool.ruff.lint]\nselect = ["E", "F"]\nper-file-ignores = {"scripts/*.py" = ["T201"]}\n' >"$T/fi/pyproject.toml"
out=$(refresh "$T/fi")
case "$out" in *'"test/**/*.py" = ["S101", "S105"]'*) ok "fastapi: inline per-file-ignores NOTE gives the exact entry" ;; *) no "fastapi: NOTE lacks the exact entry: $out" ;; esac
mkdir -p "$T/fc"; seed "$T/fc" fastapi
printf '[tool.ruff.lint]\nselect = ["E"]\n' >"$T/fc/ruff.toml"
out=$(refresh "$T/fc")
if [ "$(cat "$T/fc/ruff.toml")" = '[tool.ruff.lint]
select = ["E"]' ]; then ok "fastapi: a project ruff.toml is not rewritten"; else no "fastapi: ruff.toml changed"; fi
case "$out" in *"ruff.toml"*) ok "fastapi: ruff.toml project gets a NOTE" ;; *) no "fastapi: no ruff.toml NOTE: $out" ;; esac
has "fastapi: requirements-dev still gains complexipy with ruff.toml" 'complexipy' "$T/fc/requirements-dev.txt"

has "pyright: a refreshed fastapi project excludes the harness mirror" '.claude/.harness-base' "$T/fa/pyrightconfig.json"
#@pc-chunk
# The py-sonar gate wants the exact codes in select or extend-select, so a project that selects "C" or "ALL" still gets them written, and the gate passes after the refresh.
for form in '"C"' '"ALL"' '"C9", "A001"'; do
  tag=$(printf '%s' "$form" | tr -dc 'A-Za-z0-9')
  mkdir -p "$T/fd$tag"; seed "$T/fd$tag" fastapi
  printf '[tool.ruff.lint]\nselect = ["E", %s]\n' "$form" >"$T/fd$tag/pyproject.toml"
  refresh "$T/fd$tag" >/dev/null
  codes=$(tomlq "$T/fd$tag/pyproject.toml" 'd["tool"]["ruff"]["lint"]["extend-select"]')
  case "$codes" in *"FIX001"*"ASYNC"*) ok "fastapi: select [$form] still gets the exact gate codes in extend-select" ;; *) no "fastapi: select [$form] extend-select lacks the gate codes: $codes" ;; esac
  gout=$(gate "$T/fd$tag"); grc=$?
  if [ "$grc" -eq 0 ]; then ok "fastapi: select [$form] refresh then the py-sonar gate passes"; else no "fastapi: select [$form] refresh then the gate exit $grc: $gout"; fi
done
mkdir -p "$T/fg"; seed "$T/fg" fastapi
printf '[tool.ruff.lint]\r\nselect = ["E", "F"]\r\n' >"$T/fg/pyproject.toml"
cp "$T/fg/pyproject.toml" "$T/fg.orig"
out=$(refresh "$T/fg")
if cmp -s "$T/fg/pyproject.toml" "$T/fg.orig"; then ok "fastapi: a CRLF pyproject.toml is left byte for byte"; else no "fastapi: the CRLF pyproject.toml changed"; fi
case "$out" in *"CRLF"*) ok "fastapi: a CRLF pyproject.toml gets a NOTE" ;; *) no "fastapi: no CRLF NOTE: $out" ;; esac
case "$out" in *"pyproject.toml has no [tool.ruff] table: add one"*) ok "fastapi: the exclude NOTE says the [tool.ruff] table is absent" ;; *) no "fastapi: exclude NOTE does not say the table is absent: $out" ;; esac
mkdir -p "$T/fs"; seed "$T/fs" fastapi
printf '[tool.ruff.lint]\nselect = ["E", "F"]\n' >"$T/fs/pyproject.toml"
refresh "$T/fs" >/dev/null
got=$(tomlq "$T/fs/pyproject.toml" 'd["tool"]["ruff"]["extend-exclude"]')
case "$got" in *"scripts/py-env.py"*) ok "fastapi: a [tool.ruff.lint]-only pyproject gets a [tool.ruff] table with the seeded helpers" ;; *) no "fastapi: [tool.ruff.lint] only, extend-exclude: $got" ;; esac
for form in 'commented|[tool.ruff] # project settings' 'spaced|[ tool.ruff ]'; do
  tag=${form%%|*}; head=${form#*|}
  mkdir -p "$T/fs$tag"; seed "$T/fs$tag" fastapi
  printf '%s\nline-length = 100\n\n[tool.ruff.lint]\nselect = ["E", "F"]\n' "$head" >"$T/fs$tag/pyproject.toml"
  refresh "$T/fs$tag" >/dev/null
  got=$(tomlq "$T/fs$tag/pyproject.toml" 'd["tool"]["ruff"]["extend-exclude"], d["tool"]["ruff"]["line-length"]')
  case "$got" in *"scripts/py-env.py"*"100"*) ok "fastapi: a $tag [tool.ruff] header is found and gains the seeded helpers" ;; *) no "fastapi: $tag header: $got" ;; esac
done
mkdir -p "$T/fsnote"; seed "$T/fsnote" fastapi
printf '# why these rules\n[tool.ruff.lint]\nselect = ["E", "F"]\n' >"$T/fsnote/pyproject.toml"
refresh "$T/fsnote" >/dev/null
got=$(grep -A1 -x '# why these rules' "$T/fsnote/pyproject.toml" | tail -1)
case "$got" in "[tool.ruff.lint]") ok "fastapi: a comment above the first ruff sub-table stays with it" ;; *) no "fastapi: comment now sits above: $got" ;; esac
mkdir -p "$T/fh"; seed "$T/fh" fastapi
printf '[project]\nname = "x"\nversion = "0.1.0"\n' >"$T/fh/pyproject.toml"
refresh "$T/fh" >/dev/null
codes=$(tomlq "$T/fh/pyproject.toml" 'd["tool"]["ruff"]["lint"]["extend-select"]')
case "$codes" in *"C901"*) ok "fastapi: a pyproject with no [tool.ruff] table gets extend-select" ;; *) no "fastapi: no [tool.ruff] table, extend-select: $codes" ;; esac
has "fastapi: the [project] table is kept" 'name = "x"' "$T/fh/pyproject.toml"

#@pc-chunk
echo "== pyright exclude keeps the harness mirror out (item 164)"
mkdir -p "$T/pyx"; printf '{\n  "exclude": ["build"],\n  "typeCheckingMode": "strict"\n}\n' >"$T/pyx/pyrightconfig.json"
PATH="$RUNPATH" bash "$ROOT/skills/migrate/general/refresh-toolchain.sh" "$T/pyx" fastapi "$ROOT/skills/scaffold/shared" >/dev/null 2>&1
has "pyright: an explicit exclude gains the harness mirror" '.claude/.harness-base' "$T/pyx/pyrightconfig.json"
has "pyright: the project's own exclude entry is kept" '"build"' "$T/pyx/pyrightconfig.json"

#@pc-chunk
echo "== unsupported shape prints a manual step"
seed "$T/odd" nextjs
printf 'import js from "@eslint/js";\nexport default wrap(js.configs.recommended);\n' >"$T/odd/eslint.config.mjs"
out=$(refresh "$T/odd")
case "$out" in *"ignores: ['scripts/"*) ok "open shape: manual ignore note printed" ;; *) no "open shape: no manual ignore note" ;; esac

#@pc-chunk
echo "== the adopt wrapper export (const tcConfig = [ ... ]; export default tcConfig;) gets the ignores only when it is unambiguous"
# Every fixture already holds the complexity rule, so only the ignores step touches the config.
tcfix tc-ok "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
$RULE
];

export default tcConfig;"
out=$(refresh "$T/tc-ok")
has "tcConfig wrapper: seeded scripts ignored" 'check-comments' "$T/tc-ok/eslint.config.mjs"
has "tcConfig wrapper: base copies ignored" "'.claude/.harness-base/**'" "$T/tc-ok/eslint.config.mjs"
if awk '/^const tcConfig = \[$/ { a = 1 } a && /check-comments/ { f = 1 } /^\];$/ { a = 0 } END { exit !f }' "$T/tc-ok/eslint.config.mjs"; then ok "tcConfig wrapper: the ignores sit inside the tcConfig array"; else no "tcConfig wrapper: the ignores are not inside the array"; fi
case "$out" in *"Added the ignores for the seeded harness files"*) ok "tcConfig wrapper: the edit is reported" ;; *) no "tcConfig wrapper: edit not reported: $out" ;; esac
c1=$(cksum <"$T/tc-ok/eslint.config.mjs"); refresh "$T/tc-ok" >/dev/null; c2=$(cksum <"$T/tc-ok/eslint.config.mjs")
if [ "$c1" = "$c2" ]; then ok "tcConfig wrapper: a second refresh changes no byte"; else no "tcConfig wrapper: second refresh changed the config"; fi

tcfix tc-two "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
$RULE
];
const tcConfig = [
  js.configs.recommended,
];

export default tcConfig;"
untouched tc-two "two tcConfig declarations"
tcfix tc-reassign "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
$RULE
];
tcConfig = [...tcConfig, { ignores: ['dist/**'] }];

export default tcConfig;"
untouched tc-reassign "a reassigned tcConfig"
tcfix tc-nolit "import js from \"@eslint/js\";

const tcConfig = build(js.configs.recommended,
$RULE
);

export default tcConfig;"
untouched tc-nolit "a tcConfig that is not an array literal"
tcfix tc-noexport "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
$RULE
];

export default [...tcConfig];"
untouched tc-noexport "a tcConfig that is not the default export"
# The old shape is unchanged: an array exported as the default still gets the ignores as the first element.
tcfix tc-old "import js from \"@eslint/js\";

export default [
  js.configs.recommended,
$RULE
];"
refresh "$T/tc-old" >/dev/null
has "old export default [ form: seeded scripts ignored" 'check-comments' "$T/tc-old/eslint.config.mjs"
if [ "$(sed -n '3p' "$T/tc-old/eslint.config.mjs")" = "export default [" ] && sed -n '4,5p' "$T/tc-old/eslint.config.mjs" | grep -q "ignores"; then ok "old export default [ form: ignores inserted right after the anchor"; else no "old export default [ form: no ignores block after the anchor"; fi

#@pc-chunk
echo "== the tcConfig wrapper on the other stacks"
for st in vite-react nestjs; do
  tcfix "tc-ok-$st" "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
$RULE
];

export default tcConfig;" "$st"
  out=$(refresh "$T/tc-ok-$st")
  has "$st tcConfig wrapper: seeded scripts ignored" 'check-comments' "$T/tc-ok-$st/eslint.config.mjs"
  if awk '/^const tcConfig = \[$/ { a = 1 } a && /check-comments/ { f = 1 } /^\];$/ { a = 0 } END { exit !f }' "$T/tc-ok-$st/eslint.config.mjs"; then ok "$st tcConfig wrapper: the ignores sit inside the array"; else no "$st tcConfig wrapper: the ignores are not inside the array"; fi
  c1=$(cksum <"$T/tc-ok-$st/eslint.config.mjs"); refresh "$T/tc-ok-$st" >/dev/null; c2=$(cksum <"$T/tc-ok-$st/eslint.config.mjs")
  if [ "$c1" = "$c2" ]; then ok "$st tcConfig wrapper: a second refresh changes no byte"; else no "$st tcConfig wrapper: second refresh changed the config"; fi
  tcfix "tc-let-$st" "import js from \"@eslint/js\";

let tcConfig = [
  js.configs.recommended,
$RULE
];

export default tcConfig;" "$st"
  untouched "tc-let-$st" "$st: a let tcConfig"
done

#@pc-chunk
echo "== the tcConfig anchor fails closed on a declaration it cannot trust"
tcfix tc-var "import js from \"@eslint/js\";

var tcConfig = [
  js.configs.recommended,
$RULE
];

export default tcConfig;"
untouched tc-var "a var tcConfig"
tcfix tc-crlf "x" nextjs
printf 'import js from "@eslint/js";\r\n\r\nconst tcConfig = [\r\n  js.configs.recommended,\r\n%s\r\n];\r\n\r\nexport default tcConfig;\r\n' "$RULE" >"$T/tc-crlf/eslint.config.mjs"
untouched tc-crlf "a CRLF tcConfig config"
tcfix tc-comment "import js from \"@eslint/js\";

/*
const tcConfig = [
*/
$RULE
export default tcConfig;"
untouched tc-comment "a tcConfig declaration inside a block comment"
tcfix tc-template "import js from \"@eslint/js\";

const doc = \`
const tcConfig = [
\`;
$RULE
export default tcConfig;"
untouched tc-template "a tcConfig declaration inside a template literal"
tcfix tc-nested-tpl "import js from \"@eslint/js\";

const doc = \`\${1 + 1} and
const tcConfig = [
\`;
$RULE
export default tcConfig;"
untouched tc-nested-tpl "a tcConfig declaration after an interpolation inside a template literal"
tcfix tc-prefix "/* header \"quote */
const s = \"it's \\\`x\\\`\";
const t2 = \`a \${s} b\`;
// a note with a ' quote
const tcConfig = [
  js.configs.recommended,
$RULE
];

export default tcConfig;"
refresh "$T/tc-prefix" >/dev/null
has "comments, strings and templates before the declaration do not hide it" 'check-comments' "$T/tc-prefix/eslint.config.mjs"
tcfix tc-nested-arr "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
  { files: ['**/*.ts'], rules: { x: [1, [2, 3]] } },
$RULE
];

export default tcConfig;"
refresh "$T/tc-nested-arr" >/dev/null
if [ "$(sed -n '3p' "$T/tc-nested-arr/eslint.config.mjs")" = "const tcConfig = [" ] && sed -n '4,5p' "$T/tc-nested-arr/eslint.config.mjs" | grep -q "ignores"; then ok "a nested array inside tcConfig: the ignores go right after the anchor"; else no "a nested array inside tcConfig: ignores misplaced"; fi
c1=$(cksum <"$T/tc-nested-arr/eslint.config.mjs"); refresh "$T/tc-nested-arr" >/dev/null; c2=$(cksum <"$T/tc-nested-arr/eslint.config.mjs")
if [ "$c1" = "$c2" ]; then ok "a nested array inside tcConfig: a second refresh changes no byte"; else no "a nested array inside tcConfig: second refresh changed the config"; fi
tcfix tc-str-bracket "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
  { name: 'a ] b', rules: {} },
$RULE
];

export default tcConfig;"
refresh "$T/tc-str-bracket" >/dev/null
if [ "$(sed -n '3p' "$T/tc-str-bracket/eslint.config.mjs")" = "const tcConfig = [" ] && sed -n '4,5p' "$T/tc-str-bracket/eslint.config.mjs" | grep -q "ignores"; then ok "a ] inside a string: the ignores still go right after the anchor"; else no "a ] inside a string: ignores misplaced"; fi
tcfix tc-str-name "import js from \"@eslint/js\";

// tcConfig is the list below ]
const tcConfig = [
  js.configs.recommended,
$RULE
];

export default tcConfig;"
untouched tc-str-name "tcConfig named in a comment"
tcfix tc-str-name2 "import js from \"@eslint/js\";

const tcConfig = [
  js.configs.recommended,
  { name: 'tcConfig ]' },
$RULE
];

export default tcConfig;"
untouched tc-str-name2 "tcConfig named in a string"

#@pc-chunk
echo "== the seeded-hook ignore NOTE is printed only for an ignore that is really missing"
# A config the refresh cannot edit (CRLF) falls back to the manual NOTE. A seeded hook it already ignores (single or double quotes) or that is gone from the project is not listed.
seed "$T/ig" nextjs
d=$T/ig
mkdir -p "$d/.claude/hooks"; : >"$d/.claude/hooks/kept-guard.js"
printf '.claude/hooks/kept-guard.js\n.claude/hooks/gone-guard.js\n.claude/hooks/new-guard.js\n' >>"$d/.claude/seeded-paths.txt"; : >"$d/.claude/hooks/new-guard.js"
printf 'import js from "@eslint/js";\r\n\r\nexport default [\r\n  js.configs.recommended,\r\n  { ignores: [".claude/hooks/kept-guard.js", ".claude/.harness-base/**"] },\r\n];\r\n' >"$d/eslint.config.mjs"
out=$(toolchain "$d")
case "$out" in *"new-guard.js"*"without it plain eslint"*) ok "ignore NOTE: a seeded hook with no ignore is listed" ;; *) no "ignore NOTE: the missing hook is not listed: $out" ;; esac
note=$(printf '%s\n' "$out" | grep "without it plain eslint")
case "$note" in *kept-guard.js*) no "ignore NOTE: a hook the config already ignores is listed again: $note" ;; *) ok "ignore NOTE: a double-quoted ignore counts as present" ;; esac
case "$note" in *gone-guard.js*) no "ignore NOTE: a hook that is gone from the project is listed: $note" ;; *) ok "ignore NOTE: a seeded hook absent from the project is not listed" ;; esac

#@pc-chunk
echo "== an existing lefthook range below the seeded min_version is raised"
# The seeded lefthook.yml sets min_version; a lock below it refuses the first commit. The version is read from the seeded file, so the expectation is read from it too.
MINV=$(sed -n 's/^min_version:[[:space:]]*\([0-9][0-9.]*\).*/\1/p' "$SHARED/template-ts/lefthook.yml" | head -n 1)
[ -n "$MINV" ] || no "the seeded lefthook.yml has no min_version"
lhver() { sed -n 's/^[[:space:]]*"lefthook":[[:space:]]*"\([^"]*\)".*/\1/p' "$1/package.json"; }
lhproj() { # name, range ("" = no lefthook): a project that holds the range and nothing else of the toolchain
  seed "$T/$1" nextjs
  if [ -n "$2" ]; then printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "eslint": "9.0.0",\n    "lefthook": "%s"\n  }\n}\n' "$2" >"$T/$1/package.json"; fi
}
lhproj lh-low "^2.2.0"
out=$(toolchain "$T/lh-low")
SEEDLH=$(sed -n 's/^[[:space:]]*"lefthook":[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT/skills/scaffold/nextjs/template/package.json" | head -n 1)
# the code raises to the seeded range when its floor meets min_version, else to ^min_version
case "$SEEDLH" in "^$MINV") WANTLH=$SEEDLH ;; *) WANTLH="^$MINV" ;; esac
eq "$WANTLH" "$(lhver "$T/lh-low")" "lefthook ^2.2.0 is raised to the seeded range (the seeded min_version floor)"
case "$out" in *"Raised lefthook from ^2.2.0"*"pnpm install"*) ok "the raise is said aloud with the pnpm install step" ;; *) no "no raise message: $out" ;; esac
before=$(cksum <"$T/lh-low/package.json"); toolchain "$T/lh-low" >/dev/null
eq "$before" "$(cksum <"$T/lh-low/package.json")" "a second run leaves the raised range alone"
# Ranges outside the allow-list stay untouched and each prints one NOTE naming the package, its range and the manual step.
probe() { # name, range, expected NOTE fragment ("" = a raise): the range is kept, the output carries the fragment
  lhproj "$1" "$2"; local o; o=$(toolchain "$T/$1")
  if [ -n "$3" ]; then
    eq "$2" "$(lhver "$T/$1")" "lefthook $2 is left untouched"
    case "$o" in *"NOTE: lefthook is declared as \"$2\""*"$3"*) ok "lefthook $2: NOTE with the manual step" ;; *) no "lefthook $2: no NOTE with [$3]: $o" ;; esac
  fi
}
probe lh-lt "<3.0.0" "not a single"
probe lh-x "2.x" "not a single"
probe lh-ws "workspace:*" "not a single"
probe lh-rc "^2.2.2-rc.1" "not a single"
probe lh-maj "^1.0.0" "on another major"
case "$(toolchain "$T/lh-maj")" in *"bump the major by hand"*"pnpm install"*) ok "another major: the NOTE says bump the major by hand" ;; *) no "no bump-the-major step" ;; esac
lhproj lh-tilde "~2.2.0"
out=$(toolchain "$T/lh-tilde")
eq "$WANTLH" "$(lhver "$T/lh-tilde")" "lefthook ~2.2.0 is raised"
case "$out" in *"The operator changes to ^ (a ~ range before)"*) ok "the raise says a ~ range became ^" ;; *) no "no operator note: $out" ;; esac
lhproj lh-high "^2.3.2"
out=$(toolchain "$T/lh-high")
eq "^2.3.2" "$(lhver "$T/lh-high")" "lefthook ^2.3.2 is left alone"
case "$out" in *"Raised lefthook"*) no "a range that meets min_version was reported raised: $out" ;; *) ok "no raise message for a range that meets min_version" ;; esac
lhproj lh-none ""
rm -f "$T/lh-none/package.json"; printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "eslint": "9.0.0"\n  }\n}\n' >"$T/lh-none/package.json"
toolchain "$T/lh-none" >/dev/null
eq "$(sed -n 's/^[[:space:]]*"lefthook":[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT/skills/scaffold/nextjs/template/package.json" | head -n 1)" "$(lhver "$T/lh-none")" "an absent lefthook gets the seeded range"
# The same rule covers every seeded package: prettier below the seeded floor is raised, one on another major is the project own choice and stays.
SEEDPR=$(sed -n 's/^[[:space:]]*"prettier":[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT/skills/scaffold/nextjs/template/package.json" | head -n 1)
seed "$T/pr-low" nextjs
printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "eslint": "9.0.0",\n    "prettier": "^3.0.0"\n  }\n}\n' >"$T/pr-low/package.json"
toolchain "$T/pr-low" >/dev/null
eq "$SEEDPR" "$(sed -n 's/^[[:space:]]*"prettier":[[:space:]]*"\([^"]*\)".*/\1/p' "$T/pr-low/package.json")" "prettier ^3.0.0 is raised to the seeded range"
seed "$T/pr-maj" nextjs
printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "eslint": "9.0.0",\n    "prettier": "^2.8.0"\n  }\n}\n' >"$T/pr-maj/package.json"
toolchain "$T/pr-maj" >/dev/null
eq "^2.8.0" "$(sed -n 's/^[[:space:]]*"prettier":[[:space:]]*"\([^"]*\)".*/\1/p' "$T/pr-maj/package.json")" "prettier on another major is left alone"
lhproj lh-dep "^2.2.0"
node -e 'const f=process.argv[1],p=JSON.parse(require("fs").readFileSync(f,"utf8"));p.dependencies={lefthook:p.devDependencies.lefthook};delete p.devDependencies.lefthook;require("fs").writeFileSync(f,JSON.stringify(p,null,2)+"\n")' "$T/lh-dep/package.json"
toolchain "$T/lh-dep" >/dev/null
eq "^$MINV" "$(lhver "$T/lh-dep")" "a lefthook held under dependencies is raised there"
case "$(cat "$T/lh-dep/package.json")" in *'"devDependencies": {}'*) no "an empty devDependencies block was added" ;; *) ok "raising under dependencies adds no empty devDependencies" ;; esac
seed "$T/lh-ap" nextjs
printf '{\n  "name": "fixture",\n  "scripts": {},\n  "devDependencies": {\n    "eslint": "9.0.0",\n    "lefthook": "^2.2.0"\n  }\n}\n' >"$T/lh-ap/package.json"
out=$(refresh "$T/lh-ap")
case "$out" in *"Run \`pnpm install\`"*) ok "the refresh NEXT list carries the pnpm install step" ;; *) no "no pnpm install step in NEXT: $out" ;; esac

# Adopt formatting: the eslint ignores this part appends are formatted with the project's own prettier, only the touched files, and only when it is installed
seed "$T/fmtA" nextjs
seed "$T/fmtB" nextjs
for n in fmtA fmtB; do
  printf 'import js from "@eslint/js";\n\nexport default [\n  js.configs.recommended,\n];\n' >"$T/$n/eslint.config.mjs"
  printf 'export default [];\n' >"$T/$n/layers.config.mjs"
  (cd "$T/$n" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm fmt)
done
mkdir -p "$T/fmtA/node_modules/.bin"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >>"$(dirname "$0")/../../.prettier-args"\nfor f in "$@"; do [ -f "$f" ] && sed "s/\x27/\\"/g" "$f" >"$f.t" && mv "$f.t" "$f"; done\nexit 0\n' >"$T/fmtA/node_modules/.bin/prettier"
chmod +x "$T/fmtA/node_modules/.bin/prettier"
out=$(toolchain "$T/fmtA")
has "format: the touched eslint config went through the project's prettier" "eslint.config.mjs" "$T/fmtA/.prettier-args"
lacks "format: single-quoted ignores are gone after prettier" "'.claude/.harness-base/**'" "$T/fmtA/eslint.config.mjs"
lacks "format: a file the step did not touch is not formatted" "layers.config.mjs" "$T/fmtA/.prettier-args"
case "$out" in *"Formatted with the project's prettier"*) ok "format: the run says it formatted" ;; *) no "format: no formatted line: $out" ;; esac
out=$(toolchain "$T/fmtB")
rc=$?
eq "0" "$rc" "format: no prettier installed still succeeds"
has "format: no prettier prints the exact command" "pnpm exec prettier --write" <(printf '%s\n' "$out")
has "format: no prettier still adds the ignores" "'.claude/.harness-base/**'" "$T/fmtB/eslint.config.mjs"

# A config that already ignores two seeded scripts (an older release listed those) still gets check-route-logging, so plain eslint does not lint it after a --take-seeded.
tcfix rl1 "export default [
  { ignores: ['scripts/{check-comments,duplicate-tests-ts}.mjs'] },
  { rules: { 'sonarjs/cognitive-complexity': ['error', 15] } },
];"
out=$(toolchain "$T/rl1")
has "seeded script missing from an existing ignore: check-route-logging is added" "check-route-logging" "$T/rl1/eslint.config.mjs"

#@pc-footer
exit $fail
