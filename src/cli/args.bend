import Base
import ../application/common.bend as C
import ../domain/pool.bend as P

type Option is Data:
  Option{name: String, value: String}

type Args is Data:
  Args{words: +List<String>, options: +List<Option>}

def lookup(options: +List<Option>, +name: String) -> String:
  match options:
    case Nil{}:
      ""
    case Con{Option{k, v}, rest}:
      Bool.pick(String, String.eq(k, name), v, lookup(rest, name))

def get(args: Args, name: String) -> String:
  Args{_, options} = args
  lookup(options, name)

def has(args: Args, name: String) -> Bool:
  Bool.not(String.is_empty(get(args, name)))

def required(+args: Args, +name: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +v : String = get(args, name)
    C.usage(P.present(v), "Missing required option. Run git inn -h for help.")
    return v

def owner(args: Args) -> C.TaskIO(String):
  do C.TaskIO<String>:
    configured : String <- C.env("REPO_POOL_OWNER")
    thread : String <- C.env("CODEX_THREAD_ID")
    +v : String = C.nonempty(get(args, "--owner"), C.nonempty(configured, thread))
    C.usage(P.present(v), "Supply --owner or REPO_POOL_OWNER.")
    return v

def allowed(options: +List<Option>, +names: +List<String>) -> Bool:
  match options:
    case Nil{}:
      True{}
    case Con{Option{name, _}, rest}:
      C.contains(names, name) && allowed(rest, names)

def only(args: Args, names: +List<String>) -> C.TaskIO(Unit):
  Args{_, options} = args
  C.usage(allowed(options, "--pool" <> "--json" <> names), "Unsupported option for this command.")

def words(args: Args) -> +List<String>:
  Args{w, _} = args
  w

def flag(s: String) -> Bool:
  C.contains(["--json", "--path", "--show-tokens", "--help", "-h", "--version", "--details", "--include-heartbeats",
              "--watch", "--table", "--fast", "--sandbox", "--probe-remote", "--dry-run", "--apply", "--legacy-stopped"], s)

def takes_value(s: String) -> Bool:
  C.contains(["--rooms", "--source", "--pool", "--name", "--base-branch", "--remote", "--sync", "--repo", "--owner", "--task",
              "--session", "--prefer", "--token", "--action", "--limit", "--stale-minutes", "--before",
              "--root", "--interval", "--width", "--color", "--time-zone"], s)

# SQLite sequences extend beyond Bend's Nat range. Keep the cursor decimal
# through validation and let SQLite cast the bound text to a signed integer.
def before(raw: String) -> C.TaskIO(String):
  match raw:
    case "":
      C.TaskIO.pure(String, "")
    case text:
      do C.TaskIO<String>:
        +digits : String = Nat.read.trim(text)
        +n : Nat = String.length(digits)
        valid : Bool = Nat.is_gt(n, 0n) && List.all(~&2, ~Char, ~Char.is_digit, String.to_list(digits))
          && (Nat.is_lt(n, 19n) || (Nat.is_eq(n, 19n) && String.is_le(digits, "9223372036854775807")))
        C.usage(valid, "Expected a positive SQLite sequence number.")
        return digits

def parse(xs: List<String>, +words_rev: +List<String>, +opts: +List<Option>, pending: String) -> C.TaskIO(Args):
  match xs pending:
    case Nil{} "":
      C.TaskIO.pure(Args, Args{List.reverse(&2, String, words_rev), opts})
    case Nil{} _:
      C.fail(Args, 2, "usage", "Missing option value.")
    case Con{+raw, rest} "":
      do C.TaskIO<Args>:
        +inline : Bool = String.starts_with(raw, "--token=")
        +s : String = Bool.pick(String, inline, "--token", raw)
        +value : String = String.drop(raw, 8n)
        C.usage(Bool.not(inline) || P.present(value), "Expected a non-empty token.")
        C.usage(Bool.not(String.starts_with(s, "-")) || flag(s) || takes_value(s), "Unknown option. Run git inn -h for help.")
        C.usage(String.is_empty(lookup(opts, s)), "Duplicate option.")
        w : +List<String> = Bool.pick(+List<String>, flag(s) || takes_value(s), words_rev, s <> words_rev)
        +o : +List<Option> = Bool.pick(+List<Option>, flag(s), Option{s, "1"} <> opts, opts)
        next : +List<Option> = Bool.pick(+List<Option>, inline, Option{s, value} <> o, o)
        parse(rest, w, next, Bool.pick(String, takes_value(s) && Bool.not(inline), s, ""))
    case Con{+s, rest} name:
      do C.TaskIO<Args>:
        C.usage(P.present(s) && Bool.not(String.starts_with(s, "--")), "Expected a non-empty option value.")
        parse(rest, words_rev, Option{name, s} <> opts, "")

def read() -> C.TaskIO(Args):
  do C.TaskIO<Args>:
    argv : List<String> <- C.lift(List<String>, IO.args())
    parse(List.drop(&1, String, argv, 1n), [], [], "")

def session(args: Args) -> C.TaskIO(String):
  do C.TaskIO<String>:
    thread : String <- C.env("CODEX_THREAD_ID")
    +identity : String = C.nonempty(get(args, "--session"), thread)
    C.usage(P.present(identity), "Supply --session NAME or set CODEX_THREAD_ID.")
    return identity
