#!/usr/bin/env bash
# Exercise the CI entry point without changing the model in this checkout.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
# Nested make must use the absolute compiler path even with a BEND override.
unset MAKEFLAGS MFLAGS
export BEND
BEND=$(realpath "$(command -v "$1")")
cp -r Makefile scripts src proofs tests "$tmp/"
(
    cd "$tmp"
    sed -i '/^def commit_binding/,/^$/ {
        /case _:/i\    case P.Applied{_, P.Failed{P.Release{}}}:\n      None{}
    }' src/domain/session.bend
    for run in 1 2; do
        if bash scripts/ci.sh proofs >log 2>&1; then
            echo 'CI accepted a lost binding' >&2
            exit 1
        fi
        grep -Fq ": properties]" log || { cat log; exit 1; }
        grep -Fx 'FAIL seed=42 trial=6 reduced=book finish leave fail' log || { cat log; exit 1; }
        grep -Fx "make replay-properties STEPS='book finish leave fail'" log || { cat log; exit 1; }
    done
    if make replay-properties STEPS='book finish leave fail' >log 2>&1; then
        echo 'Replay accepted a lost binding' >&2
        exit 1
    fi
    grep -Fx 'FAIL replay' log || { cat log; exit 1; }
)
make replay-properties STEPS='book finish leave fail'
make properties
