import Base
import ./common.bend as C
import ./display.bend as F
import ./screen.bend as S
import ./local.bend as Git
import ./db.bend as D
import ./registry.bend as R
import ./zone.bend as Zone
import 0xd916b8d7dbe2b6ec06b01bff3ac75f31/tty.bend as T
import 0xbce7c21ab5e884235ced466c8e5fe242/process.bend as Proc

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

def freeze(db: U32, +row: F.Row, details: Bool, empty: Bool) -> IO(Cursor):
  match empty:
    case True{}:
      IO.pure(Cursor, live(details))
    case False{}:
      do IO<Cursor>:
        body : String <- D.scalar(db, "SELECT json_pretty(?)", [F.json(row)])
        return Cursor{F.key(row), details, body, 0n}

def navigate(db: U32, +rows: +List<F.Row>, +i: Nat, page: Nat, key: String, cursor: Cursor, last_line: Nat) -> IO(Cursor):
  match key cursor:
    case "l" Cursor{_, details, _, _}:
      IO.pure(Cursor, live(details))
    case "" old:
      IO.pure(Cursor, old)
    case "d" Cursor{anchor, details, "", _}:
      IO.pure(Cursor, Cursor{anchor, Bool.not(details), "", 0n})
    case "\u{1B}" Cursor{anchor, details, _, _}:
      IO.pure(Cursor, Cursor{anchor, details, "", 0n})
    case "\n" Cursor{_, details, "", _}:
      freeze(db, at(rows, i), details, Nat.is_eq(List.length(&2, F.Row, rows), 0n))
    case "\n" Cursor{anchor, details, _, _}:
      IO.pure(Cursor, Cursor{anchor, details, "", 0n})
    case +pressed Cursor{_, details, "", _}:
      last = Nat.sub(List.length(&2, F.Row, rows), 1n)
      +next = move(pressed, i, page, last)
      k = Bool.pick(String, Nat.is_eq(next, 0n), "", F.key(at(rows, next)))
      IO.pure(Cursor, Cursor{k, details, "", 0n})
    case pressed Cursor{anchor, details, opened, scroll}:
      IO.pure(Cursor, Cursor{anchor, details, opened, move(pressed, scroll, page, last_line)})

def wrap_line(fuel: Nat, +text: String, +width: Nat, +tail: +List<String>) -> +List<String>:
  match fuel:
    case 0n:
      tail
    case 1n+n:
      +first = F.fit_graphemes(text, width)
      +left = String.drop(text, String.length(first))
      Bool.pick(Unit -> +List<String>, String.is_empty(left) || String.is_empty(first), _ => first <> tail,
        _ => first <> wrap_line(n, left, width, tail))(Unit{})

def wrap(lines: +List<String>, +width: Nat) -> +List<String>:
  match lines:
    case Nil{}:
      []
    case line <> rest:
      wrap_line(65536n, F.safe(line), width, wrap(rest, width))

def body(rows: +List<F.Row>, +history: Bool, +w: Nat, +page: Nat, +i: Nat, paint: Bool, opened: String, scroll: Nat, zone: String) -> IO(+List<String>):
  match opened:
    case "":
      +start = Nat.sub(i, Nat.div(page, 2n))
      +visible = List.take(&2, F.Row, List.drop(&2, F.Row, rows, start), page)
      focus = F.key(at(visible, Nat.sub(i, start)))
      S.lines(visible, history, w, paint, focus, zone)
    case json:
      +lines = wrap(String.split(json, '\n'), w)
      bound = Nat.sub(List.length(&2, String, lines), page)
      IO.pure(+List<String>, List.take(&2, String, List.drop(&2, String, lines, Nat.min(bound, scroll)), page))

def recent(+db: U32, query: S.Query, w: Nat, paint: Bool, +room: Nat, enabled: Bool, details: Bool, zone: String) -> IO(+List<String>):
  match enabled:
    case False{}:
      IO.pure(+List<String>, [])
    case True{}:
      do IO<+List<String>>:
        json : String <- S.recent(db, query, details)
        rows : +List<F.Row> <- S.rows(db, True{}, json)
        lines : +List<String> <- S.lines(List.take(&2, F.Row, rows, Nat.sub(room, 3n)), True{}, w, paint, "", zone)
        return "" <> "  RECENT HISTORY" <> lines

def draw(+db: U32, +query: S.Query, rows: +List<F.Row>, +shape: Size, +paint: Bool, i: Nat, cursor: Cursor, +zone: String) -> IO(Unit):
  Cursor{+anchor, +details, +opened, scroll} = cursor
  do IO<Unit>:
    +w : Nat = width(shape)
    +page : Nat = capacity(shape)
    +history : Bool = S.history(query)
    +list : Bool = String.is_empty(opened)
    title : String = Bool.pick(String, history, "HISTORY", "STATUS") ++ Bool.pick(String, list, "", " DETAILS")
    mode : String = Bool.pick(String, String.is_empty(anchor), "LIVE", "BROWSING")
    +content : +List<String> <- body(rows, history, w, page, i, paint, opened, scroll, zone)
    +room : Nat = Nat.sub(page, List.length(&2, String, content))
    extra : +List<String> <- recent(db, query, w, paint, room, list && Bool.not(history) && Nat.is_ge(room, 4n), details, zone)
    stamp : String <- Zone.clock(db, zone)
    heading : String = F.clip("  THE GIT INN   /   " ++ title ++ "     " ++ mode, w)
    help : String = Bool.pick(String, list, "q quit   ↑↓ PgUp/PgDn   Enter open   d details " ++ Bool.pick(String, details, "on", "off") ++ "   l live",
      "Enter/Esc back   ↑↓ scroll   l live   q quit")
    output : String = String.join(List.append(&2, String, content, extra), "\r\n")
    IO.write("\u{1B}[H\u{1B}[J" ++ T.style(paint, 1, heading) ++ "\r\n\r\n" ++ output
      ++ "\r\n" ++ T.style(paint, 96, F.clip("  " ++ help, w)) ++ "\r\n" ++ F.clip("  Updated " ++ stamp ++ " " ++ zone, w))

type Terminal is Data:
  Terminal{device: String, saved: String, max_width: Nat, color: Bool, interval: Nat, zone: String}

def leave() -> IO(Unit):
  IO.write("\u{1B}[0m\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l")

# Never exit with the terminal in raw mode, including on input errors.
def read_result(pair: File & Result<&1, &1, U32 & String, String>) -> IO(String):
  (file, r) = pair
  do IO<String>:
    File.close(file)
    return C.env_value(r)

def read_keys(opened: Result<&1, &1, U32 & String, File>) -> IO(String):
  match opened:
    case Fail{_}:
      IO.pure(String, "\u{3}")
    case Done{file}:
      do IO<String>:
        pair : File & Result<&1, &1, U32 & String, String> <- File.read(file, 32)
        read_result(pair)

# VMIN=0 and VTIME=1 let an idle read return after 0.1 s. File.read also
# collects the bytes of a cursor-key escape sequence in the same call.
def poll(fuel: Nat, +device: String, +deadline: Nat, +cap: Nat, +shape: Size) -> IO(String):
  match fuel:
    case 0n:
      IO.pure(String, "")
    case 1n+n:
      do IO<String>:
        opened : Result<&1, &1, U32 & String, File> <- File.open(device, "r")
        +read : String <- read_keys(opened)
        sig : U32 <- Proc.signal.poll()
        now : Nat <- IO.now()
        current : Maybe<&1, U32 & U32> <- T.size()
        +key : String = Bool.pick(String, U32.is_zero(sig) && Bool.not(String.contains(read, "\u{3}")), read, "\u{3}")
        again : Bool = String.is_empty(key) && Nat.is_lt(now, deadline) && Bool.not(resized(shape, size(current, cap)))
        Bool.pick(IO(String), again, poll(n, device, deadline, cap, shape), IO.pure(String, key))

def input(term: Terminal, shape: Size) -> IO(String):
  Terminal{+device, saved, cap, _, interval, _} = term
  do IO<String>:
    now : Nat <- IO.now()
    raw : Git.Output <- Git.run("stty", ["-F", device, "-echo", "-icanon", "-isig", "min", "0", "time", "1"])
    key : String <- Bool.pick(IO(String), Git.ok(raw), poll(100000n, device, Nat.add(now, interval), cap, shape), IO.pure(String, "\u{3}"))
    restored : Git.Output <- Git.run("stty", ["-F", device, saved])
    return Bool.pick(String, Git.ok(restored), key, "\u{3}")

type Frame is Data:
  Frame{cursor: Cursor, key: String}

def refresh(+db: U32, +query: S.Query, +term: Terminal, +cursor: Cursor) -> IO(Frame):
  Terminal{_, _, cap, color, _, zone} = term
  Cursor{anchor, details, opened, _} = cursor
  do IO<Frame>:
    json : String <- S.data(db, query, details || Bool.not(S.history(query)), False{})
    +rows : +List<F.Row> <- S.rows(db, S.history(query), json)
    dims : Maybe<&1, U32 & U32> <- T.size()
    +shape : Size = size(dims, cap)
    +i : Nat = selected(rows, anchor)
    draw(db, query, rows, shape, color, i, cursor, zone)
    +event : String <- input(term, shape)
    last : Nat = Nat.sub(List.length(&2, String, wrap(String.split(opened, '\n'), width(shape))), capacity(shape))
    next : Cursor <- navigate(db, rows, i, capacity(shape), event, cursor, last)
    return Frame{next, event}

def loop(fuel: Nat, +db: U32, +query: S.Query, +term: Terminal, state: Frame) -> IO(Bool):
  match fuel state:
    case _ Frame{_, "q"}:
      IO.pure(Bool, True{})
    case _ Frame{_, "\u{3}"}:
      IO.pure(Bool, False{})
    case 0n _:
      IO.pure(Bool, True{})
    case 1n+n Frame{cursor, _}:
      do IO<Bool>:
        next : Frame <- refresh(db, query, term, cursor)
        loop(n, db, query, term, next)

def check_query(+db: U32, q: S.Query) -> IO(Unit):
  S.Query{_, repo, _, _, _, _, _, _} = q
  do IO<Unit>:
    R.repo_exists(db, repo)
    # Check detail support before switching to the alternate screen.
    D.exec(db, "SELECT json_pretty('{}')")

def run(+db: U32, +query: S.Query, details: Bool, cap: Nat, color: Bool, interval: Nat) -> IO(String):
  do IO<String>:
    check_query(db, query)
    zone : String <- Zone.read(db)
    pid : U32 <- Proc.pid()
    +device : String = "/proc/" ++ U32.show(pid) ++ "/fd/0"
    +r : Git.Output <- Git.run("stty", ["-F", device, "-g"])
    C.usage(Git.ok(r), "Watch requires a terminal on stdin.")
    sig : U32 <- Proc.signal.poll()
    term : Terminal = Terminal{device, Git.line(r), cap, color, interval, zone}
    IO.write("\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l")
    normal : Bool <- loop(4294967295n, db, query, term, Frame{live(details), ""})
    leave()
    C.require(normal, 130, "cancelled", "Watch interrupted.")
    return ""
