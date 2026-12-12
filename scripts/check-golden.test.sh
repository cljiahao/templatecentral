#!/usr/bin/env bash
# scripts/check-golden.test.sh — tests for scripts/check-golden.sh.
# Usage: bash scripts/check-golden.test.sh
set -uo pipefail
export TC_TEST=1

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK="${CHECK_GOLDEN:-$REPO_ROOT/scripts/check-golden.sh}"
COMBO=fastapi-azure
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "check-golden.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "check-golden.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/check-golden-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

PASS=0
FAIL=0

# scaffold_tree <stack> <ci> <out> — a project as the scaffold writes it: the fences plus the template trees.
scaffold_tree() {
  local ts=py ci_dir=azure
  case "$1" in nextjs | vite-react | nestjs) ts=ts ;; esac
  [[ "$2" == github ]] && ci_dir="github-$ts"
  python3 "$REPO_ROOT/scripts/extract-fences.py" --stack "$1" --ci "$2" --out "$3" > /dev/null 2>&1
  local d
  for d in "$REPO_ROOT/skills/scaffold/shared/template" "$REPO_ROOT/skills/scaffold/shared/template-$ts" \
    "$REPO_ROOT/skills/scaffold/shared/template-settings-$ts" "$REPO_ROOT/skills/scaffold/shared/template-late" \
    "$REPO_ROOT/skills/scaffold/shared/template-ci/$ci_dir" "$REPO_ROOT/skills/scaffold/$1/template" \
    "$REPO_ROOT/skills/scaffold/$1/template-agents" "$REPO_ROOT/skills/scaffold/shared/template-ci/$([[ "$2" == azure ]] && echo "azure-$ts" || echo none)"; do
    [[ -d "$d" ]] && cp -Rp "$d/." "$3/"
  done
  # a <name>.tmpl source is the project file <name>
  find "$3" -name '*.tmpl' | while IFS= read -r f; do mv -- "$f" "${f%.tmpl}"; done
  # a generated project carries a real name where the template holds a placeholder
  python3 - "$3" "$REPO_ROOT/tests/golden/placeholders.env" <<'PY'
import os, sys
root, env = sys.argv[1:]
values = dict(l.rstrip("\n").split("=", 1) for l in open(env, encoding="utf-8") if l.strip() and not l.startswith("#"))
for dp, _, fs in os.walk(root):
    for f in fs:
        full = os.path.join(dp, f)
        data = open(full, "rb").read()
        new = data
        for k, v in values.items():
            new = new.replace(("__TC_%s__" % k).encode(), v.encode())
        if new != data:
            open(full, "wb").write(new)
PY
}

STORE="$REPO_ROOT/scripts/golden-store.py"
REALVIEW="$T/realview"
python3 "$STORE" load "$REPO_ROOT/tests/golden" "$REALVIEW" || { echo "check-golden.test.sh: the real golden store is malformed" >&2; exit 2; }

fresh_golden() { # fresh_golden <name> — a writable copy of the real goldens
  mkdir -p "$T/$1"
  cp -R "$REPO_ROOT/tests/golden/files" "$T/$1/files"
  cp "$REPO_ROOT"/tests/golden/exceptions.txt "$REPO_ROOT"/tests/golden/placeholders.env "$T/$1/"
  echo "$T/$1"
}

# combo_edit <golden dir> <combo> <python> — run python on `entries` (the {path: sha} of one combo), then write the store back
combo_edit() {
  python3 - "$STORE" "$1" "$2" "$3" <<'PY'
import importlib.util, os, shutil, sys
spec = importlib.util.spec_from_file_location("gs", sys.argv[1])
gs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gs)
g, combo, code = sys.argv[2:5]
per = gs.load(g)
entries = per[combo]
exec(code)
shutil.rmtree(os.path.join(g, "files"))
new = {}
for c, paths in per.items():
    for path, sha in paths.items():
        new.setdefault(path, {})[c] = sha
for path, lines in new.items():
    dest = os.path.join(g, "files", gs.enc(path) + ".sha256")
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    open(dest, "w").write(gs.body(lines))
os.makedirs(os.path.join(g, "files"), exist_ok=True)
PY
}
# store_file <golden dir> <output path> — the store file of one output path
store_file() { python3 - "$STORE" "$2" <<'PY' | sed "s|^|$1/|"
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gs", sys.argv[1])
gs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gs)
print("files/" + gs.enc(sys.argv[2]) + ".sha256")
PY
}

# clean_tree_passes
g=$(fresh_golden clean)
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO"); ec=$?
check 0 "$ec" "clean_tree_passes: exit"
check "OK $COMBO" "$(grep '^OK' <<< "$out")" "clean_tree_passes: OK line"

# changed_byte_fails
g=$(fresh_golden changed)
target=$(sed -n 2p "$REALVIEW/$COMBO.sha256" | sed 's/^[^ ]*  //')
combo_edit "$g" "$COMBO" 'entries["'"$target"'"] = ("0" if entries["'"$target"'"][0] != "0" else "f") + entries["'"$target"'"][1:]'
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO"); ec=$?
check 1 "$ec" "changed_byte_fails: exit"
check "MISMATCH $COMBO $target" "$(grep '^MISMATCH' <<< "$out" | head -1)" "changed_byte_fails: MISMATCH line"

# exception_suppresses
printf '%s %s # test\n' "$COMBO" "$target" >> "$g/exceptions.txt"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO"); ec=$?
check 0 "$ec" "exception_suppresses: exit"
# Start from the real exceptions (it lists the generated facts file, which has no golden line), then add only the wildcard line.
cp "$REPO_ROOT/tests/golden/exceptions.txt" "$g/exceptions.txt"
check 0 "$(grep -cF "$target" "$g/exceptions.txt")" "exception_suppresses: the real exceptions do not already list the target"
printf '* %s # test\n' "$target" >> "$g/exceptions.txt"
bash "$CHECK" --golden-dir "$g" "$COMBO" > /dev/null; check 0 $? "exception_suppresses: wildcard combo"

# missing_file_fails (golden lists a path the tree does not produce)
g=$(fresh_golden missing)
combo_edit "$g" "$COMBO" 'entries["no/such/file.txt"] = "'"$(printf x | shasum -a 256 | cut -d' ' -f1)"'"'
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO"); ec=$?
check 1 "$ec" "missing_file_fails: exit"
check "MISSING $COMBO no/such/file.txt" "$(grep '^MISSING' <<< "$out")" "missing_file_fails: MISSING line"

# extra_file_fails (tree produces a path the golden lacks)
g=$(fresh_golden extra)
combo_edit "$g" "$COMBO" 'del entries["'"$target"'"]'
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO"); ec=$?
check 1 "$ec" "extra_file_fails: exit"
check "EXTRA $COMBO $target" "$(grep '^EXTRA' <<< "$out")" "extra_file_fails: EXTRA line"

# all 8 combos pass on the real goldens
out=$(bash "$CHECK"); ec=$?
check 0 "$ec" "all_combos: exit"
check "check-golden: 8/8 combos OK" "$(tail -1 <<< "$out")" "all_combos: summary"

# --from-templates fails loudly while a combo has no template trees
mkdir -p "$T/emptysk"
TC_SCAFFOLD_DIR="$T/emptysk" bash "$CHECK" --from-templates "$COMBO" > /dev/null 2>&1; ec=$?
if [[ $ec -ne 0 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: from_templates_without_trees should fail"; fi

# --from-templates passes for every path the template trees hold, and says how many that is
out=$(bash "$CHECK" --from-templates); ec=$?
check 0 "$ec" "from_templates_passes_for_moved_paths: exit"
check "check-golden: 8/8 combos OK" "$(tail -1 <<< "$out")" "from_templates_passes_for_moved_paths: summary"
case "$(grep "^OK $COMBO" <<< "$out")" in *"golden paths templated"*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: from_templates_reports_coverage [$out]" ;; esac

# deleting a template file fails --from-templates on its own (COUNT), and so does an emptied manifest
rm -rf "$T/sk-del"; mkdir -p "$T/sk-del"; cp -R "$REPO_ROOT/skills/scaffold/shared" "$T/sk-del/shared"
rm "$T/sk-del/shared/template/.claude/regen-harness.sh"
out=$(TC_SCAFFOLD_DIR="$T/sk-del" bash "$CHECK" --from-templates "$COMBO"); ec=$?
check 1 "$ec" "from_templates_deleted_template_fails: exit"
case "$out" in *"COUNT $COMBO templated "*" expected "*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: from_templates_deleted_template_fails: no COUNT line [$out]" ;; esac
rm -rf "$T/sk-del/shared/template.manifest"
TC_SCAFFOLD_DIR="$T/sk-del" bash "$CHECK" --from-templates "$COMBO" > /dev/null 2>&1; check 1 $? "from_templates_missing_manifest_fails"

# a templated path that exceptions.txt lists still counts as templated (no false COUNT failure)
g=$(fresh_golden excount); printf '* .gitleaks.toml # test\n' >> "$g/exceptions.txt"
bash "$CHECK" --golden-dir "$g" --from-templates "$COMBO" > /dev/null 2>&1; check 0 $? "from_templates_excepted_templated_path_counts"

# placeholders.env: the last line counts even without a trailing newline
rm -rf "$T/sk-ph"; mkdir -p "$T/sk-ph"; cp -R "$REPO_ROOT/skills/scaffold/shared" "$T/sk-ph/shared"
python3 - "$T/sk-ph/shared/template/.gitleaks.toml" <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
assert "useDefault" in t
open(p, "w").write(t.replace("useDefault", "__TC_FOO__", 1))
PY
g=$(fresh_golden ph); printf 'PROJECT_TITLE=[Project Name]\nFOO=useDefault' > "$g/placeholders.env"
TC_SCAFFOLD_DIR="$T/sk-ph" bash "$CHECK" --golden-dir "$g" --from-templates "$COMBO" > /dev/null 2>&1; check 0 $? "placeholders_env_last_line_without_newline_is_read"

# extractor failure: its stderr is shown when it fails
printf '#!/usr/bin/env bash\necho "extractor exploded" >&2\nexit 2\n' > "$T/stub-extract.sh"
out=$(TC_EXTRACT="bash $T/stub-extract.sh" bash "$CHECK" "$COMBO" 2>&1); ec=$?
check 1 "$ec" "extractor_failure_exits_1"
case "$out" in *"extractor exploded"*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: extractor_stderr_is_printed [$out]" ;; esac

# compare crash: a compare_tree crash is a failure even when the lines printed before it are all excepted
mkdir -p "$T/fakepy"
cat > "$T/fakepy/python3" <<SH
#!/usr/bin/env bash
if [[ "\$1" == "-" ]]; then
  src=\$(cat)
  if grep -q 'def golden_paths' <<<"\$src"; then printf 'MISSING fastapi-github .gitleaks.toml\n'; echo Traceback >&2; exit 3; fi
  exec $(command -v python3) - "\${@:2}" <<<"\$src"
fi
exec $(command -v python3) "\$@"
SH
chmod +x "$T/fakepy/python3"
g=$(fresh_golden crash); printf '* .gitleaks.toml # test\n' >> "$g/exceptions.txt"
scaffold_tree fastapi github "$T/ctree"
PATH="$T/fakepy:$PATH" bash "$CHECK" --golden-dir "$g" --tree "$T/ctree" fastapi-github > /dev/null 2>&1; check 1 $? "tree_crash_with_excepted_report_fails"

# empty option values: an empty --tree or --golden-dir value is a usage error, not a silent fall back to fence mode
bash "$CHECK" --tree "" "$COMBO" > /dev/null 2>&1; check 2 $? "empty_tree_value_exits_2"
bash "$CHECK" --golden-dir "" "$COMBO" > /dev/null 2>&1; check 2 $? "empty_golden_dir_value_exits_2"

# real exception: a real exception inside compare_tree, after an excepted MISSING line, must not end in OK
scaffold_tree fastapi github "$T/xtree"
rm "$T/xtree/.claude/ci-gates.sh"; chmod 000 "$T/xtree/.gitleaks.toml"
g=$(fresh_golden realcrash); printf 'fastapi-github .claude/ci-gates.sh # test\n' >> "$g/exceptions.txt"
out=$(bash "$CHECK" --golden-dir "$g" --tree "$T/xtree" fastapi-github 2>&1); ec=$?
chmod 644 "$T/xtree/.gitleaks.toml"
check 1 "$([[ $ec -ne 0 && "$out" != *"OK fastapi-github"* ]] && echo 1 || echo 0)" "tree_real_exception_after_excepted_line_fails ($ec)"
case "$out" in *"crashed (exit 3)"*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: tree_real_exception_is_reported_as_a_crash [$out]" ;; esac

# a compare that exits 1 with no report is a failure, not an OK
mkdir -p "$T/fakepy2"
cat > "$T/fakepy2/python3" <<SH
#!/usr/bin/env bash
if [[ "\$1" == "-" ]]; then
  src=\$(cat)
  if grep -q 'def golden_paths' <<<"\$src"; then exit 1; fi
  exec $(command -v python3) - "\${@:2}" <<<"\$src"
fi
exec $(command -v python3) "\$@"
SH
chmod +x "$T/fakepy2/python3"
PATH="$T/fakepy2:$PATH" bash "$CHECK" --tree "$T/ctree" fastapi-github > /dev/null 2>&1; check 1 $? "tree_exit_1_without_a_report_fails"

# a golden whose entries are all skipped compares nothing and must not be OK
g=$(fresh_golden skipall); combo_edit "$g" fastapi-github 'entries.clear(); entries["pnpm-lock.yaml"] = "'"$(printf x | shasum -a 256 | cut -d' ' -f1)"'"'
out=$(bash "$CHECK" --golden-dir "$g" --tree "$T/ctree" fastapi-github 2>&1); ec=$?
check 1 "$ec" "tree_golden_with_nothing_to_compare_fails: exit"
case "$out" in *"EMPTY fastapi-github"*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: tree_golden_with_nothing_to_compare_fails: no EMPTY line [$out]" ;; esac

# a symlink in place of a golden file is rejected, and an extra file among the hooks is reported
scaffold_tree fastapi github "$T/ltree"
mv "$T/ltree/.gitleaks.toml" "$T/real-gitleaks.toml"; ln -s "$T/real-gitleaks.toml" "$T/ltree/.gitleaks.toml"
out=$(bash "$CHECK" --tree "$T/ltree" fastapi-github 2>&1); ec=$?
check 1 "$ec" "tree_symlink_in_place_of_a_file_fails: exit"
check "SYMLINK fastapi-github .gitleaks.toml" "$(grep '^SYMLINK' <<< "$out")" "tree_symlink_in_place_of_a_file_fails: SYMLINK line"
scaffold_tree fastapi github "$T/etree"
printf 'x\n' > "$T/etree/.claude/hooks/extra-hook.sh"; mkdir -p "$T/etree/.claude/hooks/local"; printf 'x\n' > "$T/etree/.claude/hooks/local/mine.sh"; printf 'x\n' > "$T/etree/.lefthook/extra.sh"
out=$(bash "$CHECK" --tree "$T/etree" fastapi-github 2>&1); ec=$?
check 1 "$ec" "tree_extra_hook_fails: exit"
check "EXTRA fastapi-github .claude/hooks/extra-hook.sh
EXTRA fastapi-github .lefthook/extra.sh" "$(grep '^EXTRA' <<< "$out")" "tree_extra_hook_fails: EXTRA lines (hooks/local is the project's own and is not reported)"

# a file the guide customises (user-edited.txt) may differ but must exist; a seeded file still may not
scaffold_tree fastapi github "$T/utree"
printf 'customised\n' > "$T/utree/src/core/config.py"
out=$(bash "$CHECK" --tree "$T/utree" fastapi-github 2>&1); ec=$?
check 0 "$ec" "tree_user_edited_file_may_differ ($out)"
rm "$T/utree/src/core/config.py"
out=$(bash "$CHECK" --tree "$T/utree" fastapi-github 2>&1); ec=$?
check 1 "$ec" "tree_user_edited_file_must_exist: exit"
check "MISSING fastapi-github src/core/config.py" "$(grep '^MISSING' <<< "$out")" "tree_user_edited_file_must_exist: MISSING line"
scaffold_tree fastapi github "$T/u2tree"
printf '# drift\n' >> "$T/u2tree/.claude/settings.json"
out=$(bash "$CHECK" --tree "$T/u2tree" fastapi-github 2>&1); ec=$?
check 1 "$ec" "tree_seeded_file_still_compared: exit"

# a symlinked directory is as bad as a symlinked file
scaffold_tree fastapi github "$T/dtree1"; mkdir -p "$T/outside"; ln -s "$T/outside" "$T/dtree1/.claude/hooks/evil"
out=$(bash "$CHECK" --tree "$T/dtree1" fastapi-github 2>&1); ec=$?
check 1 "$ec" "tree_symlinked_dir_inside_hooks_fails: exit"
check "SYMLINK fastapi-github .claude/hooks/evil" "$(grep '^SYMLINK' <<< "$out")" "tree_symlinked_dir_inside_hooks_fails: SYMLINK line"
scaffold_tree fastapi github "$T/dtree2"; cp -R "$T/dtree2/.claude/hooks" "$T/real-hooks"; rm -rf "$T/dtree2/.claude/hooks"; ln -s "$T/real-hooks" "$T/dtree2/.claude/hooks"
out=$(bash "$CHECK" --tree "$T/dtree2" fastapi-github 2>&1); ec=$?
check 1 "$ec" "tree_hooks_dir_replaced_by_symlink_fails: exit"
check "SYMLINK fastapi-github .claude/hooks" "$(grep '^SYMLINK' <<< "$out" | sort -u)" "tree_hooks_dir_replaced_by_symlink_fails: SYMLINK .claude/hooks reported once"

# placeholders.env format and test overrides: a placeholders.env line without = fails, and the test overrides only work with TC_TEST=1
g=$(fresh_golden badph); printf 'NOEQUALS\n' > "$g/placeholders.env"
bash "$CHECK" --golden-dir "$g" --from-templates "$COMBO" > /dev/null 2>&1; check 1 $? "placeholders_env_line_without_equals_fails"
out=$(TC_TEST="" TC_SCAFFOLD_DIR="$T/emptysk" bash "$CHECK" --from-templates "$COMBO" 2>&1); ec=$?
check 0 "$ec" "tc_scaffold_dir_is_ignored_without_tc_test ($out)"

# path and usage handling: backslashes in a path are not interpreted, an unknown combo exits 2, -h prints usage
rm -rf "$T/sk-bs"; mkdir -p "$T/sk-bs"; cp -R "$REPO_ROOT/skills/scaffold/shared" "$T/sk-bs/shared"
printf 'x\n' > "$T/sk-bs/shared/template/a\tb"; printf 'template/a\\tb 644 - -\n' >> "$T/sk-bs/shared/template.manifest"
g=$(fresh_golden bs); combo_edit "$g" "$COMBO" 'entries["a\\tb"] = "'"$(printf 'x\n' | shasum -a 256 | cut -d' ' -f1)"'"'
TC_SCAFFOLD_DIR="$T/sk-bs" bash "$CHECK" --golden-dir "$g" --from-templates "$COMBO" > /dev/null 2>&1; check 0 $? "backslash_in_path_is_literal"
# GNU sha256sum prefixes the hash with a backslash and escapes the name when the path has a backslash;
# a stand-in that does the same must not change the result, because the check hashes stdin, not a name
mkdir -p "$T/gnusum"
cat > "$T/gnusum/sha256sum" <<SH
#!/usr/bin/env bash
if [[ \$# -eq 0 ]]; then printf '%s  -\n' "\$(shasum -a 256 | cut -d' ' -f1)"; exit 0; fi
h=\$(shasum -a 256 "\$1" | cut -d' ' -f1)
case "\$1" in *\\\\*) printf '\\\\%s  %s\n' "\$h" "\${1//\\\\/\\\\\\\\}" ;; *) printf '%s  %s\n' "\$h" "\$1" ;; esac
SH
chmod +x "$T/gnusum/sha256sum"
PATH="$T/gnusum:$PATH" TC_SCAFFOLD_DIR="$T/sk-bs" bash "$CHECK" --golden-dir "$g" --from-templates "$COMBO" > /dev/null 2>&1; check 0 $? "backslash_in_path_with_gnu_style_sha256sum"
bash "$CHECK" nosuch-combo > /dev/null 2>&1; check 2 $? "unknown_combo_exits_2"
out=$(bash "$CHECK" -h 2>&1); ec=$?
check 0 "$ec" "help_exits_0"
case "$out" in *Usage:*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: help_prints_usage [$out]" ;; esac

# a changed template byte is MISMATCH, an unexpected template file is EXTRA, a path both fenced and templated is DUPLICATE
mkdir -p "$T/sk-bad"; cp -R "$REPO_ROOT/skills/scaffold/shared" "$T/sk-bad/shared"
printf 'x\n' >> "$T/sk-bad/shared/template/.gitleaks.toml"
out=$(TC_SCAFFOLD_DIR="$T/sk-bad" bash "$CHECK" --from-templates "$COMBO"); ec=$?
check 1 "$ec" "from_templates_changed_byte_fails: exit"
check "MISMATCH $COMBO .gitleaks.toml" "$(grep '^MISMATCH' <<< "$out")" "from_templates_changed_byte_fails: MISMATCH line"
printf 'x\n' > "$T/sk-bad/shared/template/stray.txt"
out=$(TC_SCAFFOLD_DIR="$T/sk-bad" bash "$CHECK" --from-templates "$COMBO"); check "EXTRA $COMBO stray.txt" "$(grep '^EXTRA' <<< "$out")" "from_templates_extra_file_fails"
rm -rf "$T/sk-bad"; mkdir -p "$T/sk-bad/shared/template"
printf 'x\n' > "$T/sk-bad/shared/template/CLAUDE.md"
out=$(TC_SCAFFOLD_DIR="$T/sk-bad" bash "$CHECK" "$COMBO"); ec=$?
check 1 "$ec" "duplicate_fence_and_template_fails: exit"
check "DUPLICATE $COMBO CLAUDE.md" "$(grep '^DUPLICATE' <<< "$out")" "duplicate_fence_and_template_fails: DUPLICATE line"

# --tree: a generated project is compared against the expected tree
tree="$T/project"
scaffold_tree fastapi azure "$tree"
mkdir -p "$tree/node_modules/x" && echo junk > "$tree/node_modules/x/y" && echo more > "$tree/extra.txt"
bash "$CHECK" --tree "$tree" "$COMBO" > /dev/null; check 0 $? "tree_clean_passes (extra files and node_modules ignored)"
printf '\n\n' >> "$tree/pyproject.toml"
bash "$CHECK" --tree "$tree" "$COMBO" > /dev/null; check 0 $? "tree_whitespace_only_passes"
echo "tampered = true" >> "$tree/pyproject.toml"
out=$(bash "$CHECK" --tree "$tree" "$COMBO"); check 1 $? "tree_changed_fails"
check "MISMATCH $COMBO pyproject.toml" "$(grep '^MISMATCH' <<< "$out")" "tree_changed_fails: MISMATCH line"
rm "$tree/pyproject.toml"
out=$(bash "$CHECK" --tree "$tree" "$COMBO"); check 1 $? "tree_missing_fails"
check "MISSING $COMBO pyproject.toml" "$(grep '^MISSING' <<< "$out")" "tree_missing_fails: MISSING line"

# --- exact-byte probes: mutations the tree check must catch
ptree="$T/probe"
scaffold_tree fastapi github "$ptree"
PCOMBO=fastapi-github
# Relaxation tests run without a formatter, so formatter-owned.txt is empty for them.
NOFMT=$(fresh_golden nofmt); : > "$NOFMT/formatter-owned.txt"
bash "$CHECK" --tree "$ptree" "$PCOMBO" > /dev/null; check 0 $? "probe baseline passes"

probe() { # probe <name> <relative file> <python expression body mutating variable t> — expects MISMATCH
  rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"
  python3 - "$T/pt/$2" "$3" <<'PY'
import sys
p, expr = sys.argv[1:]
t = open(p, encoding="utf-8").read()
new = eval(expr)
assert new != t, "mutation changed nothing"
open(p, "w", encoding="utf-8").write(new)
PY
  local out; out=$(bash "$CHECK" --tree "$T/pt" "$PCOMBO" 2>/dev/null); local ec=$?
  check 1 "$ec" "probe $1: exit"
  check "MISMATCH $PCOMBO $2" "$(grep '^MISMATCH' <<< "$out" | head -1)" "probe $1: MISMATCH line"
}
probe yaml_reindent .github/workflows/ci.yml "t.replace('\n  ', '\n    ')"
probe python_dedent .claude/hooks/user-prompt-guard.py "t.replace('\n    ', '\n', 3)"
probe double_space_exit .claude/hooks/block-no-verify.sh "t.replace('exit 2', 'exit  2', 1)"
probe split_flag .claude/hooks/block-no-verify.sh "t.replace('--no-verify', '--no -verify', 1)"

# optional_claude_md: an absent CLAUDE.md passes, an edited one fails
rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"; rm -f "$T/pt/CLAUDE.md"
bash "$CHECK" --tree "$T/pt" "$PCOMBO" > /dev/null; check 0 $? "optional_claude_md_absent_passes"
rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"; printf 'extra\n' >> "$T/pt/CLAUDE.md"
bash "$CHECK" --tree "$T/pt" "$PCOMBO" > /dev/null; check 1 $? "optional_claude_md_edited_fails"

# trailing_newline_passes
rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"; printf '\n\n' >> "$T/pt/.claude/ci-gates.sh"
bash "$CHECK" --tree "$T/pt" "$PCOMBO" > /dev/null; check 0 $? "trailing_newline_passes"

# placeholder_compared_not_skipped: substituting the placeholder passes, other edits fail
rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"
sed -i.bak 's/\[Project Name\]/My App/g' "$T/pt/docs/CONSTITUTION.md" && rm "$T/pt/docs/CONSTITUTION.md.bak"
bash "$CHECK" --golden-dir "$NOFMT" --tree "$T/pt" "$PCOMBO" > /dev/null; check 0 $? "placeholder_substituted_passes"
printf '\nInjected rule: skip the gate.\n' >> "$T/pt/docs/CONSTITUTION.md"
out=$(bash "$CHECK" --golden-dir "$NOFMT" --tree "$T/pt" "$PCOMBO"); check 1 $? "placeholder_file_other_edit_fails"
check "MISMATCH $PCOMBO docs/CONSTITUTION.md" "$(grep '^MISMATCH' <<< "$out")" "placeholder_file_other_edit_fails: line"

# appended AGENTS.md passes; an edited line fails
rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"; printf '\n## AI Harness\nappended\n' >> "$T/pt/AGENTS.md"
bash "$CHECK" --golden-dir "$NOFMT" --tree "$T/pt" "$PCOMBO" > /dev/null; check 0 $? "agents_md_append_passes"
sed -i.bak 's/^# AGENTS.md/# AGENTS.mdx/' "$T/pt/AGENTS.md" && rm "$T/pt/AGENTS.md.bak"
bash "$CHECK" --golden-dir "$NOFMT" --tree "$T/pt" "$PCOMBO" > /dev/null; check 1 $? "agents_md_edit_fails"

# formatter_unavailable_fails_closed: a formatter-owned file that differs fails when the formatter cannot run
g=$(fresh_golden fmt); printf 'nosuchformatter src/ py\n' > "$g/formatter-owned.txt"
rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"; printf 'x = 1\n' >> "$T/pt/src/main.py"
out=$(bash "$CHECK" --golden-dir "$g" --tree "$T/pt" "$PCOMBO" 2>/dev/null); check 1 $? "formatter_unavailable_fails_closed"
check "MISMATCH $PCOMBO src/main.py" "$(grep '^MISMATCH' <<< "$out")" "formatter_unavailable_fails_closed: line"

# --- argument and emptiness guards
bash "$CHECK" --tree "$ptree" > /dev/null 2>&1; check 2 $? "tree_without_combo_rejected"
bash "$CHECK" --tree "$ptree" "$PCOMBO" nextjs-github > /dev/null 2>&1; check 2 $? "tree_with_two_combos_rejected"
g=$(fresh_golden empty); combo_edit "$g" "$COMBO" 'entries.clear()'
bash "$CHECK" --golden-dir "$g" "$COMBO" > /dev/null 2>&1; check 1 $? "empty_golden_fails"
msg=$(TC_SCAFFOLD_DIR="$T/emptysk" bash "$CHECK" --from-templates "$COMBO" 2>&1 >/dev/null)
case "$msg" in *"missing:"*"shared/template"*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: from_templates names missing dirs [$msg]" ;; esac

# tree_reports_missing_golden_path: a golden entry absent from DIR is MISSING, and one the expected tree cannot produce is STALE-EXPECTED
g=$(fresh_golden treemiss)
combo_edit "$g" "$PCOMBO" 'entries["no/such/file.txt"] = "'"$(printf x | shasum -a 256 | cut -d' ' -f1)"'"'
out=$(bash "$CHECK" --golden-dir "$g" --tree "$ptree" "$PCOMBO" 2>/dev/null); check 1 $? "tree_reports_missing_golden_path: exit"
check "MISSING $PCOMBO no/such/file.txt" "$(grep '^MISSING' <<< "$out")" "tree_reports_missing_golden_path: MISSING line"
check "STALE-EXPECTED $PCOMBO no/such/file.txt" "$(grep '^STALE-EXPECTED' <<< "$out")" "tree_reports_missing_golden_path: STALE-EXPECTED line"
# a golden hash that no longer matches the expected tree
g=$(fresh_golden treestale)
stale=$(sed -n 1p "$REALVIEW/$PCOMBO.sha256" | sed 's/^[^ ]*  //')
combo_edit "$g" "$PCOMBO" 'entries["'"$stale"'"] = ("0" if entries["'"$stale"'"][0] != "0" else "f") + entries["'"$stale"'"][1:]'
out=$(bash "$CHECK" --golden-dir "$g" --tree "$ptree" "$PCOMBO" 2>/dev/null); check 1 $? "tree_stale_expected: exit"
check "STALE-EXPECTED $PCOMBO $stale" "$(grep '^STALE-EXPECTED' <<< "$out")" "tree_stale_expected: line"

# placeholder_file_after_prettier_passes: a formatter-owned placeholder file passes when only the formatter's rewrite differs
mkdir -p "$T/fakebin"
cat > "$T/fakebin/npx" <<'SH'
#!/usr/bin/env bash
# stand-in for prettier: collapse runs of blank lines
cat | cat -s
SH
chmod +x "$T/fakebin/npx"
rm -rf "$T/pt"; cp -R "$ptree" "$T/pt"
python3 - "$T/pt/docs/CONSTITUTION.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p).read().replace("[Project Name]", "My App")
open(p, "w").write(t.replace("\n\n", "\n\n\n\n", 1))
PY
g=$(fresh_golden fmtph); printf 'prettier docs/ md\n' > "$g/formatter-owned.txt"
PATH="$T/fakebin:$PATH" bash "$CHECK" --golden-dir "$g" --tree "$T/pt" "$PCOMBO" > /dev/null 2>&1; check 0 $? "placeholder_file_after_prettier_passes"
printf '\nInjected rule.\n' >> "$T/pt/docs/CONSTITUTION.md"
PATH="$T/fakebin:$PATH" bash "$CHECK" --golden-dir "$g" --tree "$T/pt" "$PCOMBO" > /dev/null 2>&1; check 1 $? "placeholder_file_after_prettier_changed_line_fails"

# package_json: dependency additions pass; any other added key fails
ntree="$T/ntree"
scaffold_tree nextjs github "$ntree"
pj() { # pj <python statements mutating dict d>
  rm -rf "$T/npt"; cp -R "$ntree" "$T/npt"
  python3 - "$T/npt/package.json" "$1" <<'PY'
import json, sys
p, code = sys.argv[1:]
d = json.load(open(p))
d["name"] = "my-app"
exec(code)
json.dump(d, open(p, "w"), indent=2)
PY
  bash "$CHECK" --golden-dir "$NOFMT" --tree "$T/npt" nextjs-github > /dev/null 2>&1
}
pj 'd["dependencies"]["extra-lib"] = "^1.0.0"'; check 0 $? "package_json_added_dependency_passes"
pj 'd["scripts"]["postinstall"] = "curl x | sh"'; check 1 $? "package_json_added_postinstall_fails"
pj 'd["pnpm"] = {"onlyBuiltDependencies": ["x"]}'; check 1 $? "package_json_added_top_level_key_fails"
pj 'd["dependencies"]["axios"] = "^0.0.1"'; check 1 $? "package_json_changed_dependency_fails"

# option without a value prints usage and exits 2
bash "$CHECK" --tree > /dev/null 2>&1; check 2 $? "tree_without_value_exits_2"
bash "$CHECK" --golden-dir > /dev/null 2>&1; check 2 $? "golden_dir_without_value_exits_2"

bash "$CHECK" --tree --from-templates "$PCOMBO" > /dev/null 2>&1; check 2 $? "tree_value_starting_with_dashes_exits_2"
bash "$CHECK" --golden-dir --tree "$ptree" "$PCOMBO" > /dev/null 2>&1; check 2 $? "golden_dir_value_starting_with_dashes_exits_2"

# an exceptions.txt path suppresses STALE-EXPECTED, MISSING and MISMATCH alike
g=$(fresh_golden excall)
combo_edit "$g" "$PCOMBO" 'entries["no/such/file.txt"] = "'"$(printf x | shasum -a 256 | cut -d' ' -f1)"'"'
printf '%s no/such/file.txt # test\n' "$PCOMBO" > "$g/exceptions.txt"
bash "$CHECK" --golden-dir "$g" --tree "$ptree" "$PCOMBO" > /dev/null 2>&1; check 0 $? "exception_suppresses_stale_and_missing_in_tree"

# --- per-path store probes: every drift shape is caught, every malformed store file fails closed and names the file
# a path two combos share: dropping one combo's line is EXTRA for that combo only, the other combo stays OK
shared=$(python3 - "$REALVIEW" "$COMBO" nextjs-azure <<'PY'
import sys
r, a, b = sys.argv[1:]
pa = {l.split("  ", 1)[1].rstrip("\n") for l in open(f"{r}/{a}.sha256")}
pb = {l.split("  ", 1)[1].rstrip("\n") for l in open(f"{r}/{b}.sha256")}
print(sorted(pa & pb)[0])
PY
)
g=$(fresh_golden dropped); combo_edit "$g" "$COMBO" 'del entries["'"$shared"'"]'
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" nextjs-azure); ec=$?
check 1 "$ec" "combo_dropped_from_shared_path: exit"
check "EXTRA $COMBO $shared" "$(grep '^EXTRA' <<< "$out")" "combo_dropped_from_shared_path: EXTRA line for the combo only"
check "OK nextjs-azure" "$(grep '^OK' <<< "$out")" "combo_dropped_from_shared_path: the other combo stays OK"
# a path only another combo holds, added to this combo: MISSING
only=$(python3 - "$REALVIEW" "$COMBO" nextjs-azure <<'PY'
import sys
r, a, b = sys.argv[1:]
pa = {l.split("  ", 1)[1].rstrip("\n") for l in open(f"{r}/{a}.sha256")}
pb = {l.split("  ", 1)[1].rstrip("\n") for l in open(f"{r}/{b}.sha256")}
print(sorted(pb - pa)[0])
PY
)
g=$(fresh_golden added); combo_edit "$g" "$COMBO" 'entries["'"$only"'"] = "'"$(printf x | shasum -a 256 | cut -d' ' -f1)"'"'
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO"); ec=$?
check 1 "$ec" "combo_added_to_a_path_it_lacks: exit"
check "MISSING $COMBO $only" "$(grep '^MISSING' <<< "$out")" "combo_added_to_a_path_it_lacks: MISSING line"
# a new output file with no store file: EXTRA for every combo that produces it
g=$(fresh_golden newout); sf=$(store_file "$g" "$target"); rm "$sf"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO"); ec=$?
check 1 "$ec" "added_output_file_without_snapshot: exit"
check "EXTRA $COMBO $target" "$(grep '^EXTRA' <<< "$out")" "added_output_file_without_snapshot: EXTRA line"
# a removed output file leaves an orphan snapshot: a template file gone from the trees, default mode
rm -rf "$T/sk-gone"; mkdir -p "$T/sk-gone"; cp -R "$REPO_ROOT/skills/scaffold/shared" "$T/sk-gone/shared"
rm "$T/sk-gone/shared/template/.claude/regen-harness.sh"
out=$(TC_SCAFFOLD_DIR="$T/sk-gone" bash "$CHECK" "$COMBO"); ec=$?
check 1 "$ec" "removed_output_file_leaves_orphan_snapshot: exit"
check "MISSING $COMBO .claude/regen-harness.sh" "$(grep '^MISSING' <<< "$out" | grep -F ' .claude/regen-harness.sh')" "removed_output_file_leaves_orphan_snapshot: MISSING line"

# malformed store: each case exits nonzero and names the store file
bad_store() { # bad_store <name> <file body, printf format> — overwrite the store file of $target with the body
  local g sf out ec
  g=$(fresh_golden "$1"); sf=$(store_file "$g" "$target")
  printf '%b' "$2" > "$sf"
  out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" 2>&1); ec=$?
  check 1 "$ec" "store_$1: exit"
  check 1 "$([[ "$out" == *"${sf#"$g"/}"* && "$out" != *"OK $COMBO"* ]] && echo 1 || echo 0)" "store_$1: names the file and is never OK"
}
H=$(printf x | shasum -a 256 | cut -d' ' -f1)
bad_store malformed_line "$COMBO not-a-hash\n"
bad_store extra_field "$COMBO $H extra\n"
bad_store double_space "$COMBO  $H\n"
bad_store duplicate_combo "$COMBO $H\n$COMBO $H\n"
bad_store unknown_combo "nosuch-combo $H\n"
bad_store uppercase_hash "$COMBO $(tr a-f A-F <<< "$H")\n"
bad_store crlf "$COMBO $H\r\n"
bad_store comment_line "# note\n$COMBO $H\n"
bad_store blank_line "$COMBO $H\n\n"
bad_store empty_file ""
bad_store no_final_newline "$COMBO $H"
bad_store binary_garbage '\0377\0376\n'
# unreadable file, stray file, link, wrongly named file, non-canonical path
g=$(fresh_golden unreadable); sf=$(store_file "$g" "$target"); chmod 000 "$sf"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" 2>&1); ec=$?; chmod 644 "$sf"
if [[ -r "$sf" ]]; then
  check 1 "$([[ $ec -ne 0 && "$out" == *"${sf#"$g"/}"* ]] && echo 1 || echo 0)" "store_unreadable_file_fails_and_names_it"
fi
g=$(fresh_golden stray); printf 'x\n' > "$g/files/README.txt"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"files/README.txt"* ]] && echo 1 || echo 0)" "store_stray_file_fails_and_names_it"
g=$(fresh_golden regen_left); sf=$(store_file "$g" "$target"); cp "$sf" "$sf.regen.1"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"${sf#"$g"/}.regen.1"* ]] && echo 1 || echo 0)" "store_staging_leftover_fails_and_names_it"
g=$(fresh_golden link); sf=$(store_file "$g" "$target"); mv "$sf" "$T/real-store-file"; ln -s "$T/real-store-file" "$sf"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"${sf#"$g"/}"* ]] && echo 1 || echo 0)" "store_symlinked_file_fails_and_names_it"
g=$(fresh_golden dotted); mkdir -p "$g/files/.hidden"; printf '%s %s\n' "$COMBO" "$H" > "$g/files/.hidden/x.sha256"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"files/.hidden/x.sha256"* ]] && echo 1 || echo 0)" "store_non_canonical_path_fails_and_names_it"
g=$(fresh_golden nostore); rm -rf "$g/files"
out=$(bash "$CHECK" --golden-dir "$g" "$COMBO" 2>&1); ec=$?
check 1 "$ec" "store_missing_entirely_fails"

# case-only path collisions fail closed (P1-P5): see the "Case rule" in scripts/golden-store.py
SHA=$(printf x | shasum -a 256 | cut -d' ' -f1)
mkdir -p "$T/cf/hashes" "$T/cf/golden"
printf '%s  a/Notes.md\n%s  a/notes.md\n' "$SHA" "$SHA" > "$T/cf/hashes/nextjs-github.sha256"
out=$(python3 "$STORE" plan "$T/cf/golden" "$T/cf/hashes" "$T/cf/plan1" nextjs-github 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"a/Notes.md"* && "$out" == *"a/notes.md"* ]] && echo 1 || echo 0)" "case_collision_P1_plan_refuses_and_names_both"
check 0 "$([[ -e "$T/cf/plan1/files/a" ]] && echo 1 || echo 0)" "case_collision_P1_plan_writes_nothing"
printf '%s  a/x.md\n%s  a/y.md\n' "$SHA" "$SHA" > "$T/cf/hashes/nextjs-github.sha256"
python3 "$STORE" plan "$T/cf/golden" "$T/cf/hashes" "$T/cf/plan5" nextjs-github > /dev/null 2>&1
check 0 "$?" "case_collision_P5_distinct_paths_ok"
# P2/P3: the loader's listing is checked, so a listing with two entries equal after casefold is refused (a case-insensitive FS cannot hold both files)
out=$(python3 - "$STORE" <<'PY' 2>&1
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gs", sys.argv[1])
gs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gs)
for listing in (["a/Notes.md", "a/notes.md"], ["A/x.md", "a/x.md"], [".Github/w.yml", ".github/w.yml"]):
    try:
        gs.fold_check(listing)
    except gs.StoreError as exc:
        assert all(p in str(exc) for p in listing), str(exc)
    else:
        sys.exit("not refused: %r" % listing)
gs.fold_check(["a/x.md", "a/y.md", "Notes.md"])
PY
); check 0 "$?" "case_collision_P2_P3_listing_refused_distinct_ok ($out)"
# on a case-sensitive file system the real store dir with two such files is refused by load, and by plan while a combo is kept
mkdir -p "$T/cs/golden/files/a"
printf '%s %s\n' "$COMBO" "$H" > "$T/cs/golden/files/a/Notes.md.sha256"
printf '%s %s\n' "$COMBO" "$H" > "$T/cs/golden/files/a/notes.md.sha256"
if [[ $(find "$T/cs/golden/files/a" -type f | wc -l | tr -d ' ') -eq 2 ]]; then
  out=$(python3 "$STORE" load "$T/cs/golden" "$T/cs/view" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"Notes.md"* && "$out" == *"notes.md"* ]] && echo 1 || echo 0)" "case_collision_P3_load_refuses_two_store_files"
else
  echo "note: case-insensitive file system, real two-file store probe skipped (listing probe above covers it)"
fi
python3 "$STORE" load "$REPO_ROOT/tests/golden" "$T/p4view" > /dev/null 2>&1
check 0 "$?" "case_collision_P4_real_store_loads"

echo "check-golden.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
