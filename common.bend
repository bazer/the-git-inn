import Base

# Only pass fixed diagnostic strings here. User data is encoded by SQLite JSON.
def fail(-A: Type, status: U32, code: String, message: String) -> IO(A):
  IO.die(A, status, "{\"error\":{\"code\":\"" ++ code ++ "\",\"message\":\"" ++ message ++ "\"}}")

def require(ok: Bool, status: U32, code: String, message: String) -> IO(Unit):
  match ok:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      fail(Unit, status, code, message)

def usage(ok: Bool, message: String) -> IO(Unit):
  require(ok, 2, "usage", message)

def checked(-A: Type, r: Result<&1, &1, U32 & String, A>, message: String) -> IO(A):
  match r:
    case Done{value}:
      IO.pure(A, value)
    case Fail{_}:
      fail(A, 1, "io_error", message)

def nonempty(+value: String, fallback: String) -> String:
  Bool.pick(String, String.is_empty(value), fallback, value)

def env_value(r: Result<&1, &1, U32 & String, String>) -> String:
  match r:
    case Done{value}:
      value
    case Fail{_}:
      ""

def env(name: String) -> IO(String):
  do IO<String>:
    r : Result<&1, &1, U32 & String, String> <- IO.get_env(name)
    return env_value(r)

def number(n: Maybe<&2, Nat>) -> IO(Nat):
  match n:
    case Some{v}:
      IO.pure(Nat, v)
    case None{}:
      fail(Nat, 1, "invalid_data", "Expected an integer in the pool database.")

def contains(items: +List<String>, item: String) -> Bool:
  List.contains(~String, ~String.eq, items, item)

def valid_char(+c: Char) -> Bool:
  Char.is_alpha(c) || Char.is_digit(c) || Char.is_eq(c, '-') || Char.is_eq(c, '_') || Char.is_eq(c, '.')

def initial(s: String) -> Bool:
  match s:
    case SNil{}:
      False{}
    case SCon{+c, _}:
      Char.is_alpha(c) || Char.is_digit(c)

def name(+s: String) -> IO(Unit):
  usage(initial(s) && Bool.not(String.eq(s, "auto")) && Nat.is_le(String.length(s), 100n)
    && List.all(~&2, ~Char, ~(c => valid_char(c)), String.to_list(s)), "Invalid repository or checkout name.")
