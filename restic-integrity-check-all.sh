#!/bin/bash

# Check several Restic repositories one after another and report them to a
# single healthchecks.io check.
# Usage: ./restic-integrity-check-all.sh [-h URL] [-p FILE] <repository>... [-p FILE <repository>...]
#
# --password-file applies to the repositories after it, so give it again before a
# repository that uses a different password (default: ~/.restic-password).
#
# Every repository is checked even if an earlier one fails. Success is pinged
# only if all of them pass; otherwise the failure ping names the ones that did
# not. Put the slowest repository last, so the others are finished before their
# next nightly backup (a check holds an exclusive lock on its repository).

set -uo pipefail

CHECK="$(dirname "$(readlink -f "$0")")/restic-integrity-check.sh"
PASSWORD_FILE="$HOME/.restic-password"
HEALTHCHECK_URL=""
REPOS=()
PASSWORD_FILES=()

while [[ $# -gt 0 ]]; do
    case $1 in
        -p|--password-file) PASSWORD_FILE="$2"; shift 2 ;;
        -h|--healthcheck) HEALTHCHECK_URL="$2"; shift 2 ;;
        -*) echo "Unknown option $1"; exit 1 ;;
        *) REPOS+=("$1"); PASSWORD_FILES+=("$PASSWORD_FILE"); shift ;;
    esac
done
if [ ${#REPOS[@]} -eq 0 ]; then
    echo "Usage: $0 [--healthcheck URL] [--password-file FILE] <repository>... [--password-file FILE <repository>...]"
    exit 1
fi

ping_healthcheck() {
    [ -z "$HEALTHCHECK_URL" ] && return
    curl -fsS -m 10 --retry 3 --data-raw "$2" "$HEALTHCHECK_URL$1" >/dev/null 2>&1 \
        || echo "WARNING: could not reach healthchecks.io"
}

ping_healthcheck /start "Checking ${#REPOS[@]} repositories"
SUMMARY=""
FAILED=""
for i in "${!REPOS[@]}"; do
    repo="${REPOS[$i]}"
    name="${repo##*/}"
    start=$(date +%s)
    status=0
    "$CHECK" --password-file "${PASSWORD_FILES[$i]}" --verbose "$repo" || status=$?
    minutes=$(( ($(date +%s) - start) / 60 ))
    case $status in
        0) result="passed" ;;
        11) result="NOT CHECKED, repository was locked by a running restic process" ;;
        *) result="FAILED, see the log" ;;
    esac
    [ "$status" -eq 0 ] || FAILED="$FAILED $name"
    SUMMARY="$SUMMARY$name: $result (${minutes} min)"$'\n'
done

if [ -z "$FAILED" ]; then
    MESSAGE="All integrity checks passed"$'\n'"$SUMMARY"
    ping_healthcheck "" "$MESSAGE"
else
    MESSAGE="Integrity problem with:$FAILED"$'\n'"$SUMMARY"
    ping_healthcheck /fail "$MESSAGE"
fi
echo "=== $(date '+%Y-%m-%d %H:%M:%S') $MESSAGE"
[ -z "$FAILED" ]
