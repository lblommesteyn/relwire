#!/bin/bash
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
lean -o "$tmp/Wire.olean" verification/formal/Wire.lean
LEAN_PATH=$tmp lean verification/audit/Projection.lean
