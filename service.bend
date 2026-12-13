import Base
import ./pool.bend as P
import ./registry.bend as R
import ./db.bend as D
import ./leases.bend as L
import ./common.bend as C
import ./remote.bend as Remote
import ./sync.bend as Sync

type Job is Data:
  New{id: String, task: String}
  Resume{task: String}
  Heartbeat{}
  Release{}

def saved_task(s: P.State) -> String:
  match s:
    case P.Free{}:
      ""
    case P.Held{lease, _, _}:
      P.task_of(lease)

# Auto examines candidates one lock at a time. Never precompute Git outcomes
# for a checkout that another process might take before we acquire its lock.
def selected(result: P.Selection) -> P.Decision:
  match result:
    case P.NoCheckout{}:
      P.Rejected{P.NotReady{}}
    case P.Stopped{reason}:
      P.Rejected{reason}
    case P.Selected{_, state, event}:
      P.Applied{state, event}

def decide(job: Job, auto: Bool, name: String, +before: P.State, key: P.Credentials, +now: Nat, ready: Bool) -> P.Decision:
  match job auto:
    case New{id, task} True{}:
      selected(P.auto([P.Candidate{name, before, ready}], P.Lease{id, key, task, now}))
    case New{id, task} False{}:
      P.claim(before, P.Lease{id, key, task, now}, ready)
    case Resume{task} _:
      P.act(before, key, P.Resume{C.nonempty(task, saved_task(before)), ready}, now)
    case Heartbeat{} _:
      P.act(before, key, P.Heartbeat{}, now)
    case Release{} _:
      P.act(before, key, P.BeginRelease{}, now)

def preflight(job: Job, path: String, +config: Remote.Config) -> C.TaskIO(String):
  match job:
    case Release{}:
      C.TaskIO.pure(String, "")
    case Heartbeat{}:
      C.TaskIO.pure(String, "")
    case _:
      do C.TaskIO<String>:
        checked : Sync.Snapshot <- Sync.inspect(path, config)
        return Sync.ready(checked, config)

def is_release(op: P.Operation) -> Bool:
  match op:
    case P.Claim{}:
      False{}
    case P.Release{}:
      True{}

def result_json(db: U32, name: String, op: P.Operation, success: Bool, head: String) -> C.TaskIO(String):
  match op success:
    case P.Claim{} _:
      L.output(db, name, True{})
    case P.Release{} True{}:
      D.scalar(db, "SELECT json_object('checkout',c.name,'path',c.path,'status','free','branch',r.base_branch,'head',?) "
        ++ "FROM checkouts c JOIN repositories r ON r.name=c.repository WHERE c.name=?", [head, name])
    case P.Release{} False{}:
      C.TaskIO.pure(String, "")

def report(op: P.Operation, reason: String, json: String) -> C.TaskIO(String):
  match op reason:
    case _ "":
      C.TaskIO.pure(String, json)
    case P.Claim{} error:
      C.abort(String, 4, "{\"error\":{\"code\":\"claim_blocked\",\"message\":\"Reservation retained. Recover the claim.\","
        ++ "\"details\":{\"reason\":\"" ++ error ++ "\",\"reservation\":" ++ json ++ "}}}")
    case P.Release{} error:
      C.abort(String, 4, "{\"error\":{\"code\":\"release_blocked\",\"message\":\"Reservation retained. Inspect status and retry release.\","
        ++ "\"details\":{\"reason\":\"" ++ error ++ "\"}}}")

# The checkout gate remains locked, but the pool writer lock is free while
# Git runs. Reload the persisted lease before applying the internal result.
def finish(+db: U32, +name: String, key: P.Credentials, +op: P.Operation, result: Sync.Outcome) -> C.TaskIO(String):
  Sync.Outcome{+reason, +head} = result
  do C.TaskIO<String>:
    +success : Bool = String.is_empty(reason)
    D.exec(db, "BEGIN IMMEDIATE")
    before : P.State <- L.read(db, name)
    +at : Nat <- D.now(db)
    outcome : P.ResultOfSync = Bool.pick(P.ResultOfSync, success, P.Success{}, P.Failure{})
    L.apply(db, name, at, P.act(before, key, P.Finish{op, outcome}, at), reason, head)
    out : String <- result_json(db, name, op, success, head)
    D.exec(db, "COMMIT")
    report(op, reason, out)

def complete(db: U32, name: String, path: String, config: Remote.Config, key: P.Credentials, +op: P.Operation) -> C.TaskIO(String):
  do C.TaskIO<String>:
    result : Sync.Outcome <- Sync.run(path, config, is_release(op))
    finish(db, name, key, op, result)

def committed(db: U32, name: String, path: String, config: Remote.Config, key: P.Credentials, job: Job) -> C.TaskIO(String):
  match job:
    case Heartbeat{}:
      L.output(db, name, False{})
    case Release{}:
      complete(db, name, path, config, key, P.Release{})
    case _:
      complete(db, name, path, config, key, P.Claim{})

def skip(decision: P.Decision, auto: Bool) -> Bool:
  match decision:
    case P.Rejected{P.NotReady{}}:
      auto
    case P.Rejected{P.Reserved{}}:
      auto
    case _:
      False{}

def persist(+db: U32, +name: String, path: String, config: Remote.Config, key: P.Credentials,
            job: Job, now: Nat, skip_it: Bool, decision: P.Decision, problem: String) -> C.TaskIO(String):
  match skip_it decision:
    case True{} _:
      do C.TaskIO<String>:
        D.exec(db, "ROLLBACK")
        return ""
    case False{} P.Rejected{P.NotReady{}}:
      C.abort(String, 4, "{\"error\":{\"code\":\"not_ready\",\"message\":\"Checkout is not ready. Inspect status.\","
        ++ "\"details\":{\"reason\":\"" ++ problem ++ "\"}}}")
    case False{} accepted:
      do C.TaskIO<String>:
        L.apply(db, name, now, accepted, "", "")
        D.exec(db, "COMMIT")
        committed(db, name, path, config, key, job)

def start(+db: U32, +name: String, +path: String, +config: Remote.Config, +key: P.Credentials,
          +job: Job, +auto: Bool, initial: P.Decision) -> C.TaskIO(String):
  match initial:
    case P.Rejected{reason}:
      L.reject(String, reason)
    case P.Applied{_, _}:
      do C.TaskIO<String>:
        +problem : String <- preflight(job, path, config)
        ready : Bool = String.is_empty(problem)
        D.exec(db, "BEGIN IMMEDIATE")
        before : P.State <- L.read(db, name)
        +at : Nat <- D.now(db)
        +decision : P.Decision = decide(job, auto, name, before, key, at, ready)
        persist(db, name, path, config, key, job, at, skip(decision, auto), decision, problem)

def locked(+db: U32, +name: String, path: String, config: Remote.Config, +key: P.Credentials, +job: Job, +auto: Bool) -> C.TaskIO(String):
  do C.TaskIO<String>:
    before : P.State <- L.read(db, name)
    +d : P.Decision = decide(job, auto, name, before, key, 0n, True{})
    Bool.pick(C.TaskIO(String), skip(d, auto), C.TaskIO.pure(String, ""), start(db, name, path, config, key, job, auto, d))

def unavailable(auto: Bool, busy: Bool) -> C.TaskIO(String):
  match auto busy:
    case True{} _:
      C.TaskIO.pure(String, "")
    case False{} True{}:
      C.fail(String, 3, "busy", "Another operation is using this checkout.")
    case False{} False{}:
      C.fail(String, 4, "unavailable", "Checkout or pool binding is missing or changed.")

def with_gate(+db: U32, +gate: U32, +name: String, path: String, config: Remote.Config,
              key: P.Credentials, job: Job, +auto: Bool, acquired: Bool) -> C.TaskIO(String):
  match acquired:
    case False{}:
      unavailable(auto, True{})
    case True{}:
      do C.TaskIO<String>:
        id : String <- R.pool_id(db)
        ours : Bool <- R.belongs(gate, id, name)
        out : String <- Bool.pick(C.TaskIO(String), ours, locked(db, name, path, config, key, job, auto), unavailable(auto, False{}))
        D.exec(gate, "ROLLBACK")
        return out

def attempt(db: U32, name: String, +path: String, config: Remote.Config, key: P.Credentials,
            job: Job, auto: Bool, accessible: Bool) -> C.TaskIO(String):
  match accessible:
    case False{}:
      unavailable(auto, False{})
    case True{}:
      do C.TaskIO<String>:
        +gate : U32 <- D.open(R.marker(path))
        acquired : Bool <- D.try_lock(gate)
        out : String <- with_gate(db, gate, name, path, config, key, job, auto, acquired)
        D.close(gate)
        return out

def candidate(db: U32, checkout: R.Checkout, key: P.Credentials, job: Job, auto: Bool) -> C.TaskIO(String):
  R.Checkout{name, +path, config} = checkout
  do C.TaskIO<String>:
    accessible : Bool <- R.accessible(path)
    attempt(db, name, path, config, key, job, auto, accessible)

def search(xs: +List<String>, +db: U32, +key: P.Credentials, +job: Job) -> C.TaskIO(String):
  match xs:
    case Nil{}:
      C.fail(String, 3, "no_checkout", "No prepared checkout is available.")
    case Con{name, rest}:
      do C.TaskIO<String>:
        checkout : R.Checkout <- R.checkout(db, name, "")
        +out : String <- candidate(db, checkout, key, job, True{})
        Bool.pick(C.TaskIO(String), String.is_empty(out), search(rest, db, key, job), C.TaskIO.pure(String, out))

def request(+db: U32, name: String, repo: String, prefer: String, key: P.Credentials, job: Job) -> C.TaskIO(String):
  match name:
    case "auto":
      do C.TaskIO<String>:
        selected_repo : String <- R.auto_repo(db, repo)
        names : +List<String> <- R.candidates(db, selected_repo, prefer)
        search(names, db, key, job)
    case explicit:
      do C.TaskIO<String>:
        checkout : R.Checkout <- R.checkout(db, explicit, repo)
        candidate(db, checkout, key, job, False{})
