import Base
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
  Item{name: String, ref: String, tip: String}

def oid(+s: String) -> Bool:
  +n = String.length(s)
  (Nat.is_eq(n, 40n) || Nat.is_eq(n, 64n)) && List.all(~&2, ~Char,
    ~(c => String.contains("0123456789abcdef", SCon{c, ""})), String.to_list(s))

# Validate the entire request before opening a pool or changing the first ref.
def select(words: +List<String>, +seen: +List<String>) -> C.TaskIO(+List<Item>):
  match words:
    case Nil{}:
      do C.TaskIO<+List<Item>>:
        C.usage(Bool.not(List.is_empty(&2, String, seen)), "Specify CHECKOUT REF TIP.")
        return []
    case +name <> +ref <> +tip <> rest:
      do C.TaskIO<+List<Item>>:
        C.name(name)
        +key : String = name ++ " " ++ ref
        C.usage(String.starts_with(ref, "refs/heads/") && oid(tip)
          && List.all(~&2, ~Char, ~(c => M.visible(c)), String.to_list(ref)) && Bool.not(C.contains(seen, key)),
          "Expected a unique checkout, full local branch ref and full lowercase commit ID.")
        valid : Git.Output <- Git.git(".", ["check-ref-format", ref])
        C.usage(Git.ok(valid), "Invalid local ref.")
        tail : +List<Item> <- select(rest, key <> seen)
        return Item{name, ref, tip} <> tail
    case _:
      C.fail(+List<Item>, 2, "usage", "Expected CHECKOUT REF TIP triples.")

# A dereferencing HEAD verification locks its referent too. Git rejects two
# operations on the same ref, including a switch to the selected topic at
# the same commit. The prepared guard must therefore confirm the exact
# HEAD target before relying on its lock to protect the current base.
def transaction(s: G.Snapshot, config: G.Config, item: Item) -> String:
  G.Snapshot{G.Info{current, _, head, base_tip}, G.Tracking{_, upstream, tip, _, _}} = s
  G.Config{+base, _, _} = config
  Item{_, ref, expected} = item
  "start\nverify HEAD " ++ head ++ "\n"
    ++ Bool.pick(String, String.eq(current, base), "", "option no-deref\nverify refs/heads/" ++ base ++ " " ++ base_tip ++ "\n")
    ++ "option no-deref\nverify " ++ upstream ++ " " ++ tip ++ "\n"
    ++ "option no-deref\ndelete " ++ ref ++ " " ++ expected ++ "\nprepare\n"

# Process.run has no duplex pipes. This fixed Bash adapter drives one Git
# process, with all repository data in literal positional arguments. Only
# send commit after Git has locked the refs and confirmed their old OIDs.
# Require a positive direct-ref record for every participant. Close the
# writer after the final command so Git can exit before we release flock.
def driver() -> String:
  String.join([
    "set -eu",
    "coproc TX { exec setpriv --pdeathsig TERM -- git -C \"$1\" -c core.hooksPath=/dev/null -c hook.reference-transaction.enabled=false update-ref --stdin; }",
    "pid=$TX_PID",
    "writer=${TX[1]}",
    "exec 3<&\"${TX[0]}\"",
    "printf '%s' \"$2\" >&\"$writer\"",
    "ack() { IFS= read -r line <&3 && [[ $line == \"$1: ok\" ]]; }",
    "ack start",
    "ack prepare",
    "guard() {",
    "  local actual expected",
    "  actual=$(git -C \"$1\" symbolic-ref --no-recurse HEAD) || return 1",
    "  [[ $actual == \"${3%%:*}\" ]] || return 1",
    "  for expected in \"$3\" \"$4\" \"$5\" \"$6\"; do",
    "    actual=$(git -C \"$1\" for-each-ref '--format=%(refname):%(objectname):%(symref)' -- \"${expected%%:*}\") || return 1",
    "    [[ $actual == \"$expected:\" ]] || return 1",
    "  done",
    "}",
    "if guard \"$@\"; then action=commit; else action=abort; fi",
    "printf '%s\\n' \"$action\" >&\"$writer\"",
    "exec {writer}>&-",
    "ack \"$action\"",
    "wait \"$pid\"",
    "[[ $action == commit ]]"], "\n")

# A colon cannot occur in a ref. Include both OIDs even when HEAD and
# the base share a lock, since inspection read them in separate commands.
def command(path: String, s: G.Snapshot, config: G.Config, item: Item, input: String) -> List<String>:
  G.Snapshot{G.Info{current, _, head, base_tip}, G.Tracking{_, upstream, tip, _, _}} = s
  G.Config{base, _, _} = config
  Item{_, ref, expected} = item
  Git.environment(["bash", "-p", "-c", driver(), "cleanup", path, input,
    "refs/heads/" ++ current ++ ":" ++ head, "refs/heads/" ++ base ++ ":" ++ base_tip,
    upstream ++ ":" ++ tip, ref ++ ":" ++ expected])

def change(+path: String, +s: G.Snapshot, +config: G.Config, +item: Item, apply: Bool) -> C.TaskIO(String):
  match apply:
    case False{}:
      C.TaskIO.pure(String, "planned")
    case True{}:
      do C.TaskIO<String>:
        args : List<String> = command(path, s, config, item, transaction(s, config, item))
        result : Git.Output <- Git.process("setpriv", "--pdeathsig" <> "KILL" <> "--" <> "flock" <> "-n" <> "-F"
          <> R.marker(path) <> "env" <> args, "", 15000)
        return Bool.pick(String, Git.ok(result), "removed", "failed")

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
  Item{_, +ref, tip} = item
  R.Checkout{+name, +path, +config} = checkout
  do C.TaskIO<String>:
    Room.checkout(db, path, name)
    M.preflight(path)
    +s : G.Snapshot <- Sync.inspect(path, config)
    +problem : String = G.code(G.clean(s))
    C.require(String.is_empty(problem) && M.tracked(s), 4, C.nonempty(problem, "upstream_unverified"), "Cannot verify tracking.")
    evidence : String <- M.compare(db, name, path, config, s)
    +reason : String <- D.scalar(db, "SELECT CASE WHEN value->>'tip'<>?3 THEN 'tip_changed' ELSE value->>'reason' END "
      ++ "FROM json_each(?1,'$.branches') WHERE value->>'ref'=?2", [evidence, ref, tip])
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
  Item{+name, _, _} = item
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
      Item{name, ref, tip} = item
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
