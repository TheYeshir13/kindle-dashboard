#!/bin/sh
# Runs the complete host-side check suite in one command. See CONTRIBUTING.md
# for the individual commands and what each check covers.
# Usage: sh tools/check-all.sh
cd "$(dirname "$0")/.." || exit 1
fail=0

step() {  # $1 = label, rest = command
    label=$1; shift
    printf '== %s\n' "$label"
    "$@" || fail=1
}

# check.sh includes check-config.sh and tools/test_runme.sh at its end.
step "render.awk host checks (incl. config and launcher tests)" \
    sh extensions/dashboard/check.sh
step "syntax: loop.sh"        sh -n extensions/dashboard/loop.sh
step "syntax: stop.sh"        sh -n extensions/dashboard/stop.sh
step "syntax: probe-oepnv.sh" sh -n extensions/dashboard/probe-oepnv.sh
step "syntax: RUNME.sh"       sh -n tools/RUNME.sh

# BusyBox second opinion: exit 2 means "no busybox installed" and is reported
# transparently, never worked around.
printf '== render.awk through busybox awk vs host awk\n'
sh extensions/dashboard/check-busybox.sh
rc=$?
if [ "$rc" -eq 2 ]; then
    echo "   (skipped: no busybox found — install busybox or set BUSYBOX)"
elif [ "$rc" -ne 0 ]; then
    fail=1
fi

step "preview fixtures" sh preview-fixtures.sh
step "preview views"    sh preview-views.sh

# Windows deploy tests only where pwsh exists.
if command -v pwsh >/dev/null 2>&1; then
    step "deploy tests: kindle-overlay-install.ps1" \
        pwsh -NoProfile -File tools/win/test-kindle-overlay-install.ps1
    step "deploy tests: kindle-overlay-entrypoint.ps1" \
        pwsh -NoProfile -File tools/win/test-kindle-overlay-entrypoint.ps1
else
    echo "== deploy tests (pwsh not found: skipped)"
fi

if [ "$fail" -eq 0 ]; then
    echo "all checks passed"
else
    echo "FAILURES — see above" >&2
    exit 1
fi
