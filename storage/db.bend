import Base
import ../application/common.bend as C
# bend-kit-sqlite 0.1.0.2
import 0x541e18196d74b5837e33acb4d6c3db64/sqlite.bend as S

# Always finalize statements before closing their connection. Closing a
# connection rolls back any unfinished transaction, including a preview.
def error(-A: Type, code: U32) -> C.TaskIO(A):
  match code:
    case 5:
      C.fail(A, 3, "busy", "Another operation holds the lock.")
    case 6:
      C.fail(A, 3, "busy", "The database is locked.")
    case _:
      C.fail(A, 1, "sqlite_error", "SQLite failed. Inspect status before retrying.")

def unwrap(-A: Type, r: Result<&1, &1, U32 & String, A>) -> C.TaskIO(A):
  match r:
    case Done{value}:
      C.TaskIO.pure(A, value)
    case Fail{(code, _)}:
      error(A, code)

def run(-A: Type, io: IO(Result<&1, &1, U32 & String, A>)) -> C.TaskIO(A):
  IO.bind(Result<&1, &1, U32 & String, A>, Result<&1, &1, C.Problem, A>, io, unwrap(A))

def open(path: String) -> C.TaskIO(U32):
  run(U32, S.db.open(path))

def close(db: U32) -> C.TaskIO(Unit):
  run(Unit, S.db.close(db))

def bind_all(args: List<String>, +stmt: U32, +index: U32) -> C.TaskIO(Unit):
  match args:
    case Nil{}:
      C.TaskIO.pure(Unit, Unit{})
    case Con{arg, rest}:
      do C.TaskIO<Unit>:
        run(Unit, S.stmt.bind.text(stmt, index, arg))
        bind_all(rest, stmt, U32.add(index, 1))

def prepare(db: U32, sql: String, args: List<String>) -> C.TaskIO(U32):
  do C.TaskIO<U32>:
    +stmt : U32 <- run(U32, S.stmt.prepare(db, sql))
    C.on_error(Unit, bind_all(args, stmt, 1), run(Unit, S.stmt.finalize(stmt)))
    return stmt

def step(stmt: U32) -> C.TaskIO(Bool):
  run(Bool, S.stmt.step(stmt))

def finalize(stmt: U32) -> C.TaskIO(Unit):
  run(Unit, S.stmt.finalize(stmt))

def execute(db: U32, sql: String, args: List<String>) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    +stmt : U32 <- prepare(db, sql, args)
    row : Bool <- C.finally(Bool, step(stmt), finalize(stmt))
    return Unit{}

def exec(db: U32, sql: String) -> C.TaskIO(Unit):
  execute(db, sql, [])

def columns(n: Nat, +stmt: U32, +index: U32) -> C.TaskIO(List<String>):
  match n:
    case 0n:
      C.TaskIO.pure(List<String>, [])
    case 1n+p:
      do C.TaskIO<List<String>>:
        value : String <- run(String, S.stmt.column.text(stmt, index))
        rest : List<String> <- columns(p, stmt, U32.add(index, 1))
        return value <> rest

# Read a single row. The empty list means no row, never a failed query.
def row(db: U32, sql: String, args: List<String>, width: Nat) -> C.TaskIO(List<String>):
  do C.TaskIO<List<String>>:
    +stmt : U32 <- prepare(db, sql, args)
    C.finally(List<String>, (do C.TaskIO<List<String>>:
      found : Bool <- step(stmt)
      values : List<String> <- columns(Bool.pick(Nat, found, width, 0n), stmt, 0)
      return values
    ), finalize(stmt))

def scalar_value(values: List<String>) -> String:
  match values:
    case Nil{}:
      ""
    case Con{v, _}:
      v

def scalar(db: U32, sql: String, args: List<String>) -> C.TaskIO(String):
  do C.TaskIO<String>:
    values : List<String> <- row(db, sql, args, 1n)
    return scalar_value(values)

def now(db: U32) -> C.TaskIO(Nat):
  do C.TaskIO<Nat>:
    stamp : String <- scalar(db, "SELECT strftime('%s','now') || substr(strftime('%f','now'),4)", [])
    C.number(Nat.read(stamp))

def random_part() -> C.TaskIO(String):
  do C.TaskIO<String>:
    r : Result<&1, &1, U32 & String, U32> <- C.lift(Result<&1, &1, U32 & String, U32>, IO.random_u32())
    word : U32 <- C.checked(U32, r, "Cannot generate a random identifier.")
    +digits : String = U32.hex(word)
    return String.repeat("0", Nat.sub(8n, String.length(digits))) ++ digits

def random_id() -> C.TaskIO(String):
  do C.TaskIO<String>:
    a : String <- random_part()
    b : String <- random_part()
    c : String <- random_part()
    d : String <- random_part()
    return a ++ b ++ c ++ d

# A separate connection per checkout holds a short-lived SQLite writer lock
# across both pool transactions. A busy checkout is skippable for claim auto.
def acquired(+stmt: U32, result: Result<&1, &1, U32 & String, Bool>) -> C.TaskIO(Bool):
  match result:
    case Done{_}:
      do C.TaskIO<Bool>:
        run(Unit, S.stmt.finalize(stmt))
        return True{}
    case Fail{(code, _)}:
      do C.TaskIO<Bool>:
        ignored : Result<&1, &1, U32 & String, Unit> <- C.lift(Result<&1, &1, U32 & String, Unit>, S.stmt.finalize(stmt))
        C.require(U32.is_eq(code, 5), 1, "lock_failed", "Cannot lock checkout.")
        return False{}

def try_lock(db: U32) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    +stmt : U32 <- prepare(db, "BEGIN IMMEDIATE", [])
    result : Result<&1, &1, U32 & String, Bool> <- C.lift(Result<&1, &1, U32 & String, Bool>, S.stmt.step(stmt))
    acquired(stmt, result)
