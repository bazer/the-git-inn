import Base
import 0x8a70e484ba69c9c0d8a7bf246f460cfb/process.bend as Proc
import ../application/common.bend as C
import ../storage/registry.bend as R
import ./local.bend as Git

def matches(r: Result<&1, &1, U32 & String, String>, expected: String) -> Bool:
  String.eq(Result.default(&1, &1, U32 & String, String, r, ""), expected)

def close_writer(pair: File & Result<&1, &1, U32 & String, Unit>) -> IO(Bool):
  (writer, result) = pair
  do IO<Bool>:
    File.close(writer)
    return Result.is_done(&1, &1, U32 & String, Unit, result)

def close_reader(pair: File & Result<&1, &1, U32 & String, String>, action: String) -> IO(Bool):
  (reader, result) = pair
  do IO<Bool>:
    File.close(reader)
    return matches(result, action ++ ": ok\n")

def finish(writer: File, reader: File, +commit: Bool) -> IO(Bool):
  do IO<Bool>:
    +action : String = Bool.pick(String, commit, "commit", "abort")
    sent : File & Result<&1, &1, U32 & String, Unit> <- File.write(writer, action ++ "\n")
    wrote : Bool <- close_writer(sent)
    reply : File & Result<&1, &1, U32 & String, String> <- File.read_line(reader, 32)
    confirmed : Bool <- close_reader(reply, action)
    return commit && wrote && confirmed

def decide(writer: File, reader: File, ready: Bool, check: C.TaskIO(Bool)) -> IO(Bool):
  match ready:
    case False{}:
      do IO<Bool>:
        File.close(writer)
        File.close(reader)
        return False{}
    case True{}:
      do IO<Bool>:
        decision : Result<&1, &1, C.Problem, Bool> <- check
        finish(writer, reader, Result.default(&1, &1, C.Problem, Bool, decision, False{}))

def ready() -> String:
  "start: ok\nprepare: ok\n"

def prepared(sent: File & Result<&1, &1, U32 & String, Unit>, reply: File & Result<&1, &1, U32 & String, String>, check: C.TaskIO(Bool)) -> IO(Bool):
  (writer, result) = sent
  (reader, lines) = reply
  wrote = Result.is_done(&1, &1, U32 & String, Unit, result)
  decide(writer, reader, wrote && matches(lines, ready()), check)

def drive(writer: File, reader: File, input: String, check: C.TaskIO(Bool)) -> IO(Bool):
  do IO<Bool>:
    sent : File & Result<&1, &1, U32 & String, Unit> <- File.write(writer, input)
    reply : File & Result<&1, &1, U32 & String, String> <- File.read(reader, U32.from_nat(String.length(ready())))
    prepared(sent, reply, check)

def child(r: Result<&1, &1, U32 & String, U32 & File & File & File>, input: String, check: C.TaskIO(Bool)) -> IO(Bool):
  match r:
    case Fail{_}:
      IO.pure(Bool, False{})
    case Done{(pid, (writer, (reader, errors)))}:
      do IO<Bool>:
        File.close(errors)
        committed : Bool <- drive(writer, reader, input, check)
        status : Result<&1, &1, U32 & String, U32> <- Proc.wait(pid)
        return committed && U32.is_eq(Result.default(&1, &1, U32 & String, U32, status, 1), 0)

def arguments(args: List<String>) -> +List<String>:
  match args:
    case Nil{}:
      []
    case arg <> rest:
      arg <> arguments(rest)

# File reads block in both runtimes. Supervise the entire exchange outside
# the CLI. The fixed pipeline isolates stderr and keeps timeout supervising
# cat if a descendant inherits Git's stdout. Bash defers the TERM trap until
# both children exit, so an unresponsive writer still gets the KILL deadline.
# pipefail propagates Git failures. Only Bend sees or writes protocol data.
def run(+path: String, input: String, check: C.TaskIO(Bool)) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    args : +List<String> = "--pdeathsig" <> "TERM" <> "--" <> "timeout" <> "--kill-after=1s" <> "15s"
      <> "bash" <> "-p" <> "-o" <> "pipefail" <> "-c" <> "trap : TERM; \"$@\" 2>/dev/null | cat" <> "cleanup"
      <> "setpriv" <> "--pdeathsig" <> "TERM" <> "--" <> "flock" <> "-n" <> "-F" <> R.marker(path) <> "env"
      <> arguments(Git.git_args(path, ["-c", "core.hooksPath=/dev/null", "-c", "hook.reference-transaction.enabled=false", "update-ref", "--stdin"], []))
    r : Result<&1, &1, U32 & String, U32 & File & File & File> <-
      C.lift(Result<&1, &1, U32 & String, U32 & File & File & File>, Proc.spawn("setpriv", args, [], "."))
    C.lift(Bool, child(r, input, check))
