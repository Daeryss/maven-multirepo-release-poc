#!/usr/bin/env bash
#
# Demo step 7 — Run the release with a JDWP debug server.
#
# Same release as step 4, but with the JVM started in debug-server mode
# on port 5005 (suspend=y — JVM blocks at startup waiting for IntelliJ
# to attach).
#
# Why port 5005 rather than the usual 8000?
#   On many machines port 8000 is held by Prometheus or a local web
#   server. 5005 is the historical Eclipse alternative and is rarely
#   taken.
#
# When the script prints "Listening for transport dt_socket at address:
# 5005", switch to IntelliJ and click the green-bug Debug button on the
# "Maven Debug @ 5005" run configuration. Maven will then proceed and
# the breakpoint set in step 6 will fire.
#
# IMPORTANT — child JVM gotcha:
#   unleash's BuildProject step forks `mvn package` to build the
#   release. The child JVM inherits MAVEN_OPTS, including the JDWP
#   agent, and tries to bind to port 5005 too — deadlocking. So:
#     - Hit your breakpoint, inspect what you need, then either
#       kill (Ctrl+C) or F9-resume QUICKLY.
#     - Don't try to drive a full BUILD SUCCESS through the debugger.
#       For a clean BUILD SUCCESS, use ./demo/04-release.sh instead.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 7" "Run unleash with JDWP @ port 5005"

echo "${C_BOLD}${C_RED}═══════════════════════════════════════════════════════════════${C_RESET}"
echo "${C_BOLD}${C_RED}  PRE-FLIGHT CHECK — IntelliJ must be ready BEFORE you proceed${C_RESET}"
echo "${C_BOLD}${C_RED}═══════════════════════════════════════════════════════════════${C_RESET}"
echo ""
echo "${C_BOLD}If you have NOT done these steps, press Ctrl+C now and run${C_RESET}"
echo "${C_BOLD}./demo/06-debug-prepare.sh first:${C_RESET}"
echo ""
echo "  [ ] ${C_YELLOW}Project opened${C_RESET}: ${C_DIM}File → Open → unleash-poc-app/pom.xml${C_RESET}"
echo "  [ ] ${C_YELLOW}Method Breakpoint set${C_RESET} (Cmd+Shift+F8 → + → Java Method Breakpoint):"
echo "         Class : ${C_CYAN}com.itemis.maven.plugins.unleash.steps.actions.SetReleaseVersions${C_RESET}"
echo "         Method: ${C_CYAN}execute${C_RESET}"
echo "  [ ] ${C_YELLOW}Run config 'Maven Debug @ 5005' created${C_RESET} as Remote JVM Debug,"
echo "         port ${C_CYAN}5005${C_RESET}, module ${C_CYAN}unleash-poc-app${C_RESET}"
echo ""
echo "${C_DIM}Without the breakpoint, Maven will run end-to-end and the debugger${C_RESET}"
echo "${C_DIM}attach gives you nothing useful to inspect.${C_RESET}"
echo ""
echo "${C_DIM}Sleeping 5 seconds — Ctrl+C to abort if not ready...${C_RESET}"
sleep 5
echo ""

echo "${C_DIM}# JVM will pause and wait for IntelliJ to attach (suspend=y)${C_RESET}"
echo ""
echo "${C_YELLOW}When you see 'Listening for transport dt_socket at address: 5005':${C_RESET}"
echo "${C_YELLOW}  1. Switch to IntelliJ${C_RESET}"
echo "${C_YELLOW}  2. Click the green Debug bug for 'Maven Debug @ 5005'${C_RESET}"
echo "${C_YELLOW}  3. Maven will resume; breakpoint will fire${C_RESET}"
echo ""

cd "${PROJECT_DIR}"

echo "  ${C_DIM}\$${C_RESET} MAVEN_OPTS=\"-agentlib:jdwp=...:5005 ...\" mvn -B unleash:perform"
echo ""

MAVEN_OPTS="-agentlib:jdwp=transport=dt_socket,server=y,suspend=y,address=*:5005 \
            --add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true
