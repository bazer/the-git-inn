import Base
import ../application/common.bend as C
import ../storage/db.bend as D
import ../git/local.bend as Git
import ./display.bend as F

def valid(+c: Char) -> Bool:
  Char.is_alpha(c) || Char.is_digit(c) || Char.is_eq(c, '/') || Char.is_eq(c, '_')
    || Char.is_eq(c, '+') || Char.is_eq(c, '-')

def file(zone: String) -> String:
  "/usr/share/zoneinfo/" ++ zone

# Require a zoneinfo file. GNU date silently accepts many invalid TZ strings.
def validate_file(+name: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    C.require(Bool.not(String.starts_with(name, "/") || String.contains(name, "//")
      || String.starts_with(name, "posix/") || String.starts_with(name, "right/"))
      && List.all(~&2, ~Char, ~(c => valid(c)), String.to_list(name)), 2, "invalid_time_zone", "Expected an IANA time zone.")
    header : Git.Output <- Git.run("head", ["-c", "4", "--", file(name)])
    C.require(String.eq(Git.text(header), "TZif"), 2, "invalid_time_zone", "Unknown time zone. Check system tzdata.")

def validate(+zone: String) -> C.TaskIO(Unit):
  Bool.pick(C.TaskIO(Unit), String.eq(zone, "UTC"), C.TaskIO.pure(Unit, Unit{}), validate_file(zone))

def read(+db: U32) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +zone : String <- D.scalar(db, "SELECT time_zone FROM settings", [])
    validate(zone)
    return zone

# Input contains only dates built by SQLite in UTC. Convert a batch in one
# process so each instant uses its own historical offset, including DST.
def convert(zone: String, input: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    +out : Git.Output <- Git.process("env", ["LC_ALL=C", "TZ=:" ++ file(zone), "date", "--file=-", "+%F %T"], input, 15000)
    C.require(Git.ok(out), 1, "time_conversion", "Cannot convert table times.")
    return Git.line(out)

def timestamps(rows: +List<F.Row>) -> +List<String>:
  match rows:
    case Nil{}:
      []
    case F.Row{_, _, _, _, _, _, _, +stamp, _} <> rest:
      Bool.pick(String, String.eq(stamp, "-"), "1970-01-01 00:00:00Z", stamp) <> timestamps(rest)

def combine(rows: +List<F.Row>, times: +List<String>, acc: +List<F.Row>) -> C.TaskIO(+List<F.Row>):
  match rows times:
    case Nil{} Nil{}:
      C.TaskIO.pure(+List<F.Row>, List.reverse(&2, F.Row, acc))
    case F.Row{k, name, repo, state, context, owner, task, stamp, json} <> rest local <> tail:
      value = Bool.pick(String, String.eq(stamp, "-"), "-", local)
      combine(rest, tail, F.Row{k, name, repo, state, context, owner, task, value, json} <> acc)
    case _ _:
      C.fail(+List<F.Row>, 1, "time_conversion", "Wrong number of table times.")

# String.split recurses over the whole reply in the source runtime. Keep
# the date output near 5 KiB per call, even for an unlimited history query.
def batch_size() -> Nat:
  256n

def batches(fuel: Nat, +name: String, rows: +List<F.Row>) -> C.TaskIO(+List<F.Row>):
  match fuel rows:
    case _ Nil{}:
      C.TaskIO.pure(+List<F.Row>, [])
    case 0n _:
      C.fail(+List<F.Row>, 1, "time_conversion", "Too many rows.")
    case 1n+n +xs:
      do C.TaskIO<+List<F.Row>>:
        +batch : +List<F.Row> = List.take(&2, F.Row, xs, batch_size())
        dates : String <- convert(name, String.join(timestamps(batch), "\n") ++ "\n")
        part : +List<F.Row> <- combine(batch, String.split(dates, '\n'), [])
        tail : +List<F.Row> <- batches(n, name, List.drop(&2, F.Row, xs, batch_size()))
        return List.append(&2, F.Row, part, tail)

def localize(zone: String, rows: +List<F.Row>, wide: Bool) -> C.TaskIO(+List<F.Row>):
  match zone wide:
    case "UTC" _:
      C.TaskIO.pure(+List<F.Row>, rows)
    case _ False{}:
      C.TaskIO.pure(+List<F.Row>, rows)
    case name True{}:
      batches(4294967295n, name, rows)

def clock(db: U32, zone: String) -> C.TaskIO(String):
  match zone:
    case "UTC":
      D.scalar(db, "SELECT strftime('%H:%M:%S','now')", [])
    case name:
      do C.TaskIO<String>:
        now : String <- convert(name, "now\n")
        return String.drop(now, 11n)
