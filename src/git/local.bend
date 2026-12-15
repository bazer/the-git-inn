import Base
# bend-kit-files 0.5.0.0
import 0x65df81c37d98f9197002df5c678ce535/files.bend as Fs
import ../domain/readiness.bend as G
import ../application/common.bend as C

# Process.run passes literal argv entries. Git output and errors can contain
# private paths and credentials, so failures only expose operation codes.
type Output is Data:
  Output{ok: Bool, text: String}

def result(r: Result<&1, &1, U32 & String, U32 & (String & String)>) -> Output:
  match r:
    case Fail{_}:
      Output{False{}, ""}
    case Done{(code, (out, _))}:
      Output{U32.is_eq(code, 0), out}

def process(program: String, args: List<String>, input: String, timeout: U32) -> C.TaskIO(Output):
  do C.TaskIO<Output>:
    r : Result<&1, &1, U32 & String, U32 & (String & String)> <-
      C.lift(Result<&1, &1, U32 & String, U32 & (String & String)>, Process.run(program, args, input, 1048576, timeout))
    return result(r)

def run(program: String, args: List<String>) -> C.TaskIO(Output):
  process(program, args, "", 15000)

def ok(r: Output) -> Bool:
  Output{success, _} = r
  success

def text(r: Output) -> String:
  Output{success, out} = r
  Bool.pick(String, success, out, "")

def line(r: Output) -> String:
  +s = text(r)
  String.take(s, Nat.sub(String.length(s), 1n))

# stat follows links, just like test -e/-f/-d. Keep the independent
# no-follow, effective owner and write access checks in coreutils.
def matches(directory: Bool, info: Result<&1, &1, U32 & String, Fs.Info>) -> Bool:
  match info:
    case Done{Fs.Info{Fs.Directory{}, _, _}}:
      directory
    case Done{Fs.Info{Fs.Regular{}, _, _}}:
      Bool.not(directory)
    case _:
      False{}

def kind(path: String, directory: Bool) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    info : Result<&1, &1, U32 & String, Fs.Info> <- C.lift(Result<&1, &1, U32 & String, Fs.Info>, Fs.stat(path))
    return matches(directory, info)

def test(flag: String, path: String) -> C.TaskIO(Bool):
  match flag:
    case "-e":
      C.lift(Bool, Fs.exists(path))
    case "-f":
      kind(path, False{})
    case "-d":
      kind(path, True{})
    case other:
      do C.TaskIO<Bool>:
        r : Output <- run("test", [other, path])
        return ok(r)

def canonical(path: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +r : Output <- run("realpath", ["-e", "--", path])
    C.usage(ok(r), "Path does not exist.")
    return line(r)

def basename(path: String) -> String:
  List.foldl(~&2, ~String, ~String, ~(a => b => b), String.split(path, '/'), "")

def environment(command: List<String>) -> List<String>:
  List.append(&1, String,
    ["-u", "GIT_DIR", "-u", "GIT_WORK_TREE", "-u", "GIT_COMMON_DIR", "-u", "GIT_INDEX_FILE",
     "-u", "GIT_PREFIX", "-u", "GIT_CONFIG_PARAMETERS", "-u", "GIT_CONFIG_COUNT",
     "-u", "GIT_OBJECT_DIRECTORY", "-u", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "-u", "GIT_NAMESPACE",
     "GIT_TERMINAL_PROMPT=0", "GIT_OPTIONAL_LOCKS=0", "GIT_NO_LAZY_FETCH=1",
     "GIT_NO_REPLACE_OBJECTS=1"], command)

def git_args(path: String, args: List<String>, extra: List<String>) -> List<String>:
  environment(List.append(&1, String, extra, "git" <> "-C" <> path <> args))

def git_env(path: String, args: List<String>, extra: List<String>, timeout: U32) -> C.TaskIO(Output):
  process("env", git_args(path, args, extra), "", timeout)

def git_timeout(path: String, args: List<String>, timeout: U32) -> C.TaskIO(Output):
  git_env(path, args, [], timeout)

def git(path: String, args: List<String>) -> C.TaskIO(Output):
  git_timeout(path, args, 15000)

# Only read probes in a view opt into parent-death cleanup. setpriv and
# env both exec in place, keeping Process.run's PID and deadline intact.
type Reader is Data:
  Reader{path: String, guarded: Bool}

def guard_available() -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    check : Output <- run("setpriv", ["--pdeathsig", "KILL", "--", "true"])
    return ok(check)

def read(reader: Reader, args: List<String>) -> C.TaskIO(Output):
  match reader:
    case Reader{path, False{}}:
      git(path, args)
    case Reader{path, True{}}:
      run("setpriv", "--pdeathsig" <> "KILL" <> "--" <> "env" <> git_args(path, args, []))

# SQLite releases the checkout gate if the CLI dies. Keep an independent
# Linux flock in the Git process itself until that mutation has stopped.
def mutate(+path: String, args: List<String>, timeout: U32) -> C.TaskIO(Output):
  process("flock", List.append(&1, String, ["-n", "-F", path ++ "/.git/repo-pool-bend.db", "env"],
    git_args(path, args, [])), "", timeout)

def validate_branch(+base: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    r : Output <- run("git", ["check-ref-format", "refs/heads/" ++ base])
    C.usage(ok(r) && Bool.not(String.starts_with(base, "-") || C.contains(["HEAD", "@"], base)), "Invalid branch name.")

# The independent clone must still be at the registered canonical path.
def independent_read(+reader: Reader) -> C.TaskIO(Bool):
  Reader{+path, _} = reader
  do C.TaskIO<Bool>:
    +dir : String = path ++ "/.git"
    directory : Bool <- test("-d", dir)
    link : Bool <- test("-L", dir)
    shared : Bool <- test("-e", dir ++ "/worktrees")
    other : Bool <- test("-e", dir ++ "/repo-pool.owner.json")
    root : Output <- read(reader, ["rev-parse", "--show-toplevel"])
    return directory && Bool.not(link || shared || other) && String.eq(line(root), path)

def independent(path: String) -> C.TaskIO(Bool):
  independent_read(Reader{path, False{}})

# Emit only fixed tags. An operation wins even if a lock was found first.
type Activity is Data:
  Idle{}
  Locked{}
  InProgress{}

def activity(path: String) -> C.TaskIO(Activity):
  do C.TaskIO<Activity>:
    +r : Output <- run("find", [path ++ "/.git", "-maxdepth", "1", "(",
      "-name", "MERGE_HEAD", "-o", "-name", "CHERRY_PICK_HEAD", "-o", "-name", "REVERT_HEAD",
      "-o", "-name", "BISECT_START", "-o", "-name", "rebase-merge", "-o", "-name", "rebase-apply",
      "-o", "-name", "sequencer", ")", "-printf", "O", "-quit", "-o", "-name", "*.lock", "-printf", "L"])
    return Bool.pick(Activity, ok(r) && Bool.not(String.contains(text(r), "O")),
      Bool.pick(Activity, String.is_empty(text(r)), Idle{}, Locked{}), InProgress{})

def idle(state: Activity) -> Bool:
  match state:
    case Idle{}:
      True{}
    case _:
      False{}

def quiet(path: String) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    state : Activity <- activity(path)
    return idle(state)

def assess(idle: Bool, attached: Bool, commits: Bool, +status: Output) -> G.Check:
  match idle attached commits:
    case False{} _ _:
      G.Ineligible{G.GitInProgress{}}
    case True{} False{} _:
      G.Ineligible{G.DetachedHead{}}
    case True{} True{} False{}:
      G.Ineligible{G.MissingCommit{}}
    case True{} True{} True{}:
      Bool.pick(G.Check, ok(status), Bool.pick(G.Check, String.is_empty(text(status)), G.Eligible{}, G.Ineligible{G.DirtyCheckout{}}), G.Ineligible{G.GitFailed{}})

def inspect(+reader: Reader, base: String, quiet_now: Bool) -> C.TaskIO(G.Info):
  do C.TaskIO<G.Info>:
    ref : Output <- read(reader, ["symbolic-ref", "--quiet", "HEAD"])
    +target : String = line(ref)
    +head : Output <- read(reader, ["rev-parse", "--verify", "HEAD^{commit}"])
    +first : Output <- read(reader, ["rev-parse", "--verify", "refs/heads/" ++ base ++ "^{commit}"])
    files : Output <- read(reader, ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=none"])
    return G.Info{String.drop(target, 11n), assess(quiet_now, String.starts_with(target, "refs/heads/"),
      ok(head) && ok(first), files), line(head), line(first)}
