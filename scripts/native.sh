#!/bin/bash
set -euo pipefail
bend=$1
shift
# Compile a snapshot so a concurrent source launch always sees its own module.
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp --parents "$@" "$tmp/"
{
    echo "import Base"
    echo "import ../application/common.bend as C"
    echo 'def identity() -> C.TaskIO(String):'
    printf '  C.TaskIO.pure(String, "'
    sed '$!s/$/\\n/' bin/identity | tr -d '\n'
    echo '")'
} >"$tmp/cli/build.bend"
"$bend" "$tmp/main.bend" -o bin/git-inn
