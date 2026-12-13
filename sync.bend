import Base
import ./common.bend as C
import ./local.bend as Git
import ./remote.bend as Remote

type Snapshot is Data:
  Snapshot{git: Git.Info, tracking: Remote.Tracking}

def unavailable(reason: String) -> Snapshot:
  Snapshot{Git.Info{"", reason, "", ""}, Remote.unknown("")}

def base_head(git: Git.Info) -> String:
  Git.Info{_, _, _, head} = git
  head

def on_base(s: Snapshot, config: Remote.Config) -> Bool:
  Snapshot{git, _} = s
  String.eq(Git.branch(git), Remote.base(config))

# Inspect only local data. Status and claim preflight never fetch.
def inspect(+path: String, +config: Remote.Config) -> C.TaskIO(Snapshot):
  do C.TaskIO<Snapshot>:
    +git : Git.Info <- Git.inspect(path, Remote.base(config))
    tracking : Remote.Tracking <- Remote.inspect(path, base_head(git), config)
    return Snapshot{git, tracking}

def clean(s: Snapshot) -> String:
  Snapshot{git, Remote.Tracking{issue, _, _, _, _}} = s
  C.nonempty(Git.issue(git), issue)

def ready(+s: Snapshot, config: Remote.Config) -> String:
  C.nonempty(clean(s), Bool.pick(String, on_base(s, config), "", "wrong_branch"))

# Only fixed failure codes cross into SQLite and error responses. Once a
# reservation is saved, every Git failure must pass through Finish.
type Outcome is Data:
  Outcome{error: String, head: String}

def failed(reason: String) -> Outcome:
  Outcome{reason, ""}

def verify(+s: Snapshot, config: Remote.Config, +expected: String) -> Outcome:
  Snapshot{Git.Info{_, _, +head, base}, Remote.Tracking{_, _, tip, ahead, behind}} = s
  same = String.eq(head, expected) && String.eq(base, expected) && String.eq(tip, expected)
    && String.eq(ahead, "0") && String.eq(behind, "0")
  issue = C.nonempty(ready(s, config), Bool.pick(String, same, "", "sync_incomplete"))
  Outcome{issue, head}

def fast_forward(+path: String, +config: Remote.Config, +tip: String, problem: String) -> C.TaskIO(Outcome):
  match problem:
    case "":
      do C.TaskIO<Outcome>:
        # Use the exact commit we inspected, even if a background fetch
        # updates the tracking ref between inspection and merge.
        changed : Git.Output <- Git.git(path, ["-c", "submodule.recurse=false", "-c", "merge.autoStash=false",
          "-c", "branch." ++ Remote.base(config) ++ ".mergeOptions=", "merge", "--ff-only",
          "--no-autostash", "--no-overwrite-ignore", "--no-edit", "--no-squash", "--no-stat", tip])
        after : Snapshot <- inspect(path, config)
        return Bool.pick(Outcome, Git.ok(changed), verify(after, config, tip), failed("fast_forward_failed"))
    case issue:
      C.TaskIO.pure(Outcome, failed(issue))

def after_fetch(path: String, +config: Remote.Config, fetched: Bool, +s: Snapshot) -> C.TaskIO(Outcome):
  match fetched:
    case False{}:
      C.TaskIO.pure(Outcome, failed("fetch_failed"))
    case True{}:
      Snapshot{_, Remote.Tracking{_, _, tip, _, _}} = s
      fast_forward(path, config, tip, ready(s, config))

def update(+path: String, problem: String, config: Remote.Config, s: Snapshot) -> C.TaskIO(Outcome):
  match problem config:
    case "" Remote.Config{_, "", _}:
      Snapshot{Git.Info{_, _, head, _}, _} = s
      C.TaskIO.pure(Outcome, Outcome{"", head})
    case "" Remote.Config{+base, +remote, identity}:
      do C.TaskIO<Outcome>:
        # Explicit source + destination and an empty refmap avoid updating
        # other refs via remote.*.fetch. A missing source fails the fetch.
        spec : String = "+refs/heads/" ++ base ++ ":" ++ Remote.upstream(remote, base)
        fetched : Git.Output <- Git.git_timeout(path, ["fetch", "--no-recurse-submodules", "--no-tags",
          "--no-prune", "--no-prune-tags", "--no-write-fetch-head", "--refmap=", "--no-auto-maintenance", remote, spec], 120000)
        +cfg : Remote.Config = Remote.Config{base, remote, identity}
        checked : Snapshot <- inspect(path, cfg)
        after_fetch(path, cfg, Git.ok(fetched), checked)
    case issue _:
      C.TaskIO.pure(Outcome, failed(issue))

def switch_base(+path: String, +config: Remote.Config, problem: String) -> C.TaskIO(Outcome):
  match problem:
    case "":
      do C.TaskIO<Outcome>:
        changed : Git.Output <- Git.git(path, ["switch", "--no-guess", "--no-recurse-submodules",
          "--no-overwrite-ignore", Remote.base(config)])
        +after : Snapshot <- inspect(path, config)
        issue : String = Bool.pick(String, Git.ok(changed), ready(after, config), "switch_failed")
        update(path, issue, config, after)
    case issue:
      C.TaskIO.pure(Outcome, failed(issue))

def run(+path: String, +config: Remote.Config, release: Bool) -> C.TaskIO(Outcome):
  do C.TaskIO<Outcome>:
    +before : Snapshot <- inspect(path, config)
    switch : Bool = release && Bool.not(on_base(before, config))
    Bool.pick(C.TaskIO(Outcome), switch, switch_base(path, config, clean(before)),
      update(path, ready(before, config), config, before))
