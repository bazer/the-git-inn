#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/fixture.sh"

export TZ=America/New_York
repository seed
# UTC works even without a zoneinfo installation. Local zones still need the probe.
mkdir no-zoneinfo
printf '#!/bin/sh\ntouch "$PWD/probed"\nexit 1\n' >no-zoneinfo/head
chmod +x no-zoneinfo/head
PATH="$tmp/no-zoneinfo:$PATH" "$cli" --pool "$tmp/utc" pool create "$tmp/seed" --time-zone UTC >/dev/null
[[ ! -e probed ]]
PATH="$tmp/no-zoneinfo:$PATH" expect_error 2 invalid_time_zone --pool "$REPO_POOL" pool create "$tmp/seed" --time-zone Europe/Madrid
[[ -e probed ]]
for zone in Europe/Nowhere ../etc/localtime /etc/localtime zone.tab 'UTC0,M3,M10'; do
    expect_error 2 invalid_time_zone --pool "$REPO_POOL" pool create "$tmp/seed" --time-zone "$zone"
done
[[ ! -e $REPO_POOL ]]
"$cli" --pool "$REPO_POOL" pool create "$tmp/seed" --name local --time-zone Europe/Madrid >/dev/null
"$cli" doctor | jq -e '.time_zone=="Europe/Madrid" and .name=="local"' >/dev/null
expect_error 2 usage --pool "$REPO_POOL" pool create "$tmp/seed" --time-zone UTC
expect_error 2 usage status --time-zone Europe/Madrid
"$cli" status --table --width 110 >table
grep -q 'Europe/Madrid' table
grep -q 'Active$' table
grep -Eq 'free .*-$' table
echo 'PASS zone validation, immutable initialization and missing activity'

"$cli" book clock >/dev/null
sql "UPDATE leases SET updated_at=unixepoch('2025-03-30T01:00:00Z')*1000"
"$cli" status --table --width 110 >table
grep -q '03-30 03:00:00' table
"$cli" status --json | jq -e '.[0].lease.updated_at=="2025-03-30T01:00:00.000Z"' >/dev/null
"$cli" leave >/dev/null
sql "UPDATE events SET at=unixepoch('2025-03-30T00:59:59Z')*1000 WHERE kind='claimed';
     UPDATE events SET at=unixepoch('2025-03-30T01:00:00Z')*1000 WHERE kind='released';"
"$cli" history --table --width 120 >table
grep -q 'Time$' table
grep -q 'claimed .*03-30 01:59:59' table
grep -q 'released .*03-30 03:00:00' table
"$cli" history --json | jq -e '.[0].at=="2025-03-30T01:00:00.000Z" and .[1].at=="2025-03-30T00:59:59.000Z"' >/dev/null
"$cli" history --table --width 40 >table
! grep -q 'Europe/Madrid' table || fail 'zone without time column'
echo 'PASS UTC JSON and correct local times across the spring DST transition'

sql "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<4100)
     INSERT INTO events(at,kind,checkout,reservation_id,owner,task,operation)
     SELECT unixepoch('2025-12-01T23:59:59Z')*1000,'claimed','repo-0','r','o','batch','' FROM n;"
"$cli" history --limit 0 --table --width 120 >table
[[ $(grep -c '12-02 00:59:59' table) == 4100 ]]
grep -q 'claimed .*03-30 01:59:59' table
echo 'PASS conversion across multiple date batches, winter time and midnight'

sql "UPDATE events SET sequence=9223372036854775806 WHERE kind='released'"
"$cli" history --before 9223372036854775807 --limit 1 --json >page
grep -q '"sequence":9223372036854775806,' page
"$cli" history --before 9223372036854775806 --limit 1 --json | jq -e '.[0].task=="batch"' >/dev/null
"$cli" history --before 000000000000000000003 --json | jq -e 'length==1 and .[0].sequence==2' >/dev/null
for bad in 0 00 1x 1.5 +1 9223372036854775808 10000000000000000000; do
    expect_error 2 usage history --before "$bad"
done
echo 'PASS full signed SQLite sequence range and invalid pagination cursors'
