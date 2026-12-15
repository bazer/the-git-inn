import Base
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/text.bend as T
import 0x6c784a08486e2e02415e89c5249e9e8a/unicode.bend as U

type Row is Data:
  Row{key: String, checkout: String, repo: String, state: String, context: String, owner: String, task: String, stamp: String, json: String}

def key(row: Row) -> String:
  Row{k, _, _, _, _, _, _, _, _} = row
  k

def json(row: Row) -> String:
  Row{_, _, _, _, _, _, _, _, raw} = row
  raw

# Terminal commands and bidi overrides are never data. Sanitize before
# measuring, clipping and adding our own styling.
def safe_char(+c: Char) -> Char:
  +n = Char.to_u32(c)
  control = U32.is_lt(n, 32) || (U32.is_ge(n, 127) && U32.is_le(n, 159))
    || U32.is_eq(n, 1564) || U32.is_eq(n, 8206) || U32.is_eq(n, 8207)
    || (U32.is_ge(n, 8232) && U32.is_le(n, 8238)) || (U32.is_ge(n, 8294) && U32.is_le(n, 8297))
  Bool.pick(Char, control, ' ', c)

# Tail recursion keeps long tasks safe in the source runtime. Only
# json_pretty's structural newlines survive in a detail block.
def sanitize(text: String, +multiline: Bool, acc: String) -> String:
  match text:
    case SNil{}:
      String.reverse(acc)
    case SCon{+c, rest}:
      next = Bool.pick(Char, multiline && Char.is_eq(c, '\n'), c, safe_char(c))
      sanitize(rest, multiline, SCon{next, acc})

def safe(text: String) -> String:
  sanitize(text, False{}, "")

def fit(xs: +List<String>, +room: Nat) -> String:
  match xs:
    case Nil{}:
      ""
    case +g <> rest:
      +n = U32.to_nat(T.cluster(g))
      Bool.pick(Unit -> String, Nat.is_gt(n, room), _ => "", _ => g ++ fit(rest, Nat.sub(room, n)))(Unit{})

def clip(+text: String, +width: Nat) -> String:
  Bool.pick(String, Nat.is_gt(U32.to_nat(T.width(text)), width),
    fit(U.graphemes(text), Nat.sub(width, 1n)) ++ "…", text)

def cell(value: String, +width: Nat) -> String:
  +s = clip(safe(value), width)
  s ++ String.repeat(" ", Nat.sub(width, U32.to_nat(T.width(s)))) ++ "  "

def color(state: String) -> U32:
  match state:
    case "free":
      32
    case "released":
      32
    case "claimed":
      95
    case "blocked":
      91
    case "unavailable":
      91
    case _:
      33

def repo_heading(rows: +List<Row>) -> String:
  match rows:
    case Row{_, _, repo, _, _, _, _, _, _} <> _:
      Bool.pick(String, String.is_empty(repo), "", "Repo")
    case Nil{}:
      ""

def heading(history: Bool, utc: Bool, repo: String) -> Row:
  match history:
    case True{}:
      Row{"", "Room", "", "Event", "Sequence", "Owner", "Task", Bool.pick(String, utc, "Time (UTC)", "Time"), ""}
    case False{}:
      Row{"", "Room", repo, "State", "Branch  +/-", "Owner", "Task / note", Bool.pick(String, utc, "Active (UTC)", "Active"), ""}

def short_time(stamp: String, header: Bool) -> String:
  match stamp header:
    case label True{}:
      label
    case "-" False{}:
      "-"
    case value False{}:
      String.take(String.drop(value, 5n), 14n)

def line(row: Row, +width: Nat, +paint: Bool, selected: Bool, +header: Bool) -> String:
  Row{_, name, +repo, +state, context, owner, +task, stamp, _} = row
  # Give each room its own column. Clipping a long repository name must
  # never hide the room number. History and single-repository views omit it.
  +multi = Bool.not(String.is_empty(repo))
  +repo_w = Bool.pick(Nat, Nat.is_lt(width, 52n), 7n, Bool.pick(Nat, Nat.is_ge(width, 100n), 14n, 10n))
  +available = Nat.sub(width, Bool.pick(Nat, multi, Nat.add(repo_w, 2n), 0n))
  +wide = Nat.is_ge(width, 100n)
  +roomy = Nat.is_ge(available, 100n)
  +regular = Nat.is_ge(available, Bool.pick(Nat, multi, 68n, 70n))
  +small = Nat.is_lt(available, 52n)
  +name_w = Bool.pick(Nat, roomy, 16n, Bool.pick(Nat, regular, 13n, Bool.pick(Nat, Nat.is_lt(available, 40n), 8n, 10n)))
  +state_w = Bool.pick(Nat, roomy, 15n, 11n)
  +ctx_w = Bool.pick(Nat, roomy, 16n, 12n)
  +who_w = Bool.pick(Nat, roomy, 12n, 9n)
  +fixed = Nat.add(6n, Nat.add(name_w, state_w))
  extra = Nat.add(Bool.pick(Nat, regular, Nat.add(2n, ctx_w), 0n),
    Nat.add(Bool.pick(Nat, small, 0n, Nat.add(2n, who_w)), Bool.pick(Nat, wide, 16n, 0n)))
  marker = T.style(paint, 96, Bool.pick(String, selected, "> ", "  "))
  name_cell = cell(name, name_w) ++ Bool.pick(String, multi, cell(repo, repo_w), "")
  state_cell = T.style(paint && Bool.not(header), color(state), cell(state, state_w))
  branch = Bool.pick(String, regular, cell(context, ctx_w), "")
  who = Bool.pick(String, small, "", cell(owner, who_w))
  +task_w = Nat.sub(available, Nat.add(fixed, extra))
  tail = Bool.pick(String, wide, cell(task, task_w) ++ short_time(safe(stamp), header), clip(safe(task), task_w))
  marker ++ name_cell ++ state_cell ++ branch ++ who ++ tail

def lines(rows: +List<Row>, +width: Nat, +paint: Bool, +selected: String) -> +List<String>:
  match rows:
    case Nil{}:
      []
    case +row <> rest:
      line(row, width, paint, String.eq(key(row), selected), False{}) <> lines(rest, width, paint, selected)

def table(+rows: +List<Row>, history: Bool, +width: Nat, +paint: Bool, selected: String, utc: Bool) -> +List<String>:
  labels = T.style(paint, 96, line(heading(history, utc, repo_heading(rows)), width, False{}, False{}, True{}))
  body = Bool.pick(+List<String>, Nat.is_eq(List.length(&2, Row, rows), 0n),
    ["  No matching entries"], lines(rows, width, paint, selected))
  labels <> body

def fit_graphemes(text: String, width: Nat) -> String:
  fit(U.graphemes(text), width)
