import Base
import ../storage/db.bend as D
import ../application/views.bend as V
import ./display.bend as F
import ../application/common.bend as C
import ./zone.bend as Zone

type Query is Data:
  Query{history: Bool, repo: String, checkout: String, owner: String, beats: Bool, limit: Nat, before: String, minutes: Nat, fast: Bool}

def history(query: Query) -> Bool:
  Query{flag, _, _, _, _, _, _, _, _} = query
  flag

def fast(query: Query) -> Bool:
  Query{_, _, _, _, _, _, _, _, flag} = query
  flag

def data(db: U32, query: Query, details: Bool) -> C.TaskIO(String):
  match query:
    case Query{False{}, repo, name, _, _, _, _, minutes, True{}}:
      V.fast_status(db, repo, name, minutes)
    case Query{False{}, repo, name, _, _, _, _, minutes, False{}}:
      V.status(db, repo, name, minutes, details)
    case Query{True{}, repo, name, owner, beats, limit, before, _, _}:
      V.history(db, repo, name, owner, details, beats, limit, before)

# Convert the same redacted JSON returned by the CLI into table rows.
def projection(history: Bool) -> String:
  match history:
    case True{}:
      "CAST(value->>'sequence' AS TEXT),value->>'checkout','',value->>'event','#'||(value->>'sequence'),"
      ++ "value->>'owner',value->>'task',coalesce(strftime('%Y-%m-%d %H:%M:%SZ',value->>'at'),'-')"
    case False{}:
      "value->>'checkout',value->>'checkout',CASE WHEN (SELECT count(*) FROM repositories)>1 THEN value->>'repository' ELSE '' END,"
      ++ "(value->>'status')||CASE WHEN value->>'stale' THEN '*' ELSE '' END,"
      ++ "coalesce(value->>'$.git.readiness',nullif(value->>'$.git.branch',''),'-')||coalesce(' +'||(value->>'$.git.ahead')||'/-'||(value->>'$.git.behind'),''),"
      ++ "coalesce(value->>'$.lease.owner','-'),CASE WHEN value->>'note'='unverified_session' THEN 'Unverified session' "
      ++ "ELSE coalesce(value->>'$.lease.error',value->>'$.lease.task',value->>'note','-') END,"
      ++ "coalesce(strftime('%Y-%m-%d %H:%M:%SZ',value->>'$.lease.updated_at'),'-')"

def decode(fields: List<String>) -> C.TaskIO(F.Row):
  match fields:
    case key <> name <> repo <> state <> context <> owner <> task <> at <> json <> Nil{}:
      C.TaskIO.pure(F.Row, F.Row{key, name, repo, state, context, owner, task, at, json})
    case _:
      C.fail(F.Row, 1, "invalid_data", "Cannot read display row.")

def read_rows(fuel: Nat, +stmt: U32, acc: +List<F.Row>, found: Bool) -> C.TaskIO(+List<F.Row>):
  match fuel found:
    case 1n+n True{}:
      do C.TaskIO<+List<F.Row>>:
        fields : List<String> <- D.columns(9n, stmt, 0)
        row : F.Row <- decode(fields)
        more : Bool <- D.step(stmt)
        read_rows(n, stmt, row <> acc, more)
    case _ _:
      C.TaskIO.pure(+List<F.Row>, List.reverse(&2, F.Row, acc))

def query_rows(db: U32, sql: String, args: List<String>) -> C.TaskIO(+List<F.Row>):
  do C.TaskIO<+List<F.Row>>:
    +stmt : U32 <- D.prepare(db, sql, args)
    C.finally(+List<F.Row>, (do C.TaskIO<+List<F.Row>>:
      first : Bool <- D.step(stmt)
      read_rows(4294967295n, stmt, [], first)
    ), D.finalize(stmt))

def rows(db: U32, history: Bool, json: String) -> C.TaskIO(+List<F.Row>):
  query_rows(db, "SELECT " ++ projection(history) ++ ",value FROM json_each(?)", [json])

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

def single(query: Query) -> Bool:
  Query{history, _, room, _, _, _, _, _, _} = query
  Bool.not(history || String.is_empty(room))

def advice(+note: String, +status: String) -> String:
  Bool.pick(String, String.eq(note, "unverified_session"),
    "This room stays booked. Verify ownership and the original session before continuing.",
    Bool.pick(String, String.eq(status, "blocked"),
      "The room is still booked. Resolve the cause and confirm Git has stopped before the owner runs git inn retry.",
      Bool.pick(String, String.eq(note, "dirty_checkout"), Bool.pick(String, String.eq(status, "claimed"), "Save the changes on a task branch before returning the room.", "Preserve the changes before making this room available."),
        Bool.pick(String, String.eq(status, "unreserved"), "Git unchecked. Run status without --fast to check availability.",
          Bool.pick(String, String.eq(status, "unavailable"), "Check the room path, working tree and remote with git inn doctor.", "")))))

def describe(fields: List<String>) -> String:
  match fields:
    case room <> repo <> +state <> branch <> +path <> +task <> +reason <> +changes <> stale <> Nil{}:
      +hint = advice(reason, state)
      F.safe(room ++ "  " ++ repo ++ "  " ++ state ++ stale ++ "  " ++ branch)
      ++ "\n" ++ Bool.pick(String, String.eq(path, F.safe(path)), path, "Path contains controls. Use --json for the exact path.")
      ++ Bool.pick(String, String.is_empty(task), "", "\nTask  " ++ F.safe(task))
      ++ Bool.pick(String, String.is_empty(reason), "", "\nReason  " ++ F.safe(String.join(String.split(reason, '_'), " ")))
      ++ Bool.pick(String, String.is_empty(changes), "", "\n" ++ F.sanitize(changes, True{}, ""))
      ++ Bool.pick(String, String.is_empty(hint), "", "\n" ++ hint)
    case _:
      "No matching rooms."

def room(db: U32, json: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    fields : List<String> <- D.row(db, "SELECT value->>'checkout',value->>'repository',value->>'status',"
      ++ "coalesce(value->>'$.git.branch',''),value->>'path',coalesce(value->>'$.lease.task',''),"
      ++ "CASE WHEN value->>'note'='unverified_session' THEN 'unverified_session' "
      ++ "WHEN value->>'status'='blocked' THEN coalesce(value->>'$.lease.error',value->>'note','') "
      ++ "WHEN value->>'status'='claimed' AND value->>'note'='wrong_branch' THEN '' "
      ++ "ELSE coalesce(value->>'note',value->>'$.lease.error','') END,coalesce(value->>'$.git.changes',''),"
      ++ "CASE WHEN value->>'stale' THEN ' (stale heartbeat)' ELSE '' END FROM json_each(?)", [json], 9n)
    return describe(fields)

def table(+db: U32, +query: Query, details: Bool, json: String, +width: Nat, paint: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +history : Bool = history(query)
    notice : String = Bool.pick(String, fast(query), "  Reservations only. Git unchecked.\n", "")
    +zone : String <- Zone.read(db)
    +entries : +List<F.Row> <- rows(db, history, json)
    rendered : +List<String> <- lines(entries, history, width, paint, "", zone)
    title : String = Bool.pick(String, String.eq(zone, "UTC") || Nat.is_lt(width, 100n), "", F.clip("  " ++ zone, width) ++ "\n")
    more : String <- Bool.pick(C.TaskIO(String), details, pretty(db, entries), C.TaskIO.pure(String, ""))
    return notice ++ title ++ String.join(rendered, "\n") ++ more
