#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
export AUDIT_CASES=$(mktemp)
trap 'rm -f "$AUDIT_CASES"' EXIT
dune exec verification/audit/generate.exe >"$AUDIT_CASES"
RELWIRE_TESTS=challenge verification/pins/run.sh
