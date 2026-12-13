import Base

type Problem is Data:
  Diagnostic{status: U32, message: String}
  Unhealthy{report: String}

def TaskIO(-A: Type) -> Type:
  IO(Result<&1, &1, Problem, A>)

def TaskIO.pure(-A: Type, value: A) -> TaskIO(A):
  IO.pure(Result<&1, &1, Problem, A>, Done{value})

def TaskIO.next(-A: Type, -B: Type, f: A -> TaskIO(B), result: Result<&1, &1, Problem, A>) -> TaskIO(B):
  match result:
    case Fail{issue}:
      IO.pure(Result<&1, &1, Problem, B>, Fail{issue})
    case Done{x}:
      f(x)

def TaskIO.bind(-A: Type, -B: Type, m: TaskIO(A), f: A -> TaskIO(B)) -> TaskIO(B):
  IO.bind(Result<&1, &1, Problem, A>, Result<&1, &1, Problem, B>, m, TaskIO.next(A, B, f))

# Keep failures as values until the outermost command has cleaned up.
def lift(-A: Type, action: IO(A)) -> TaskIO(A):
  IO.bind(A, Result<&1, &1, Problem, A>, action, TaskIO.pure(A))

def reject(-A: Type, issue: Problem) -> TaskIO(A):
  IO.pure(Result<&1, &1, Problem, A>, Fail{issue})

def abort(-A: Type, status: U32, message: String) -> TaskIO(A):
  reject(A, Diagnostic{status, message})

# Retain the first failure if cleanup itself also fails.
def cleaned(-A: Type, original: Result<&1, &1, Problem, A>, cleanup: Result<&1, &1, Problem, Unit>) -> Result<&1, &1, Problem, A>:
  match original cleanup:
    case Fail{issue} _:
      Fail{issue}
    case Done{_} Fail{issue}:
      Fail{issue}
    case Done{x} Done{_}:
      Done{x}

def finally(-A: Type, action: TaskIO(A), cleanup: TaskIO(Unit)) -> TaskIO(A):
  do IO<Result<&1, &1, Problem, A>>:
    original : Result<&1, &1, Problem, A> <- action
    outcome : Result<&1, &1, Problem, Unit> <- cleanup
    return cleaned(A, original, outcome)

# Transfer ownership to the caller only after setup has succeeded.
def transfer(-A: Type, original: Result<&1, &1, Problem, A>, cleanup: TaskIO(Unit)) -> TaskIO(A):
  match original:
    case Done{value}:
      TaskIO.pure(A, value)
    case Fail{issue}:
      finally(A, reject(A, issue), cleanup)

def on_error(-A: Type, action: TaskIO(A), cleanup: TaskIO(Unit)) -> TaskIO(A):
  do IO<Result<&1, &1, Problem, A>>:
    original : Result<&1, &1, Problem, A> <- action
    transfer(A, original, cleanup)

# Only pass fixed diagnostic strings here. User data is encoded by SQLite JSON.
def fail(-A: Type, status: U32, code: String, message: String) -> TaskIO(A):
  abort(A, status, "{\"error\":{\"code\":\"" ++ code ++ "\",\"message\":\"" ++ message ++ "\"}}")

def require(ok: Bool, status: U32, code: String, message: String) -> TaskIO(Unit):
  match ok:
    case True{}:
      TaskIO.pure(Unit, Unit{})
    case False{}:
      fail(Unit, status, code, message)

def usage(ok: Bool, message: String) -> TaskIO(Unit):
  require(ok, 2, "usage", message)

def checked(-A: Type, r: Result<&1, &1, U32 & String, A>, message: String) -> TaskIO(A):
  match r:
    case Done{value}:
      TaskIO.pure(A, value)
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

def env(name: String) -> TaskIO(String):
  do TaskIO<String>:
    r : Result<&1, &1, U32 & String, String> <- lift(Result<&1, &1, U32 & String, String>, IO.get_env(name))
    return env_value(r)

def number(n: Maybe<&2, Nat>) -> TaskIO(Nat):
  match n:
    case Some{v}:
      TaskIO.pure(Nat, v)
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

def name(+s: String) -> TaskIO(Unit):
  usage(initial(s) && Bool.not(String.eq(s, "auto")) && Nat.is_le(String.length(s), 100n)
    && List.all(~&2, ~Char, ~(c => valid_char(c)), String.to_list(s)), "Invalid repository or checkout name.")
