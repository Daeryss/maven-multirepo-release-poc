#!/usr/bin/env bash
#
# Shared helpers for the Task 1 demo scripts.
# Sourced by every step script. Defines color codes (TTY-aware) and a
# `banner` function that prints a coloured step header.

if [ -t 1 ]; then
    C_CYAN=$'\033[1;36m'
    C_GREEN=$'\033[1;32m'
    C_YELLOW=$'\033[1;33m'
    C_RED=$'\033[1;31m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_RESET=$'\033[0m'
else
    C_CYAN=''
    C_GREEN=''
    C_YELLOW=''
    C_RED=''
    C_BOLD=''
    C_DIM=''
    C_RESET=''
fi

# Print a step banner. Usage: banner "Step 3" "Run the release"
banner() {
    local step="$1"
    local title="$2"
    echo ""
    echo "${C_BOLD}${C_CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
    echo "${C_BOLD}${C_CYAN}${step}${C_RESET}  ${C_BOLD}${title}${C_RESET}"
    echo "${C_BOLD}${C_CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
    echo ""
}

# Path to the Maven project (one level up from demo/)
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/unleash-poc-app"
