# Linux CI measurements

## Stage 7 baseline

[PR #33](https://github.com/bazer/the-git-inn/actions/runs/49151685780)
ran at `f192f02` on GitHub's Ubuntu 24.04.5 x86-64 image
`20261129.29.1`, runner 2.338.2. Timings use the first and last log
timestamps. Setup starts at the Linux action, checks at the Make step.
Totals include checkout and cleanup. The old logs omitted RAM, CPU count
and peak RSS. The new logs include all three.

| Job | Setup | Checks | Total |
| --- | ---: | ---: | ---: |
| [Source](https://github.com/bazer/the-git-inn/actions/runs/49151685780/job/151199772778) | 46 s | 3,992 s | 4,044 s |
| [Native](https://github.com/bazer/the-git-inn/actions/runs/49151685780/job/151199772962) | 42 s | 229 s | 275 s |
| [Proofs](https://github.com/bazer/the-git-inn/actions/runs/49151685780/job/151199773096) | 89 s | 6 s | 97 s |

The jobs consumed about 73.6 runner minutes in total. Source spent
489 s in integration, 363 s in sync and 359 s in migrations. The two
native compilations took 62 s each. The slowest native suites were views
(20 s, including two source comparisons) and watch (13 s).

## Local experiments

On a shared Linux x86-64 host with 24 logical CPUs and 62 GiB RAM,
`ef65653` has the same application and workflow as the baseline. Use
`/usr/bin/time -f '%e s %M KiB'` with [these commands](guide.md#reproduce-linux-ci).
Max RSS is the largest individual process in a command's tree. Concurrent
processes can consume more together. These measurements exclude tool setup.

| Experiment | Elapsed | Max RSS |
| --- | ---: | ---: |
| Original source, `make check-instructions` | 202.1 s | 2,589,780 KiB |
| Same suite after JS emission | 2.3 s | 65,172 KiB |
| All 18 suites after emission, two workers | 80.0 s | 129,836 KiB |
| All 18 suites after emission, four workers | 47.1 s | 138,376 KiB |
| Default native build | 64.6 s | 3,115,948 KiB |
| Original native integration and packaging, already built | 84.3 s | 2,503,248 KiB |
| Proofs, examples and mutations | 5.3 s | 202,812 KiB |

One JS emission took 6.9 s and 2,455,048 KiB. Running the three groups
separately took 25.9, 22.5 and 16.5 s including emission. Four concurrent
suites per runner keep the slow terminal and timeout fixtures from
serializing all tests. Three machines repeat setup and emission but bound
the waiting time. The native job took 47.8 s including the build, install
and package, identity took 31.1 s and proofs took 3.8 s. Load varied while
other builds shared the host.

## Coverage and isolation

`make list-suites` drives both runners. The [partition test](../tests/ci-shard.sh)
registers an extra suite, compares the full execution list, then makes
that suite fail and requires a nonzero result from the actual dispatcher.
The native job retains eight-way contention, crash, rollback, staged install,
cross-runtime output and packaging checks. The proof job also runs both
negative mutations. The source jobs reuse compiler output only within
a single verified checkout. Each CLI call has a separate process, working
directory, arguments, signals and exit status.

Bend and SQLite downloads took about two seconds together in the baseline
native job. Reusing the verified toolchain in each job avoids repeated
downloads per suite. Cross-run executable caches would introduce another
trust boundary. Each runner instead verifies its inputs and compiles only
what it needs. Publication uses a separate manual workflow.
