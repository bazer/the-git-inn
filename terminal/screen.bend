import Base
import ../storage/db.bend as D
import ../application/views.bend as V
import ./display.bend as F
import ../application/common.bend as C
import ./zone.bend as Zone

type Query is Data:
  Query{history: Bool, repo: String, checkout: String, owner: String, beats: Bool, limit: Nat, before: String, minutes: Nat}

def history(query: Query) -> Bool:
  Query{flag, _, _, _, _, _, _, _} = query
  flag

def data(db: U32, query: Query, details: Bool, tokens: Bool) -> C.TaskIO(String):
  match query:
    case Query{False{}, repo, _, _, _, _, _, minutes}:
      V.status(db, repo, tokens, minutes, details)
    case Query{True{}, repo, name, owner, beats, limit, before, _}:
      V.history(db, repo, name, owner, details, beats, limit, before)

def recent(db: U32, query: Query, details: Bool) -> C.TaskIO(String):
  Query{_, repo, _, _, _, _, _, _} = query
  V.history(db, repo, "", "", details, False{}, 20n, "")

# Convert the same redacted JSON returned by the CLI into table rows.
def projection(history: Bool) -> String:
  match history:
    case True{}:
      "CAST(value->>'sequence' AS TEXT),value->>'checkout',value->>'event','#'||(value->>'sequence'),"
      ++ "value->>'owner',value->>'task',coalesce(strftime('%Y-%m-%d %H:%M:%SZ',value->>'at'),'-')"
    case False{}:
      "value->>'checkout',value->>'checkout',(value->>'status')||CASE WHEN value->>'stale' THEN '*' ELSE '' END,"
      ++ "coalesce(nullif(value->>'$.git.branch',''),'-')||coalesce(' +'||(value->>'$.git.ahead')||'/-'||(value->>'$.git.behind'),''),"
      ++ "coalesce(value->>'$.lease.owner','-'),coalesce(value->>'$.lease.error',value->>'$.lease.task',value->>'note','-'),"
      ++ "coalesce(strftime('%Y-%m-%d %H:%M:%SZ',value->>'$.lease.updated_at'),'-')"

def decode(fields: List<String>) -> C.TaskIO(F.Row):
  match fields:
    case key <> name <> state <> context <> owner <> task <> at <> json <> Nil{}:
      C.TaskIO.pure(F.Row, F.Row{key, name, state, context, owner, task, at, json})
    case _:
      C.fail(F.Row, 1, "invalid_data", "Cannot read display row.")

def read_rows(fuel: Nat, +stmt: U32, acc: +List<F.Row>, found: Bool) -> C.TaskIO(+List<F.Row>):
  match fuel found:
    case 1n+n True{}:
      do C.TaskIO<+List<F.Row>>:
        fields : List<String> <- D.columns(8n, stmt, 0)
        row : F.Row <- decode(fields)
        more : Bool <- D.step(stmt)
        read_rows(n, stmt, row <> acc, more)
    case _ _:
      C.TaskIO.pure(+List<F.Row>, List.reverse(&2, F.Row, acc))

def rows(db: U32, history: Bool, json: String) -> C.TaskIO(+List<F.Row>):
  do C.TaskIO<+List<F.Row>>:
    +stmt : U32 <- D.prepare(db, "SELECT " ++ projection(history) ++ ",value FROM json_each(?)", [json])
    C.finally(+List<F.Row>, (do C.TaskIO<+List<F.Row>>:
      first : Bool <- D.step(stmt)
      read_rows(4294967295n, stmt, [], first)
    ), D.finalize(stmt))

def pretty(+db: U32, entries: +List<F.Row>) -> C.TaskIO(String):
  match entries:
    case Nil{}:
      C.TaskIO.pure(String, "")
    case row <> rest:
      do C.TaskIO<String>:
        detail : String <- D.scalar(db, "SELECT json_pretty(?)", [F.json(row)])
        tail : String <- pretty(db, rest)
        return "\n\n" ++ F.sanitize(detail, True{}, "") ++ tail

def lines(entries: +List<F.Row>, history: Bool, +width: Nat, paint: Bool, focus: String, +zone: String) -> C.TaskIO(+List<String>):
  do C.TaskIO<+List<String>>:
    local : +List<F.Row> <- Zone.localize(zone, entries, Nat.is_ge(width, 100n))
    return F.table(local, history, width, paint, focus, String.eq(zone, "UTC"))

def table(+db: U32, +history: Bool, details: Bool, json: String, +width: Nat, paint: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +zone : String <- Zone.read(db)
    +entries : +List<F.Row> <- rows(db, history, json)
    rendered : +List<String> <- lines(entries, history, width, paint, "", zone)
    title : String = Bool.pick(String, String.eq(zone, "UTC") || Nat.is_lt(width, 100n), "", F.clip("  " ++ zone, width) ++ "\n")
    more : String <- Bool.pick(C.TaskIO(String), details, pretty(db, entries), C.TaskIO.pure(String, ""))
    return title ++ String.join(rendered, "\n") ++ more
