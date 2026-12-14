#!/usr/bin/env bash
# scripts/ci-docs-only.sh — classify a pull request as `docs-only` or `full` for the `changes` job of validate-skills.yml.
# Usage: bash scripts/ci-docs-only.sh <event-name> <base-sha> <head-sha>
# Prints exactly one word on stdout: `docs-only` or `full`. Always exits 0; every doubt prints `full`.
#
# Threat: a PR that changes behaviour (skills, seeded templates, scripts, workflows, tests, adapters) skips the
# heavy test jobs because it was misjudged as docs.
# Design: an allow-list. `docs-only` needs every changed path to match one of
#   README.md  CHANGELOG.md  FUTURE.md  CONTRIBUTING.md  docs/**/*.md  changelog.d/*.md
# and nothing else. skills/**, AGENTS.md, CLAUDE.md, adapters/**, .github/**, scripts/** and tests/** are never docs.
# A path may hold only letters, digits and . _ / - (no space, newline, quote, backslash), has no empty, `.` or `..`
# component, and for docs/** and changelog.d/ ends in `.md`. A changed file whose old or new mode is a symlink or a
# submodule is `full`. Renames are read as a delete plus an add (--no-renames), so both ends are checked.
# `full` also when: the event is not `pull_request`; a SHA is missing or not a full hex id; git fails; the diff
# lists no path; the output cannot be parsed.
# Does not catch: a docs edit that is wrong in its content (review catches it); links in docs (the lint job still
# runs on every PR, docs-only included).
set -uo pipefail

classify() {
  local event="${1-}" base="${2-}" head="${3-}"
  [[ "$event" == "pull_request" ]] || { echo full; return; }
  [[ "$base" =~ ^[0-9a-f]{40,64}$ && "$head" =~ ^[0-9a-f]{40,64}$ ]] || { echo full; return; }
  local tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/ci-docs-only.XXXXXX")" || { echo full; return; }
  if ! git diff --raw -z --no-renames --no-abbrev "$base" "$head" -- >"$tmp" 2>/dev/null; then
    rm -f "$tmp"; echo full; return
  fi
  local meta path n=0 verdict=docs-only
  while IFS= read -r -d '' meta; do
    IFS= read -r -d '' path || { verdict=full; break; }
    n=$((n + 1))
    [[ "$meta" =~ ^:([0-7]{6})\ ([0-7]{6})\  ]] || { verdict=full; break; }
    [[ "${BASH_REMATCH[1]}" == 120000 || "${BASH_REMATCH[2]}" == 120000 || "${BASH_REMATCH[1]}" == 160000 || "${BASH_REMATCH[2]}" == 160000 ]] && { verdict=full; break; }
    path_allowed "$path" || { verdict=full; break; }
  done <"$tmp"
  rm -f "$tmp"
  [[ "$n" -gt 0 ]] || verdict=full
  echo "$verdict"
}

path_allowed() {
  local p="$1"
  [[ "$p" =~ ^[A-Za-z0-9._/-]+$ ]] || return 1
  case "/$p/" in *//*|*/./*|*/../*) return 1 ;; esac
  case "$p" in
    README.md|CHANGELOG.md|FUTURE.md|CONTRIBUTING.md) return 0 ;;
    docs/*.md) return 0 ;;
    changelog.d/*.md) [[ "${p#changelog.d/}" != */* ]] && return 0 ;;
  esac
  return 1
}

# Sourced by the test for path_allowed; run as a script it classifies.
[[ "${BASH_SOURCE[0]}" == "$0" ]] || return 0
out="$(classify "$@" 2>/dev/null)" || out=full
[[ "$out" == docs-only || "$out" == full ]] || out=full
echo "$out"
