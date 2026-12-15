# Reservation-only status

> Archived for [Stage 7](https://github.com/bazer/the-git-inn/tree/37825da235100a28a6e825499cce4032d5e7e887). See the [current guides](../../README.md) for usage.

The full view inspects each working tree and its Git references. The fast
view reads all reservations with one SQLite query after locating the pool
and validating the repository filter. The remaining five child processes
in this run checked the pool path and permissions. No per-room Git or
marker probes ran. A separate [regression test](../../../tests/views.sh) puts
a failing Git executable on the search path and hides one registered clone.

| Independent clones | View | Median ms | Peak KiB | Child processes |
| ---: | --- | ---: | ---: | ---: |
| 10 | Full | 387.24 | 12,084 | 215 |
| 10 | Fast | 11.87 | 9,848 | 5 |
| 50 | Full | 2,334.92 | 12,032 | 1,055 |
| 50 | Fast | 10.79 | 9,744 | 5 |
| 100 | Full | 6,023.04 | 14,516 | 2,105 |
| 100 | Fast | 18.11 | 9,748 | 5 |

These are local Linux measurements with Bend 2.0.41, Git 2.56.1 and
other builds running concurrently. Timings depend on machine load. Each
pair used the same clean, unreserved clones of one local bare repository
with no history events and an explicit `REPO_POOL`. The table shows median
wall time and maximum resident memory over three native JSON invocations.
The [driver](../../../tests/benchmark.py) counts child processes in a separate
`strace` run, excluding the timing wrapper and the client itself.

```sh
make build
python3 tests/benchmark.py ./bin/git-inn --compare-status --trace --runs 3
```
