# Stage 13 build measurements

The eight handwritten rewrites cut median native build time by **36%**
and peak process memory by **61%**. The prebuilt native instructions test
still took about 0.39 s. With the new development launcher, repeating
`./git-inn help book` took **95 ms** and required no compilation.

## Compiler work

The [Stage 12 counter](../stage-12/bench/nodes.ts) counts tagged nodes in
lowered function bodies, including dependencies and repeated references.
We started with the original source and replaced one module at a time,
keeping all previous changes.

| Last change included | Nodes after load |
| --- | ---: |
| Baseline | 5,873,064 |
| Short help | 4,546,230 |
| Validation | 3,351,846 |
| Command routing | 1,424,001 |
| Sync mode names | 1,153,761 |
| UTC validation | 1,002,890 |

## Timings

Cells show median seconds (minimum–maximum) and the largest process RSS
in MiB. Each row has three samples per revision, except for five warm help
calls. The direct help command bypasses the launcher on both revisions.

| Operation | Baseline (s) | MiB | Stage 13A (s) | MiB |
| --- | ---: | ---: | ---: | ---: |
| Clean native build | 66.907 (66.652–67.607) | 7,108 | 42.701 (42.551–42.780) | 2,738 |
| Emit JavaScript | 14.708 (14.065–15.219) | 5,879 | 5.397 (5.236–5.490) | 1,886 |
| Run help directly from Bend | 14.746 (14.309–14.956) | 5,975 | 5.148 (5.090–5.165) | 1,745 |
| Check the catalog | 3.534 (3.509–3.625) | 1,197 | 1.223 (1.175–1.267) | 267 |
| Check main up to the SQLite diagnostic | 13.937 (13.887–14.334) | 4,138 | 4.219 (4.155–4.510) | 1,022 |
| Instructions, prebuilt native | 0.387 (0.385–0.390) | 13 | 0.386 (0.383–0.387) | 13 |
| Instructions, prebuilt JS | 2.146 (2.066–2.157) | 63 | 1.956 (1.937–1.978) | 62 |

Both revisions reached the expected foreign code diagnostic for SQLite
and other effects when checking the entire application with `--check-only`.
The builds and the isolated catalog check succeeded.

| Development launcher | Stage 13B (s) | MiB |
| --- | ---: | ---: |
| Help, empty cache | 5.385 (5.259–5.494) | 1,798 |
| Help, unchanged | 0.095 (0.093–0.101) | 44 |
| Help, first call after an edit | 5.313 (5.268–5.401) | 1,862 |
| Instructions, empty cache | 7.764 (7.705–7.786) | 1,734 |
| Instructions, unchanged | 2.666 (2.650–2.667) | 62 |

Each cold sample started without `bin/source-cache/`. Each edit changed
the first sentence of the booking help to a new value. The next call
showed that value. A deliberate type error printed a diagnostic and no
help. Restoring the original source reused the matching artifact.
The warm instructions test includes the cost of checking inputs for
each command. CI can still run the prebuilt JS directly.

## Method

We compared archived sources from `30d130e` (base), `5ab9790` (new CLI)
and `af78a39` (development launcher) on 17 December 2026. The
[commands and individual samples](samples.csv) follow the
[earlier method](../stage-12/bench/README.md#method-and-reproduction).
We used the same machine and local packages throughout. The tools were
Bend 2.0.41, Clang 23.1.7 with normal build flags and SQLite 3.55.0 on
openSUSE Tumbleweed x86-64 (Ryzen 9 5900X, 64 GiB RAM). Large builds
ran one at a time under an 8.5 GiB limit with swap disabled. The host
was shared. CI checks behavior and build counts instead of elapsed time.

The [72 command lines](../stage-12/bench/parity.py) produced identical
exit codes, stdout and stderr with both native and both prebuilt JS
clients and the new development launcher. Archives report an unknown
commit. The separate identity check covered the checkout revision.
