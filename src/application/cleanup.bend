import Base
import 0x8a70e484ba69c9c0d8a7bf246f460cfb/process.bend as Proc
import 0x8d5f1a30a3a3ca63c64b43b43f3bed41/os.bend as Tty
import ../git/transaction.bend as Tx
import ./common.bend as C
import ./maintenance.bend as M
import ./room.bend as Room
import ../domain/readiness.bend as G
import ../git/local.bend as Git
import ../git/sync.bend as Sync
import ../storage/db.bend as D
import ../storage/registry.bend as R
import ../storage/schema.bend as Schema

type Item is Data:
  Item{name: String, ref: String, tip: String, comparison: String}

def oid(+s: String) -> Bool:
  +n = String.length(s)
  (Nat.is_eq(n, 40n) || Nat.is_eq(n, 64n)) && List.all(~&2, ~Char,
    ~(c => String.contains("0123456789abcdef", SCon{c, ""})), String.to_list(s))

# Validate the entire request before opening a pool or changing the first ref.
def select(words: +List<String>, +seen: +List<String>) -> C.TaskIO(+List<Item>):
  match words:
    case Nil{}:
      do C.TaskIO<+List<Item>>:
        C.usage(Bool.not(List.is_empty(&2, String, seen)), "Specify ROOM REF TIP.")
        return []
    case +name <> +ref <> +tip <> rest:
      do C.TaskIO<+List<Item>>:
        C.name(name)
        +key : String = name ++ " " ++ ref
        C.usage(String.starts_with(ref, "refs/heads/") && oid(tip)
          && List.all(~&2, ~Char, ~(c => M.visible(c)), String.to_list(ref)) && Bool.not(C.contains(seen, key)),
          "Expected a unique room, full local branch ref and full lowercase commit ID.")
        valid : Git.Output <- Git.git(".", ["check-ref-format", ref])
        C.usage(Git.ok(valid), "Invalid local ref.")
        tail : +List<Item> <- select(rest, key <> seen)
        return Item{name, ref, tip, ""} <> tail
    case _:
      C.fail(+List<Item>, 2, "usage", "Expected ROOM REF TIP triples.")

# A dereferencing HEAD verification locks its referent too. Git rejects two
# operations on the same ref, including a switch to the selected topic at
# the same commit. The prepared guard must therefore confirm the exact
# HEAD target before relying on its lock to protect the current base.
def transaction(s: G.Snapshot, config: G.Config, item: Item) -> String:
  G.Snapshot{G.Info{current, _, head, base_tip}, G.Tracking{_, upstream, tip, _, _}} = s
  G.Config{+base, _, _} = config
  Item{_, ref, expected, _} = item
  "start\nverify HEAD " ++ head ++ "\n"
    ++ Bool.pick(String, String.eq(current, base), "", "option no-deref\nverify refs/heads/" ++ base ++ " " ++ base_tip ++ "\n")
    ++ "option no-deref\nverify " ++ upstream ++ " " ++ tip ++ "\n"
    ++ "option no-deref\ndelete " ++ ref ++ " " ++ expected ++ "\nprepare\n"

# All five probes share one budget. Never send commit on a failed or late
# probe, even if the supervisor has not yet delivered its timeout signal.
def confirm(path: String, args: List<String>, expected: String, +deadline: Nat) -> C.TaskIO(Unit):
  do C.TaskIO<Unit>:
    +now : Nat <- C.lift(Nat, IO.now())
    C.require(Nat.is_lt(now, deadline), 4, "expired", "Transaction expired.")
    r : Git.Output <- Git.process("setpriv", "--pdeathsig" <> "KILL" <> "--" <> "env" <> Git.git_args(path, args, []),
      "", U32.from_nat(Nat.sub(deadline, now)))
    C.require(String.eq(Git.text(r), expected ++ "\n"), 4, "changed", "Cannot verify a prepared ref.")

# Check the complete record, including the empty symref field. HEAD and
# the base may share a lock but were inspected separately.
def direct(path: String, +ref: String, tip: String, deadline: Nat) -> C.TaskIO(Unit):
  confirm(path, ["for-each-ref", "--format=%(refname):%(objectname):%(symref)", "--", ref],
    ref ++ ":" ++ tip ++ ":", deadline)

def guard(+path: String, s: G.Snapshot, config: G.Config, item: Item, +deadline: Nat) -> C.TaskIO(Bool):
  G.Snapshot{G.Info{+current, _, head, base_tip}, G.Tracking{_, upstream, tip, _, _}} = s
  G.Config{base, _, _} = config
  Item{_, ref, expected, _} = item
  do C.TaskIO<Bool>:
    confirm(path, ["symbolic-ref", "--no-recurse", "HEAD"], "refs/heads/" ++ current, deadline)
    direct(path, "refs/heads/" ++ current, head, deadline)
    direct(path, "refs/heads/" ++ base, base_tip, deadline)
    direct(path, upstream, tip, deadline)
    direct(path, ref, expected, deadline)
    now : Nat <- C.lift(Nat, IO.now())
    return Nat.is_lt(now, deadline)

def change(+path: String, +s: G.Snapshot, +config: G.Config, +item: Item, apply: Bool) -> C.TaskIO(String):
  match apply:
    case False{}:
      C.TaskIO.pure(String, "planned")
    case True{}:
      do C.TaskIO<String>:
        now : Nat <- C.lift(Nat, IO.now())
        ok : Bool <- Tx.run(path, transaction(s, config, item), guard(path, s, config, item, Nat.add(now, 15000n)))
        return Bool.pick(String, ok, "removed", "failed")

def version(db: U32) -> C.TaskIO(String):
  D.scalar(db, "SELECT CAST(data_version AS TEXT) FROM pragma_data_version", [])

# Git accepts custom root aliases such as REVIEW even when for-each-ref
# --include-root-refs omits them. Other uppercase files (COMMIT_EDITMSG)
# need not be refs. Check only the prefix, then let Git resolve the chain.
def root_alias(path: String, ref: String, name: String, prefix: String) -> C.TaskIO(Unit):
  match prefix:
    case "ref:":
      do C.TaskIO<Unit>:
        +target : Git.Output <- Git.git(path, ["symbolic-ref", "--quiet", name])
        C.require(Git.ok(target) && Bool.not(String.eq(Git.text(target), ref ++ "\n")),
          4, "symbolic", "Cannot rule out root aliases.")
    case _:
      C.TaskIO.pure(Unit, Unit{})

def roots(+path: String, +ref: String, names: +List<String>) -> C.TaskIO(Unit):
  match names:
    case Nil{}:
      C.TaskIO.pure(Unit, Unit{})
    case +record <> rest:
      do C.TaskIO<Unit>:
        C.require(String.starts_with(record, "f"), 4, "symbolic", "Unexpected root ref type.")
        +name : String = String.drop(record, 1n)
        +prefix : Git.Output <- Git.run("head", ["-c", "4", "--", path ++ "/.git/" ++ name])
        C.require(Git.ok(prefix), 4, "symbolic", "Cannot inspect root ref.")
        root_alias(path, ref, name, Git.text(prefix))
        roots(path, ref, rest)

# Require one independent worktree with a direct HEAD. Do not leave a
# symbolic alias dangling, even if the alias itself was not selected.
def worktree(+path: String, +ref: String, s: G.Snapshot) -> C.TaskIO(Unit):
  G.Snapshot{G.Info{+current, _, head, _}, _} = s
  do C.TaskIO<Unit>:
    common : Git.Output <- Git.git(path, ["rev-parse", "--path-format=absolute", "--git-common-dir"])
    C.require(String.eq(Git.line(common), path ++ "/.git"), 4, "shared_refs", "Cannot verify the Git directory.")
    +aliases : Git.Output <- Git.git(path, ["for-each-ref", "--format=%(symref)"])
    C.require(Git.ok(aliases) && Bool.not(C.contains(R.names(Git.line(aliases)), ref)), 4, "symbolic", "Cannot rule out aliases.")
    +files : Git.Output <- Git.run("find", [path ++ "/.git", "-maxdepth", "1", "-regextype", "posix-extended",
      "-regex", ".*/[A-Z_]+", "-printf", "%y%f\n"])
    C.require(Git.ok(files), 4, "symbolic", "Cannot enumerate root refs.")
    roots(path, ref, R.names(Git.line(files)))
    direct : Git.Output <- Git.git(path, ["symbolic-ref", "--no-recurse", "HEAD"])
    trees : Git.Output <- Git.git(path, ["worktree", "list", "--porcelain"])
    C.require(String.eq(Git.line(direct), "refs/heads/" ++ current) && String.eq(Git.text(trees),
      "worktree " ++ path ++ "\nHEAD " ++ head ++ "\nbranch refs/heads/" ++ current ++ "\n\n"),
      4, "worktree_changed", "Cannot verify a single unchanged worktree.")
    M.idle(path)

def location(c: R.Checkout) -> String:
  R.Checkout{_, path, _} = c
  path

def verify(+db: U32, +item: Item, +checkout: R.Checkout, before: String, apply: Bool) -> C.TaskIO(String):
  Item{_, +ref, tip, comparison} = item
  R.Checkout{+name, +path, +config} = checkout
  do C.TaskIO<String>:
    Room.checkout(db, path, name)
    M.preflight(path)
    +s : G.Snapshot <- Sync.inspect(path, config)
    +problem : String = G.code(G.clean(s))
    C.require(String.is_empty(problem) && M.tracked(s), 4, C.nonempty(problem, "upstream_unverified"), "Cannot verify tracking.")
    evidence : String <- M.compare(db, name, path, config, s)
    +reason : String <- D.scalar(db, "SELECT CASE WHEN value->>'tip'<>?3 THEN 'tip_changed' "
      ++ "WHEN ?4<>'' AND json_remove(?1,'$.branches')<>?4 THEN 'comparison_changed' ELSE value->>'reason' END "
      ++ "FROM json_each(?1,'$.branches') WHERE value->>'ref'=?2", [evidence, ref, tip, comparison])
    C.require(String.eq(reason, "fully_merged"), 4, C.nonempty(reason, "missing"), "Branch is not eligible.")
    worktree(path, ref, s)
    after : String <- version(db)
    C.require(String.eq(before, after), 3, "pool_changed", "Repeat the preview.")
    change(path, s, config, item, apply)

def locked(+db: U32, +item: Item, +checkout: R.Checkout, before: String, apply: Bool) -> C.TaskIO(String):
  R.Checkout{+name, +path, _} = checkout
  do C.TaskIO<String>:
    table : String <- D.scalar(db, "SELECT name FROM sqlite_master WHERE name='sessions'", [])
    binding : String = Bool.pick(String, String.is_empty(table), "", " OR EXISTS(SELECT 1 FROM sessions WHERE checkout=?1)")
    held : String <- D.scalar(db, "SELECT 'yes' WHERE EXISTS(SELECT 1 FROM leases WHERE checkout=?1)" ++ binding, [name])
    C.require(String.is_empty(held), 3, "reserved", "Checkout is reserved.")
    idle : Git.Output <- Git.run("flock", ["-n", R.marker(path), "true"])
    C.require(Git.ok(idle), 3, "busy", "Git may still be running.")
    verify(db, item, checkout, before, apply)

def hold(gate: R.Gate, action: C.TaskIO(String)) -> C.TaskIO(String):
  match gate:
    case R.Refused{reason}:
      C.fail(String, 3, G.reason_code(reason), "Cannot acquire checkout gate.")
    case R.Opened{handle}:
      C.finally(String, action, D.close(handle))

def attempt(+db: U32, +item: Item, apply: Bool) -> C.TaskIO(String):
  Item{+name, _, _, _} = item
  do C.TaskIO<String>:
    before : String <- version(db)
    +checkout : R.Checkout <- R.checkout(db, name, "")
    path : String = location(checkout)
    pool : String <- R.pool_id(db)
    gate : R.Gate <- R.gate(path, pool, name, True{})
    hold(gate, locked(db, item, checkout, before, apply))

def outcome(db: U32, result: Result<&1, &1, C.Problem, String>) -> C.TaskIO(String):
  match result:
    case Done{status}:
      C.TaskIO.pure(String, status)
    case Fail{C.Diagnostic{1, _}}:
      C.TaskIO.pure(String, "failed")
    case Fail{C.Diagnostic{_, message}}:
      D.scalar(db, "SELECT CASE WHEN json_valid(?1) THEN ?1->>'$.error.code' ELSE 'failed' END", [message])
    case _:
      C.TaskIO.pure(String, "failed")

def rows(+db: U32, items: +List<Item>, +apply: Bool) -> C.TaskIO(+List<String>):
  match items:
    case Nil{}:
      C.TaskIO.pure(+List<String>, [])
    case +item <> rest:
      Item{name, ref, tip, _} = item
      do C.TaskIO<+List<String>>:
        result : Result<&1, &1, C.Problem, String> <- C.lift(Result<&1, &1, C.Problem, String>, attempt(db, item, apply))
        status : String <- outcome(db, result)
        row : String <- D.scalar(db, "SELECT json_object('checkout',?1,'ref',?2,'tip',?3,'reason',?4)", [name, ref, tip, status])
        tail : +List<String> <- rows(db, rest, apply)
        return row <> tail

def run(+db: U32, items: +List<Item>, apply: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    D.exec(db, "PRAGMA query_only=ON")
    schema : String <- Schema.version(db)
    C.usage(Bool.not(String.eq(schema, "1")), "Cleanup requires a supported pool with tracking metadata.")
    results : +List<String> <- rows(db, items, apply)
    +report : String <- D.scalar(db, "WITH items AS (SELECT value,value->>'reason' AS reason FROM json_each(?)) "
      ++ "SELECT json_object('planned',json_group_array(json(value)) FILTER(WHERE reason='planned'),"
      ++ "'removed',json_group_array(json(value)) FILTER(WHERE reason='removed'),"
      ++ "'failed',json_group_array(json(value)) FILTER(WHERE reason='failed'),"
      ++ "'skipped',json_group_array(json(value)) FILTER(WHERE reason NOT IN ('planned','removed','failed'))) FROM items",
      ["[" ++ String.join(results, ",") ++ "]"])
    failed : String <- D.scalar(db, "SELECT 'yes' WHERE json_array_length(?,'$.failed')>0", [report])
    Bool.pick(C.TaskIO(String), String.is_empty(failed), C.TaskIO.pure(String, report), C.reject(String, C.Unhealthy{report}))

# Read one complete canonical line. An interrupted, truncated or unterminated
# answer must never be treated as consent.
def answer(pair: File & Result<&1, &1, U32 & String, String>) -> C.TaskIO(String):
  (file, result) = pair
  do C.TaskIO<String>:
    C.lift(Unit, File.close(file))
    +line : String = C.env_value(result)
    +size : Nat = Nat.sub(String.length(line), 1n)
    return Bool.pick(String, String.eq(String.drop(line, size), "\n"), String.take(line, size), "")

def ask(device: String, prompt: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    opened : Result<&1, &1, U32 & String, File> <- C.lift(Result<&1, &1, U32 & String, File>, File.open(device, "r"))
    file : File <- C.checked(File, opened, "Cannot read terminal input.")
    C.lift(Unit, IO.write(prompt))
    reply : File & Result<&1, &1, U32 & String, String> <- C.lift(File & Result<&1, &1, U32 & String, String>, File.read_line(file, 4096))
    answer(reply)

def add_choice(fields: List<String>, acc: +List<Item>) -> +List<Item>:
  match fields:
    case name <> ref <> tip <> comparison <> Nil{}:
      Item{name, ref, tip, comparison} <> acc
    case _:
      []

# Both paths refer only to this immutable preview. Match the displayed
# decimal number exactly and discard the whole selection on any bad entry.
def choose(+db: U32, +choices: String, numbers: +List<String>, +seen: +List<String>, acc: +List<Item>) -> C.TaskIO(+List<Item>):
  match numbers:
    case Nil{}:
      C.TaskIO.pure(+List<Item>, List.reverse(&2, Item, acc))
    case "" <> rest:
      choose(db, choices, rest, seen, acc)
    case +number <> rest:
      do C.TaskIO<+List<Item>>:
        fields : List<String> <- D.row(db, "SELECT value->>0,value->>1,value->>2,value->>3 FROM json_each(?) WHERE CAST(key+1 AS TEXT)=?",
          [choices, number], 4n)
        +next : +List<Item> = add_choice(fields, acc)
        valid : Bool = List.all(~&2, ~Char, ~Char.is_digit, String.to_list(number))
          && Bool.not(C.contains(seen, number) || List.is_empty(&2, Item, next))
        Bool.pick(C.TaskIO(+List<Item>), valid, choose(db, choices, rest, number <> seen, next), C.TaskIO.pure(+List<Item>, []))

def candidates(db: U32, report: String, room: String, branch: String) -> C.TaskIO(String):
  D.scalar(db, "SELECT json_group_array(json_array(r.value->>'checkout',b.value->>'ref',b.value->>'tip',"
    ++ "json_remove(r.value->'git','$.branches'))) FROM json_each(?1,'$.rooms') r, json_each(r.value,'$.git.branches') b "
    ++ "WHERE b.value->>'candidate' AND (?2='' OR (r.value->>'checkout'=?2 AND b.value->>'ref'='refs/heads/'||?3))",
    [report, room, branch])

def pick(+db: U32, device: String, report: String, items: +List<String>) -> C.TaskIO(+List<Item>):
  match items:
    case Nil{}:
      do C.TaskIO<+List<Item>>:
        +choices : String <- candidates(db, report, "", "")
        +menu : String <- D.scalar(db, "SELECT coalesce(group_concat(printf('%-3d  %-8s  %s  %.7s',key+1,value->>0,substr(value->>1,12),value->>2),char(10)),'') FROM json_each(?)", [choices])
        numbers : String <- Bool.pick(C.TaskIO(String), String.is_empty(menu), C.TaskIO.pure(String, ""),
          ask(device, "     Room      Merged branch  Commit\n" ++ menu ++ "\nSelect branches by number (Enter to cancel) > "))
        choose(db, choices, String.split(numbers, ' '), [], [])
    case room <> branch <> Nil{}:
      do C.TaskIO<+List<Item>>:
        choices : String <- candidates(db, report, room, branch)
        choose(db, choices, ["1"], [], [])
    case _:
      C.fail(+List<Item>, 2, "usage", "Expected a room and short branch name.")

def review(items: +List<Item>) -> String:
  match items:
    case Nil{}:
      ""
    case Item{name, ref, tip, _} <> rest:
      name ++ "  " ++ String.drop(ref, 11n) ++ "  " ++ tip ++ "\n" ++ review(rest)

def remove(+db: U32, items: +List<Item>, approved: Bool) -> C.TaskIO(String):
  match approved:
    case False{}:
      C.TaskIO.pure(String, "Cancelled.")
    case True{}:
      do C.TaskIO<String>:
        results : +List<String> <- rows(db, items, True{})
        +data : String = "[" ++ String.join(results, ",") ++ "]"
        +summary : String <- D.scalar(db, "SELECT group_concat(CASE value->>'reason' WHEN 'removed' THEN 'Removed ' "
          ++ "WHEN 'failed' THEN 'Failed to remove ' ELSE 'Skipped ' END || substr(value->>'ref',12) || ' from ' || (value->>'checkout') "
          ++ "|| CASE WHEN value->>'reason' IN ('removed','failed') THEN '.' ELSE ' (' || (value->>'reason') || ').' END,char(10)) FROM json_each(?)", [data])
        failed : String <- D.scalar(db, "SELECT 'yes' FROM json_each(?) WHERE value->>'reason'='failed'", [data])
        Bool.pick(C.TaskIO(String), String.is_empty(failed), C.TaskIO.pure(String, summary), C.reject(String, C.Unhealthy{summary}))

def approve(db: U32, device: String, items: +List<Item>) -> C.TaskIO(String):
  match items:
    case Nil{}:
      C.TaskIO.pure(String, "No eligible branches selected. Cancelled.")
    case +first <> +rest:
      do C.TaskIO<String>:
        prompt : String = Bool.pick(String, List.is_empty(&2, Item, rest),
          "Remove this local branch and its reflog?", "Remove these local branches and their reflogs?")
        reply : String <- ask(device, review(first <> rest) ++ prompt ++ " [y/N] ")
        remove(db, first <> rest, C.contains(["y", "Y", "yes", "YES"], reply))

def short_selection(items: +List<String>) -> C.TaskIO(Unit):
  match items:
    case Nil{}:
      C.TaskIO.pure(Unit, Unit{})
    case room <> +branch <> Nil{}:
      do C.TaskIO<Unit>:
        C.name(room)
        C.usage(Bool.not(String.starts_with(branch, "refs/heads/")), "Supply a short branch name for interactive removal.")
        Git.validate_branch(branch)
    case _:
      C.fail(Unit, 2, "usage", "Supply ROOM BRANCH or exact selections with --dry-run or --apply.")

def terminal(items: +List<String>) -> C.TaskIO(String):
  do C.TaskIO<String>:
    short_selection(items)
    output : Bool <- C.lift(Bool, Tty.stdout_tty())
    pid : U32 <- C.lift(U32, Proc.pid())
    +device : String = "/proc/" ++ U32.show(pid) ++ "/fd/0"
    input : Git.Output <- Git.run("stty", ["-F", device, "-g"])
    C.usage(output && Git.ok(input), "Interactive removal requires terminal input and output.")
    return device

def interactive(+db: U32, +device: String, items: +List<String>) -> C.TaskIO(String):
  do C.TaskIO<String>:
    # Maintenance commits its read transaction before either prompt.
    report : String <- M.run(db, "", True{})
    selected : +List<Item> <- pick(db, device, report, items)
    approve(db, device, selected)
