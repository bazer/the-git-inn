import Base
import ../domain/readiness.bend as G
import ./common.bend as C
import ../domain/pool.bend as P
import ../storage/registry.bend as R
import ../storage/db.bend as D
import ../storage/sessions.bend as B
import ../git/local.bend as Git
import ../git/sync.bend as Sync

# Capture before opening the marker. Never take a new baseline after
# waiting for either the checkout gate or the pool writer.
type Target is Data:
  Target{path: String, original: String}

def location(target: Target) -> String:
  Target{path, _} = target
  path

def identity(+path: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    r : Git.Output <- Git.run("stat", ["-c", "%d:%i", "--", path, path ++ "/.git", R.marker(path)])
    return Git.text(r)

def capture(+path: String, release: Bool) -> C.TaskIO(Target):
  do C.TaskIO<Target>:
    original : String <- Bool.pick(C.TaskIO(String), release, identity(path), C.TaskIO.pure(String, ""))
    return Target{path, original}

def matches(path: String, +original: String) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    current : String <- identity(path)
    return Bool.not(String.is_empty(original)) && String.eq(original, current)

def acquired(target: Target, release: Bool) -> C.TaskIO(Unit):
  match target release:
    case _ False{}:
      C.TaskIO.pure(Unit, Unit{})
    case Target{path, original} True{}:
      do C.TaskIO<Unit>:
        valid : Bool <- matches(path, original)
        C.require(valid, 4, "unavailable", "Checkout changed while acquiring the marker.")

def verify_session(db: U32, name: String, id: String, key: P.Credentials) -> C.TaskIO(Unit):
  match id:
    case "":
      C.TaskIO.pure(Unit, Unit{})
    case saved:
      B.verify(db, name, saved, key)

# Low-level returns have no session slot. Keep their reservation ID too,
# even if the same credentials are later reused.
def binding(db: U32, name: String, path: String, +key: P.Credentials, policy: String, config: G.Config) -> C.TaskIO(String):
  G.Config{base, remote, expected} = config
  D.scalar(db, "SELECT json_array(l.reservation_id,c.repository,s.id,s.root) FROM settings s, leases l "
    ++ "JOIN checkouts c ON c.name=l.checkout JOIN repositories r ON r.name=c.repository "
    ++ "WHERE c.name=? AND c.path=? AND l.owner=? AND l.token=? AND l.state='releasing' AND l.operation='release' "
    ++ "AND r.sync_mode=? AND r.base_branch=? AND CASE WHEN r.sync_mode='none' THEN '' ELSE r.remote END=? "
    ++ "AND r.remote_identity=?", [name, path, P.owner(key), P.token(key), policy, base, remote, expected])

type Probe is Data:
  Claim{path: String, config: G.Config}
  Release{path: String, config: G.Config, deadline: Nat, db: U32, name: String, id: String,
          key: P.Credentials, original: String, saved: String, policy: String}

def prepare(+db: U32, +name: String, id: String, target: Target, +config: G.Config, +key: P.Credentials,
            +policy: String, release: Bool) -> C.TaskIO(Probe):
  match target release:
    case Target{path, _} False{}:
      C.TaskIO.pure(Probe, Claim{path, config})
    case Target{+path, original} True{}:
      do C.TaskIO<Probe>:
        +saved : String <- binding(db, name, path, key, policy, config)
        C.require(Bool.not(String.is_empty(saved)), 3, "operation_changed", "Return changed. Inspect status.")
        start : Nat <- C.lift(Nat, IO.now())
        return Release{path, config, Nat.add(start, 500n), db, name, id, key, original, saved, policy}

# Also check in the final transaction. Even a failed or timed-out probe
# must never mark a replacement reservation blocked.
def confirm(context: Probe) -> C.TaskIO(Unit):
  match context:
    case Claim{_, _}:
      C.TaskIO.pure(Unit, Unit{})
    case Release{path, config, _, db, name, _, key, _, saved, policy}:
      do C.TaskIO<Unit>:
        row : String <- binding(db, name, path, key, policy, config)
        C.require(String.eq(row, saved), 3, "operation_changed", "Return changed. Inspect status.")

# The pool writer may have been held since the last successful Git read.
def confirm_success(context: Probe, success: Bool) -> C.TaskIO(Unit):
  match context success:
    case Release{path, _, _, _, _, _, _, original, _, _} True{}:
      do C.TaskIO<Unit>:
        valid : Bool <- matches(path, original)
        C.require(valid, 3, "operation_changed", "Checkout changed. Inspect status.")
    case _ _:
      C.TaskIO.pure(Unit, Unit{})

def revalidate(context: Probe, db: U32, name: String, id: String, +path: String, key: P.Credentials,
               original: String) -> C.TaskIO(Bool):
  do C.TaskIO<Bool>:
    current : String <- identity(path)
    safe : Bool <- R.accessible(path)
    confirm(context)
    verify_session(db, name, id, key)
    return safe && String.eq(original, current)

def busy() -> C.TaskIO(G.Snapshot):
  C.TaskIO.pure(G.Snapshot, Sync.unavailable(G.Ineligible{G.GitInProgress{}}))

# Only the read probe repeats. Every stage shares the same deadline, including
# verification after a successful switch, fetch or fast-forward.
def wait(fuel: Nat, +path: String, +config: G.Config, +deadline: Nat, check: C.TaskIO(Bool), state: Git.Activity) -> C.TaskIO(G.Snapshot):
  match fuel state:
    case _ Git.InProgress{}:
      busy()
    case _ Git.Idle{}:
      do C.TaskIO<G.Snapshot>:
        valid : Bool <- check
        Bool.pick(C.TaskIO(G.Snapshot), valid, Sync.inspect(path, config),
          C.TaskIO.pure(G.Snapshot, Sync.unavailable(G.Ineligible{G.BindingChanged{}})))
    case 0n Git.Locked{}:
      busy()
    case 1n+n Git.Locked{}:
      do C.TaskIO<G.Snapshot>:
        now : Nat <- C.lift(Nat, IO.now())
        Bool.pick(C.TaskIO(G.Snapshot), Nat.is_le(Nat.add(now, 20n), deadline), (do C.TaskIO<G.Snapshot>:
          C.lift(Unit, IO.sleep(20))
          next : Git.Activity <- Git.activity(path)
          wait(n, path, config, deadline, check, next)
        ), busy())

def examine(+path: String, +config: G.Config, deadline: Nat, check: C.TaskIO(Bool), state: Git.Activity) -> C.TaskIO(G.Snapshot):
  match state:
    case Git.InProgress{}:
      busy()
    case Git.Idle{}:
      Sync.details(Git.Reader{path, False{}}, config, True{})
    case Git.Locked{}:
      do C.TaskIO<G.Snapshot>:
        # A dirty tree, broken tracking or uncertain read cannot be cured by waiting.
        s : G.Snapshot <- Sync.details(Git.Reader{path, False{}}, config, True{})
        Bool.pick(C.TaskIO(G.Snapshot), G.ok(G.clean(s)), wait(25n, path, config, deadline, check, Git.Locked{}), busy())

def probe(+context: Probe) -> C.TaskIO(G.Snapshot):
  match context:
    case Claim{path, config}:
      Sync.inspect(path, config)
    case Release{+path, config, deadline, db, name, id, key, +original, _, _}:
      do C.TaskIO<G.Snapshot>:
        valid : Bool <- matches(path, original)
        Bool.pick(C.TaskIO(G.Snapshot), valid, (do C.TaskIO<G.Snapshot>:
          state : Git.Activity <- Git.activity(path)
          snapshot : G.Snapshot <- examine(path, config, deadline, revalidate(context, db, name, id, path, key, original), state)
          # A successful inspection may authorize the next Git mutation.
          same : Bool <- matches(path, original)
          return Bool.pick(G.Snapshot, same, snapshot, Sync.unavailable(G.Ineligible{G.BindingChanged{}}))
        ), C.TaskIO.pure(G.Snapshot, Sync.unavailable(G.Ineligible{G.BindingChanged{}})))
