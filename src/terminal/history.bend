import Base
import ./display.bend as F
import ./screen.bend as S
import ../application/common.bend as C
import ../application/views.bend as V

# Keep sequence numbers as decimal text across the runtime boundary. Seek
# using SQLite integers and format only the rows needed for navigation.
def columns() -> String:
  "SELECT cast(sequence AS TEXT),checkout,'',kind,'#'||sequence,owner,task,"
  ++ "coalesce(strftime('%Y-%m-%d %H:%M:%SZ',at/1000.0,'unixepoch'),'-'),'' FROM "

def source() -> String:
  "SELECT sequence,checkout,kind,owner,task,at" ++ V.event_source() ++ V.filters()

def newest(rows: +List<F.Row>) -> String:
  match rows:
    case Nil{}:
      "0"
    case row <> _:
      F.key(row)

# Live history is append-only. A redraw reads rows newer than the cached
# head. Resizing or changing the filter invalidates the cache.
def latest(db: U32, query: S.Query, details: Bool, +count: Nat, +cache: +List<F.Row>) -> C.TaskIO(+List<F.Row>):
  S.Query{_, repo, checkout, owner, beats, +limit, before, _, _} = query
  do C.TaskIO<+List<F.Row>>:
    +size : Nat = Bool.pick(Nat, Nat.is_eq(limit, 0n), count, Nat.min(count, limit))
    args : List<String> = V.arguments(repo, checkout, owner, details, beats, size, before)
    after : String = newest(cache)
    fresh : +List<F.Row> <- S.query_rows(db, columns() ++ "(" ++ source()
      ++ "AND sequence>CAST(?8 AS INTEGER) ORDER BY sequence DESC LIMIT ?6)",
      List.append(&1, String, args, [after]))
    return List.take(&2, F.Row, List.append(&2, F.Row, fresh, cache), size)

# Read a page on either side in one snapshot. One extra newer row
# distinguishes Page Up from reaching the live head. An explicit limit
# applies before seeking. Without it SQLite can seek directly by rowid.
def window(+limited: Bool, last: Bool) -> String:
  bound = Bool.pick(String, limited, "ORDER BY sequence DESC LIMIT ?6", "")
  base = "WITH matches AS NOT MATERIALIZED (" ++ source() ++ bound ++ ") " ++ columns()
  tail = Bool.pick(String, last,
    "(SELECT * FROM matches ORDER BY sequence ASC LIMIT ?9)",
    "(SELECT * FROM (SELECT * FROM matches WHERE sequence>CAST(?8 AS INTEGER) ORDER BY sequence ASC LIMIT ?9) "
    ++ "UNION ALL SELECT * FROM (SELECT * FROM matches WHERE sequence<=CAST(?8 AS INTEGER) ORDER BY sequence DESC LIMIT ?9))")
  base ++ tail ++ " ORDER BY sequence DESC"

def around(db: U32, query: S.Query, details: Bool, count: Nat, +anchor: String) -> C.TaskIO(+List<F.Row>):
  S.Query{_, repo, checkout, owner, beats, +limit, before, _, _} = query
  args = V.arguments(repo, checkout, owner, details, beats, limit, before)
  sql = window(Nat.is_gt(limit, 0n), String.eq(anchor, "end"))
  S.query_rows(db, sql, List.append(&1, String, args, [anchor, Nat.show(Nat.add(count, 1n))]))
