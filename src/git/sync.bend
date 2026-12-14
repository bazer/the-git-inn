import Base
import ../domain/readiness.bend as G
import ../application/common.bend as C
import ./local.bend as Git
import ./remote.bend as Remote

def unavailable(reason: G.Check) -> G.Snapshot:
  G.Snapshot{G.Info{"", reason, "", ""}, Remote.unknown(G.Eligible{})}

def base_head(git: G.Info) -> String:
  G.Info{_, _, _, head} = git
  head

# Inspect only local data. Status and claim preflight never fetch.
def snapshot(+reader: Git.Reader, +config: G.Config) -> C.TaskIO(G.Snapshot):
  do C.TaskIO<G.Snapshot>:
    +git : G.Info <- Git.inspect(reader, Remote.base(config))
    tracking : G.Tracking <- Remote.read_tracking(reader, base_head(git), config)
    return G.Snapshot{git, tracking}

def inspect(path: String, config: G.Config) -> C.TaskIO(G.Snapshot):
  snapshot(Git.Reader{path, False{}}, config)

# Only fixed failure codes cross into SQLite and error responses. Once a
# reservation is saved, every Git failure must pass through Finish.
def failed(reason: G.Check) -> G.Outcome:
  G.Outcome{reason, ""}

def fast_forward(+path: String, +config: G.Config, +tip: String, problem: G.Check) -> C.TaskIO(G.Outcome):
  match problem:
    case G.Eligible{}:
      do C.TaskIO<G.Outcome>:
        # Use the exact commit we inspected, even if a background fetch
        # updates the tracking ref between inspection and merge.
        changed : Git.Output <- Git.mutate(path, ["-c", "submodule.recurse=false", "-c", "merge.autoStash=false",
          "-c", "branch." ++ Remote.base(config) ++ ".mergeOptions=", "merge", "--ff-only",
          "--no-autostash", "--no-overwrite-ignore", "--no-edit", "--no-squash", "--no-stat", tip], 15000)
        after : G.Snapshot <- inspect(path, config)
        return Bool.pick(G.Outcome, Git.ok(changed), G.verify(after, config, tip), failed(G.Ineligible{G.FastForwardFailed{}}))
    case issue:
      C.TaskIO.pure(G.Outcome, failed(issue))

def after_fetch(path: String, +config: G.Config, fetched: Bool, +s: G.Snapshot) -> C.TaskIO(G.Outcome):
  match fetched:
    case False{}:
      C.TaskIO.pure(G.Outcome, failed(G.Ineligible{G.FetchFailed{}}))
    case True{}:
      G.Snapshot{_, G.Tracking{_, _, tip, _, _}} = s
      fast_forward(path, config, tip, G.ready(s, config))

def update(+path: String, problem: G.Check, config: G.Config, s: G.Snapshot) -> C.TaskIO(G.Outcome):
  match problem config:
    case G.Eligible{} G.Config{_, "", _}:
      G.Snapshot{G.Info{_, _, head, _}, _} = s
      C.TaskIO.pure(G.Outcome, G.Outcome{G.Eligible{}, head})
    case G.Eligible{} G.Config{+base, +remote, identity}:
      do C.TaskIO<G.Outcome>:
        # Explicit source + destination and an empty refmap avoid updating
        # other refs via remote.*.fetch. A missing source fails the fetch.
        spec : String = "+refs/heads/" ++ base ++ ":" ++ Remote.upstream(remote, base)
        fetched : Git.Output <- Git.mutate(path, ["fetch", "--no-recurse-submodules", "--no-tags",
          "--no-prune", "--no-prune-tags", "--no-write-fetch-head", "--refmap=", "--no-auto-maintenance", remote, spec], 120000)
        +cfg : G.Config = G.Config{base, remote, identity}
        checked : G.Snapshot <- inspect(path, cfg)
        after_fetch(path, cfg, Git.ok(fetched), checked)
    case issue _:
      C.TaskIO.pure(G.Outcome, failed(issue))

# Only suppress the fetch after ready() has checked the actual upstream,
# remote identity and unpublished base commits against local tracking data.
def target(config: G.Config, local: Bool) -> G.Config:
  Bool.pick(G.Config, local, G.Config{"", "", ""}, config)

def switch_base(+path: String, +config: G.Config, problem: G.Check, local: Bool) -> C.TaskIO(G.Outcome):
  match problem:
    case G.Eligible{}:
      do C.TaskIO<G.Outcome>:
        changed : Git.Output <- Git.mutate(path, ["switch", "--no-guess", "--no-recurse-submodules",
          "--no-overwrite-ignore", Remote.base(config)], 15000)
        +after : G.Snapshot <- inspect(path, config)
        issue : G.Check = Bool.pick(G.Check, Git.ok(changed), G.ready(after, config), G.Ineligible{G.SwitchFailed{}})
        update(path, issue, target(config, local), after)
    case issue:
      C.TaskIO.pure(G.Outcome, failed(issue))

def run(+path: String, +config: G.Config, release: Bool, +local: Bool) -> C.TaskIO(G.Outcome):
  do C.TaskIO<G.Outcome>:
    +before : G.Snapshot <- inspect(path, config)
    switch : Bool = release && Bool.not(G.on_base(before, config))
    Bool.pick(C.TaskIO(G.Outcome), switch, switch_base(path, config, G.clean(before), local),
      update(path, G.ready(before, config), target(config, local), before))
