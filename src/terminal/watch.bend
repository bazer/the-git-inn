import Base
import ./history.bend as H
import ../application/views.bend as V
import ../application/common.bend as C
import ./display.bend as F
import ./screen.bend as S
import ../git/local.bend as Git
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ./zone.bend as Zone
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/os.bend as TtyOs
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/tty.bend as T
import 0x8a70e484ba69c9c0d8a7bf246f460cfb/process.bend as Proc

type Size is Data:
  Size{width: Nat, height: Nat}

def size(s: Maybe<&1, U32 & U32>, cap: Nat) -> Size:
  match s:
    case None{}:
      Size{Nat.min(cap, 120n), 24n}
    case Some{(w, h)}:
      Size{Nat.min(cap, U32.to_nat(w)), U32.to_nat(h)}

def width(s: Size) -> Nat:
  Size{w, _} = s
  w

def capacity(s: Size) -> Nat:
  Size{_, height} = s
  Nat.max(1n, Nat.sub(height, 5n))

def resized(a: Size, b: Size) -> Bool:
  Size{w, h} = a
  Size{x, y} = b
  Bool.not(Nat.is_eq(w, x) && Nat.is_eq(h, y))

type Cursor is Data:
  Cursor{anchor: String, details: Bool, opened: String, scroll: Nat}

def live(details: Bool) -> Cursor:
  Cursor{"", details, "", 0n}

def index(rows: +List<F.Row>, +anchor: String, +i: Nat) -> Nat:
  match rows:
    case Nil{}:
      0n
    case row <> rest:
      Bool.pick(Nat, String.eq(F.key(row), anchor), i, index(rest, anchor, Nat.add(i, 1n)))

def selected(rows: +List<F.Row>, +anchor: String) -> Nat:
  Bool.pick(Nat, String.is_empty(anchor), 0n, index(rows, anchor, 0n))

def entry(item: Maybe<&2, F.Row>) -> F.Row:
  match item:
    case Some{row}:
      row
    case None{}:
      F.Row{"", "", "", "", "", "", "", ""}

def at(rows: +List<F.Row>, n: Nat) -> F.Row:
  entry(List.get(&2, F.Row, rows, n))

def move(key: String, +i: Nat, page: Nat, last: Nat) -> Nat:
  match key:
    case "\u{1B}[A":
      Nat.sub(i, 1n)
    case "\u{1B}[B":
      Nat.min(last, Nat.add(i, 1n))
    case "\u{1B}[5~":
      Nat.sub(i, page)
    case "\u{1B}[6~":
      Nat.min(last, Nat.add(i, page))
    case "\u{1B}[H":
      0n
    case "\u{1B}OH":
      0n
    case "\u{1B}[F":
      last
    case "\u{1B}OF":
      last
    case _:
      i

def freeze(+db: U32, +row: F.Row, details: Bool, empty: Bool) -> C.TaskIO(Cursor):
  match empty:
    case True{}:
      C.TaskIO.pure(Cursor, live(details))
    case False{}:
      do C.TaskIO<Cursor>:
        +raw : String = F.json(row)
        body : String <- Bool.pick(C.TaskIO(String), String.is_empty(raw),
          V.detail(db, F.key(row)), D.scalar(db, "SELECT json_pretty(?)", [raw]))
        return Cursor{F.key(row), details, body, 0n}

def navigate(db: U32, history: Bool, +rows: +List<F.Row>, +i: Nat, page: Nat, key: String, cursor: Cursor, last_line: Nat) -> C.TaskIO(Cursor):
  match key cursor:
    case "l" Cursor{_, details, _, _}:
      C.TaskIO.pure(Cursor, live(details))
    case "" old:
      C.TaskIO.pure(Cursor, old)
    case "d" Cursor{anchor, details, "", _}:
      C.TaskIO.pure(Cursor, Cursor{anchor, Bool.not(details), "", 0n})
    case "\u{1B}" Cursor{anchor, details, _, _}:
      C.TaskIO.pure(Cursor, Cursor{anchor, details, "", 0n})
    case "\n" Cursor{_, details, "", _}:
      freeze(db, at(rows, i), details, Nat.is_eq(List.length(&2, F.Row, rows), 0n))
    case "\n" Cursor{anchor, details, _, _}:
      C.TaskIO.pure(Cursor, Cursor{anchor, details, "", 0n})
    case +pressed Cursor{_, details, "", _}:
      last = Nat.sub(List.length(&2, F.Row, rows), 1n)
      +next = move(pressed, i, page, last)
      end = history && (String.eq(pressed, "\u{1B}[F") || String.eq(pressed, "\u{1B}OF"))
      k = Bool.pick(String, end, "end", Bool.pick(String, Nat.is_eq(next, 0n), "", F.key(at(rows, next))))
      C.TaskIO.pure(Cursor, Cursor{k, details, "", 0n})
    case pressed Cursor{anchor, details, opened, scroll}:
      C.TaskIO.pure(Cursor, Cursor{anchor, details, opened, move(pressed, scroll, page, last_line)})

def wrap_line(fuel: Nat, +text: String, +width: Nat, +tail: +List<String>) -> +List<String>:
  match fuel:
    case 0n:
      tail
    case 1n+n:
      +first = F.fit_graphemes(text, width)
      +left = String.drop(text, String.length(first))
      Bool.pick(Unit -> +List<String>, String.is_empty(left) || String.is_empty(first), _ => first <> tail,
        _ => first <> wrap_line(n, left, width, tail))(Unit{})

def split_lines(text: String, acc: String, lines: +List<String>) -> +List<String>:
  match text:
    case SNil{}:
      List.reverse(&2, String, String.reverse(acc) <> lines)
    case SCon{'\n', rest}:
      split_lines(rest, "", String.reverse(acc) <> lines)
    case SCon{c, rest}:
      split_lines(rest, SCon{c, acc}, lines)

def wrap(lines: +List<String>, +width: Nat) -> +List<String>:
  match lines:
    case Nil{}:
      []
    case line <> rest:
      wrap_line(65536n, F.safe(line), width, wrap(rest, width))

def body(rows: +List<F.Row>, +history: Bool, +w: Nat, +page: Nat, +i: Nat, paint: Bool, opened: String, scroll: Nat, zone: String) -> C.TaskIO(+List<String>):
  match opened:
    case "":
      +start = Nat.sub(i, Nat.div(page, 2n))
      +visible = List.take(&2, F.Row, List.drop(&2, F.Row, rows, start), page)
      focus = F.key(at(visible, Nat.sub(i, start)))
      S.lines(visible, history, w, paint, focus, zone)
    case json:
      +lines = wrap(split_lines(json, "", []), w)
      bound = Nat.sub(List.length(&2, String, lines), page)
      C.TaskIO.pure(+List<String>, List.take(&2, String, List.drop(&2, String, lines, Nat.min(bound, scroll)), page))

def recent_query(query: S.Query) -> S.Query:
  S.Query{_, repo, _, _, _, _, _, _, _} = query
  S.Query{True{}, repo, "", "", False{}, 20n, "", 0n, False{}}

def recent(+db: U32, query: S.Query, w: Nat, paint: Bool, +room: Nat, enabled: Bool, details: Bool, zone: String) -> C.TaskIO(+List<String>):
  match enabled:
    case False{}:
      C.TaskIO.pure(+List<String>, [])
    case True{}:
      do C.TaskIO<+List<String>>:
        rows : +List<F.Row> <- H.latest(db, recent_query(query), details, Nat.sub(room, 3n), [])
        lines : +List<String> <- S.lines(List.take(&2, F.Row, rows, Nat.sub(room, 3n)), True{}, w, paint, "", zone)
        return "" <> "  RECENT HISTORY" <> lines

def draw(+db: U32, +query: S.Query, rows: +List<F.Row>, +shape: Size, +paint: Bool, i: Nat, cursor: Cursor, +zone: String) -> C.TaskIO(Unit):
  Cursor{+anchor, +details, +opened, scroll} = cursor
  do C.TaskIO<Unit>:
    +w : Nat = width(shape)
    +page : Nat = capacity(shape)
    +history : Bool = S.history(query)
    +list : Bool = String.is_empty(opened)
    status : String = Bool.pick(String, S.fast(query), "GIT UNCHECKED", "STATUS")
    title : String = Bool.pick(String, history, "HISTORY", status) ++ Bool.pick(String, list, "", " DETAILS")
    mode : String = Bool.pick(String, String.is_empty(anchor), "LIVE", "BROWSING")
    +content : +List<String> <- body(rows, history, w, page, i, paint, opened, scroll, zone)
    +room : Nat = Nat.sub(page, List.length(&2, String, content))
    extra : +List<String> <- recent(db, query, w, paint, room, list && Bool.not(history) && Nat.is_ge(room, 4n), details, zone)
    stamp : String <- Zone.clock(db, zone)
    heading : String = F.clip("  THE GIT INN   /   " ++ title ++ "     " ++ mode, w)
    help : String = Bool.pick(String, list, "q quit   ↑↓ PgUp/PgDn   Enter open   d details " ++ Bool.pick(String, details, "on", "off") ++ "   l live",
      "Enter/Esc back   ↑↓ scroll   l live   q quit")
    output : String = String.join(List.append(&2, String, content, extra), "\r\n")
    C.lift(Unit, IO.write("\u{1B}[H\u{1B}[J" ++ T.style(paint, 1, heading) ++ "\r\n\r\n" ++ output
      ++ "\r\n" ++ T.style(paint, 96, F.clip("  " ++ help, w)) ++ "\r\n" ++ F.clip("  Updated " ++ stamp ++ " " ++ zone, w)))

type Terminal is Data:
  Terminal{device: String, saved: String, max_width: Nat, color: Bool, interval: Nat, zone: String}

def leave() -> C.TaskIO(Unit):
  C.lift(Unit, IO.write("\u{1B}[0m\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l"))

# Never exit with the terminal in raw mode, including on input errors.
def read_result(pair: File & Result<&1, &1, U32 & String, String>) -> C.TaskIO(String):
  (file, r) = pair
  do C.TaskIO<String>:
    C.lift(Unit, File.close(file))
    return C.env_value(r)

def read_keys(opened: Result<&1, &1, U32 & String, File>) -> C.TaskIO(String):
  match opened:
    case Fail{_}:
      C.TaskIO.pure(String, "\u{3}")
    case Done{file}:
      do C.TaskIO<String>:
        pair : File & Result<&1, &1, U32 & String, String> <- C.lift(File & Result<&1, &1, U32 & String, String>, File.read(file, 32))
        read_result(pair)

# VMIN=0 and VTIME=1 let an idle read return after 0.1 s. File.read also
# collects the bytes of a cursor-key escape sequence in the same call.
def poll(fuel: Nat, +device: String, +deadline: Nat, +cap: Nat, +shape: Size) -> C.TaskIO(String):
  match fuel:
    case 0n:
      C.TaskIO.pure(String, "")
    case 1n+n:
      do C.TaskIO<String>:
        opened : Result<&1, &1, U32 & String, File> <- C.lift(Result<&1, &1, U32 & String, File>, File.open(device, "r"))
        +read : String <- read_keys(opened)
        sig : U32 <- C.lift(U32, Proc.signal.poll())
        now : Nat <- C.lift(Nat, IO.now())
        current : Maybe<&1, U32 & U32> <- C.lift(Maybe<&1, U32 & U32>, TtyOs.size())
        +key : String = Bool.pick(String, U32.is_zero(sig) && Bool.not(String.contains(read, "\u{3}")), read, "\u{3}")
        again : Bool = String.is_empty(key) && Nat.is_lt(now, deadline) && Bool.not(resized(shape, size(current, cap)))
        Bool.pick(C.TaskIO(String), again, poll(n, device, deadline, cap, shape), C.TaskIO.pure(String, key))

def restore(device: String, saved: String) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    restored : Git.Output <- Git.run("stty", ["-F", device, saved])
    C.require(Git.ok(restored), 1, "terminal_error", "Cannot restore terminal input.")

def input(term: Terminal, shape: Size) -> C.TaskIO(String):
  Terminal{+device, saved, cap, _, interval, _} = term
  do C.TaskIO<String>:
    now : Nat <- C.lift(Nat, IO.now())
    raw : Git.Output <- Git.run("stty", ["-F", device, "-echo", "-icanon", "-isig", "min", "0", "time", "1"])
    C.finally(String, Bool.pick(C.TaskIO(String), Git.ok(raw),
      poll(100000n, device, Nat.add(now, interval), cap, shape), C.TaskIO.pure(String, "\u{3}")), restore(device, saved))

type Frame is Data:
  Frame{cursor: Cursor, key: String, cache: +List<F.Row>, count: Nat}

def load(+db: U32, +query: S.Query, +details: Bool, +count: Nat, open: Bool, history: Bool, anchor: String,
         cache: +List<F.Row>) -> C.TaskIO(+List<F.Row>):
  match open history anchor:
    case True{} _ _:
      C.TaskIO.pure(+List<F.Row>, [])
    case False{} False{} _:
      do C.TaskIO<+List<F.Row>>:
        json : String <- S.data(db, query, True{}, False{})
        S.rows(db, False{}, json)
    case False{} True{} "":
      H.latest(db, query, details, count, cache)
    case False{} True{} +key:
      do C.TaskIO<+List<F.Row>>:
        +rows : +List<F.Row> <- H.around(db, query, details, count, key)
        # A filter change or a bounded result can remove the anchor.
        found : Bool = String.eq(key, "end") || String.eq(F.key(at(rows, selected(rows, key))), key)
        Bool.pick(C.TaskIO(+List<F.Row>), found, C.TaskIO.pure(+List<F.Row>, rows), H.latest(db, query, details, count, []))

# End is a one-frame request. Pin the actual sequence on arrival, and
# resume live mode if a changed filter removed the selected event.
def pin(cursor: Cursor, history: Bool, +selected_key: String) -> Cursor:
  match cursor history:
    case Cursor{+anchor, details, "", _} True{}:
      +end = String.eq(anchor, "end")
      keep = (end || String.eq(anchor, selected_key)) && Bool.not(String.is_empty(anchor))
      Cursor{Bool.pick(String, keep, selected_key, ""), details, "", 0n}
    case other _:
      other

def refresh(+db: U32, +query: S.Query, +term: Terminal, +cursor: Cursor, cache: +List<F.Row>, previous: Nat) -> C.TaskIO(Frame):
  Terminal{_, _, cap, color, _, zone} = term
  Cursor{+anchor, +details, +opened, _} = cursor
  do C.TaskIO<Frame>:
    dims : Maybe<&1, U32 & U32> <- C.lift(Maybe<&1, U32 & U32>, TtyOs.size())
    +shape : Size = size(dims, cap)
    +count : Nat = Nat.add(capacity(shape), 1n)
    valid : +List<F.Row> = Bool.pick(+List<F.Row>, Nat.is_eq(count, previous), cache, [])
    +history : Bool = S.history(query)
    +rows : +List<F.Row> <- load(db, query, details, count, Bool.not(String.is_empty(opened)), history, anchor, valid)
    +i : Nat = Bool.pick(Nat, history && String.eq(anchor, "end"), Nat.sub(List.length(&2, F.Row, rows), 1n), selected(rows, anchor))
    +pinned : Cursor = pin(cursor, history, F.key(at(rows, i)))
    draw(db, query, rows, shape, color, i, pinned, zone)
    +event : String <- input(term, shape)
    last : Nat = Nat.sub(List.length(&2, String, wrap(split_lines(opened, "", []), width(shape))), capacity(shape))
    next : Cursor <- navigate(db, history, rows, i, capacity(shape), event, pinned, last)
    keep : Bool = history && String.is_empty(anchor) && String.is_empty(opened) && Bool.not(String.eq(event, "d"))
    return Frame{next, event, Bool.pick(+List<F.Row>, keep, rows, []), count}

def loop(fuel: Nat, +db: U32, +query: S.Query, +term: Terminal, state: Frame) -> C.TaskIO(Bool):
  match fuel state:
    case _ Frame{_, "q", _, _}:
      C.TaskIO.pure(Bool, True{})
    case _ Frame{_, "\u{3}", _, _}:
      C.TaskIO.pure(Bool, False{})
    case 0n _:
      C.TaskIO.pure(Bool, True{})
    case 1n+n Frame{cursor, _, cache, previous}:
      do C.TaskIO<Bool>:
        next : Frame <- refresh(db, query, term, cursor, cache, previous)
        loop(n, db, query, term, next)

def check_query(+db: U32, q: S.Query) -> C.TaskIO(Unit):
  S.Query{_, repo, _, _, _, _, _, _, _} = q
  do C.TaskIO<Unit>:
    R.repo_exists(db, repo)
    # Check detail support before switching to the alternate screen.
    D.exec(db, "SELECT json_pretty('{}')")

def run(+db: U32, +query: S.Query, details: Bool, cap: Nat, color: Bool, interval: Nat) -> C.TaskIO(String):
  do C.TaskIO<String>:
    check_query(db, query)
    zone : String <- Zone.read(db)
    pid : U32 <- C.lift(U32, Proc.pid())
    +device : String = "/proc/" ++ U32.show(pid) ++ "/fd/0"
    +r : Git.Output <- Git.run("stty", ["-F", device, "-g"])
    C.usage(Git.ok(r), "Watch requires a terminal on stdin.")
    sig : U32 <- C.lift(U32, Proc.signal.poll())
    term : Terminal = Terminal{device, Git.line(r), cap, color, interval, zone}
    C.lift(Unit, IO.write("\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l"))
    normal : Bool <- C.finally(Bool, loop(4294967295n, db, query, term, Frame{live(details), "", [], 0n}), leave())
    C.require(normal, 130, "cancelled", "Watch interrupted.")
    return ""
