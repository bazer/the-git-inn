#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/src"
cp -r src/domain "$tmp/src/"
cp -r proofs "$tmp/"
sed -i '/case P.Blocked{P.Claim{}}:/,+1s/"claim"/"release"/' "$tmp/src/domain/phase.bend"
if "$1" "$tmp/proofs/PROOF.bend" --verdict >"$tmp/result" 2>&1; then
    echo 'The wrong phase encoding passed verification' >&2
    exit 1
fi
grep -q 'Location: Laws.phase_roundtrip' "$tmp/result" || { cat "$tmp/result"; exit 1; }
echo 'PASS phase_roundtrip rejects a blocked claim encoded as a blocked release'

sed -i '/def commit_binding/,/^$/s/Some{binding}/None{}/' "$tmp/src/domain/session.bend"
if "$1" "$tmp/proofs/SESSION_PROOF.bend" --verdict >"$tmp/result" 2>&1; then
    echo 'Dropping a binding on failed completion passed verification' >&2
    exit 1
fi
grep -q 'Location: binding_lifetime' "$tmp/result" || { cat "$tmp/result"; exit 1; }
echo 'PASS binding_lifetime rejects dropping a binding on failed completion'
