#!/usr/bin/env bash
# Sourced by defect-report.sh. Read-only audit of every exclusion in a project: coverage, Sonar, mutation and jscpd excludes and inline lint,
# type-check and coverage ignores. It runs the seeded gate (scaffold template scripts/check-exclude-reasons.sh), the single copy, and
# lists each exclusion as "has reason", "framework default" or a finding (no reason, or a broad exclude that hides a whole source root).
# The exit code stays 0 by design: the findings are in the output lines. The line text after file:line is the finding.
# Will not catch (same limits as the gate): spread or computed lists, include lists, command-line excludes, configs reached by import or
# --config, YAML and karma configs, a project with no coverage config, and the minimumReleaseAgeExclude and coverage-threshold checks the
# audit ran before 8.0.0. Needs sh, awk, find, git when present. Never reads .env files or secrets, never writes inside the project.
AUDIT_MARKS=$(mktemp "${TMPDIR:-/tmp}/exclusion-audit-marks.XXXXXX" 2> /dev/null) || AUDIT_MARKS=
trap '[ -z "$AUDIT_MARKS" ] || rm -f "$AUDIT_MARKS"' EXIT
export id=exclusion-audit
export level=check
export names="vitest*.config.* jest*.config.* vite.config.* stryker*.conf* .stryker*.conf* .nycrc* .c8rc* .jscpd.json package.json pyproject.toml .coveragerc setup.cfg tox.ini sonar-project*.properties"
export template=skills/scaffold/shared/template/scripts/check-exclude-reasons.sh
export desc="an exclusion with no reason, a broad exclude that hides a whole source root or file type, or an allowed entry listed for the record; the audit exit code stays 0 by design, so the findings are in these lines"
export info_re="^(framework default|has reason) "
export fix="give each exclude or inline ignore a reason: comment with text on its line or directly above it, and narrow any exclude that hides a whole source root"

GATE=$DEFECTS/../../../scaffold/shared/template/scripts

# The runner calls check once per candidate file. The first call runs the whole scan; later calls have nothing left to do.
check() {
  local out
  [ -r "$GATE/check-exclude-reasons.sh" ] || return 1
  [ -n "$AUDIT_MARKS" ] && [ -f "$AUDIT_MARKS" ] && [ ! -s "$AUDIT_MARKS" ] || return 0
  printf '%s' ran > "$AUDIT_MARKS"
  out=$(TC_LIST=1 sh "$GATE/check-exclude-reasons.sh" "$P" 2>&1) || true
  printf '%s\n' "$out" | sed -n -e 's/ Fix: .*$//' -e 's/^check-exclude-reasons: //' -e "/^[^ ]*:[0-9][0-9]* /s|^|$P/|p"
  return 0
}
