#!/usr/bin/env bash
#
# Demo step 6 — Prepare for the debug session.
#
# Downloads the plugin's *-sources.jar artefacts so IntelliJ can show
# real Java code (rather than decompiled bytecode) when execution
# pauses on a breakpoint inside the plugin.
#
# Three jars are pulled:
#   - unleash-maven-plugin-2.10.0-sources.jar   (the plugin itself)
#   - unleash-scm-provider-git-2.3.0-sources.jar (Git SCM provider)
#   - cdi-plugin-utils-3.4.0-sources.jar        (CDI workflow base — where execute() lives)
#
# All three end up under ~/.m2/repository/... and are auto-discovered
# by IntelliJ on next reindex.
#
# After this step, set a Method Breakpoint in IntelliJ on
#   com.itemis.maven.plugins.unleash.steps.actions.SetReleaseVersions#execute
# and then run ./demo/07-debug-run.sh.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 6" "Prepare debug — fetch plugin sources for IntelliJ"

echo "${C_DIM}# Without sources, IntelliJ would only show decompiled bytecode at breakpoints${C_RESET}"
echo ""

cd "${PROJECT_DIR}"

for artifact in \
    "com.itemis.maven.plugins:unleash-maven-plugin:2.10.0:jar:sources" \
    "com.itemis.maven.plugins:unleash-scm-provider-git:2.3.0:jar:sources" \
    "com.itemis.maven.plugins:cdi-plugin-utils:3.4.0:jar:sources" ; do
    echo "  ${C_DIM}\$${C_RESET} mvn dependency:get -Dartifact=${artifact}"
    mvn dependency:get -Dartifact="${artifact}" -q 2>&1 | tail -3
done

echo ""
echo "${C_GREEN}✓ Plugin sources cached in ~/.m2/repository/.${C_RESET}"
echo ""
echo "${C_BOLD}Now do the IntelliJ side:${C_RESET}"
echo ""
echo "  1. Open ${C_CYAN}File → Open${C_RESET} → select"
echo "     ${C_CYAN}${PROJECT_DIR}/pom.xml${C_RESET} → Open as Project"
echo ""
echo "  2. ${C_CYAN}Cmd+Shift+F8${C_RESET} → ${C_CYAN}+${C_RESET} → ${C_CYAN}Java Method Breakpoint${C_RESET}"
echo "       Class pattern: ${C_YELLOW}com.itemis.maven.plugins.unleash.steps.actions.SetReleaseVersions${C_RESET}"
echo "       Method name  : ${C_YELLOW}execute${C_RESET}"
echo ""
echo "  3. ${C_CYAN}Run → Edit Configurations → +${C_RESET} → ${C_CYAN}Remote JVM Debug${C_RESET}"
echo "       Name : ${C_YELLOW}Maven Debug @ 5005${C_RESET}"
echo "       Host : ${C_YELLOW}localhost${C_RESET}"
echo "       Port : ${C_YELLOW}5005${C_RESET}"
echo "       Use module classpath: ${C_YELLOW}unleash-poc-app${C_RESET}"
echo ""
echo "${C_DIM}Then: ./demo/07-debug-run.sh${C_RESET}"
