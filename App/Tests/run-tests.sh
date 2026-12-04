#!/bin/bash
# Runs the test suites against a stubbed Exchange tenant (no real tenant is contacted):
#  1. api_tests.py  → every operation (preview + apply) and the security checks, via the browser version's API
#  2. host_tests.py → the native app's private pipe protocol (App/Host.ps1)
# Uses throwaway data folders so the real activity log is untouched.
set -e
cd "$(dirname "$0")/../.."
TMP="$(mktemp -d)"
trap 'kill $SERVER_PID 2>/dev/null; rm -rf "$TMP"' EXIT
pwsh -NoProfile -c ". ./App/Tests/StubExchange.ps1; & ./App/Server.ps1 -NoBrowser -Port 8840 -DataPath '$TMP/web'" > "$TMP/server.log" 2>&1 &
SERVER_PID=$!
for i in $(seq 1 30); do [ -f "$TMP/web/session.json" ] && break; sleep 1; done
${PYTHON:-python3} App/Tests/api_tests.py "$TMP/web/session.json" $VERBOSE
echo; echo "-- native app engine (pipe) --"
mkdir -p "$TMP/ws/DistributionList" "$TMP/ws/SharedCalendar"
# Fresh blank workbooks, so the tests never touch (or need) real ones.
pwsh -NoProfile -File DistributionList/ResetDistroWorkbook.ps1 -Force -WorkbookPath "$TMP/ws/DistributionList/users_distro.xlsx" > /dev/null
pwsh -NoProfile -File SharedCalendar/ResetCalendarWorkbook.ps1 -Force -WorkbookPath "$TMP/ws/SharedCalendar/users_calendar.xlsx" > /dev/null
${PYTHON:-python3} App/Tests/host_tests.py "$TMP/host" "$TMP/ws"
