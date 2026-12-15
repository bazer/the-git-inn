import Base
import ./catalog.bend as Catalog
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

def words(args: Args) -> +List<String>:
  Args{items, _} = args
  items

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

def allowed(options: +List<Option>, +names: +List<String>) -> Bool:
  match options:
    case Nil{}:
      True{}
    case Con{Option{name, _}, rest}:
      C.contains(names, name) && allowed(rest, names)

def flag(s: String) -> Bool:
  C.contains(Catalog.flags(), s)

def takes_value(s: String) -> Bool:
  C.contains(Catalog.values(), s)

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

def arguments(xs: List<String>, acc: +List<String>) -> +List<String>:
  match xs:
    case Nil{}:
      List.reverse(&2, String, acc)
    case head <> tail:
      arguments(tail, head <> acc)

def parse(xs: +List<String>, +words_rev: +List<String>, +opts: +List<Option>, pending: String) -> C.TaskIO(Args):
  match xs pending:
    case Nil{} "":
      C.TaskIO.pure(Args, Args{List.reverse(&2, String, words_rev), opts})
    case Nil{} _:
      C.fail(Args, 2, "usage", "Missing option value.")
    case Con{+s, rest} "":
      do C.TaskIO<Args>:
        +switch : Bool = flag(s)
        +value : Bool = takes_value(s)
        C.usage(Bool.not(String.starts_with(s, "-")) || switch || value, "Unknown option. Run git inn help commands.")
        C.usage(String.is_empty(lookup(opts, s)), "Duplicate option.")
        w : +List<String> = Bool.pick(+List<String>, switch || value, words_rev, s <> words_rev)
        next : +List<Option> = Bool.pick(+List<Option>, switch, Option{s, "1"} <> opts, opts)
        parse(rest, w, next, Bool.pick(String, value, s, ""))
    case Con{+s, rest} name:
      do C.TaskIO<Args>:
        C.usage(P.present(s) && Bool.not(String.starts_with(s, "--") || String.eq(s, "-h")), "Expected a non-empty option value.")
        parse(rest, words_rev, Option{name, s} <> opts, "")

def identity(args: Args) -> C.TaskIO(String):
  do C.TaskIO<String>:
    thread : String <- C.env("CODEX_THREAD_ID")
    fallback : String <- C.env("GIT_INN_SESSION")
    return C.nonempty(get(args, "--session"), C.nonempty(thread, fallback))

def session(args: Args) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +id : String <- identity(args)
    C.usage(P.present(id), "Supply --session NAME or set CODEX_THREAD_ID or GIT_INN_SESSION.")
    return id
