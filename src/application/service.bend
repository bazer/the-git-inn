import Base
import ../domain/readiness.bend as G
import ../domain/session.bend as M
import ../domain/pool.bend as P
import ../storage/registry.bend as R
import ../storage/db.bend as D
import ../storage/leases.bend as L
import ../storage/sessions.bend as B
import ./common.bend as C
import ./recovery.bend as Recovery
import ../git/sync.bend as Sync
import ./return.bend as Return

type Job is Data:
  New{id: String, task: String}
  Book{id: String, task: String, repo: String}
  Resume{task: String}
  Heartbeat{}
  Release{}
  RetryRelease{}

def saved_task(s: P.State) -> String:
  match s:
    case P.Free{}:
      ""
    case P.Held{lease, _, _}:
      P.task_of(lease)

# Auto examines candidates one lock at a time. Never precompute Git outcomes
# for a checkout that another process might take before we acquire its lock.
def decide(job: Job, +before: P.State, key: P.Credentials, +now: Nat, ready: Bool) -> P.Decision:
  match job:
    case Book{id, task, _}:
      P.claim(before, P.Lease{id, key, task, now}, ready)
    case New{id, task}:
      P.claim(before, P.Lease{id, key, task, now}, ready)
    case Resume{task}:
      P.act(before, key, P.Resume{C.nonempty(task, saved_task(before)), ready}, now)
    case Heartbeat{}:
      P.act(before, key, P.Heartbeat{}, now)
    case Release{}:
      P.act(before, key, P.BeginRelease{}, now)
    case RetryRelease{}:
      P.act(before, key, P.BeginRelease{}, now)

def preflight(job: Job, path: String, +config: G.Config) -> C.TaskIO(G.Check):
  match job:
    case Release{}:
      C.TaskIO.pure(G.Check, G.Eligible{})
    case RetryRelease{}:
      C.TaskIO.pure(G.Check, G.Eligible{})
    case Heartbeat{}:
      C.TaskIO.pure(G.Check, G.Eligible{})
    case _:
      do C.TaskIO<G.Check>:
        checked : G.Snapshot <- Sync.inspect(path, config)
        return G.ready(checked, config)

def is_release(op: P.Operation) -> Bool:
  match op:
    case P.Claim{}:
      False{}
    case P.Release{}:
      True{}

def result_json(db: U32, name: String, op: P.Operation, success: Bool, head: String, private: Bool) -> C.TaskIO(String):
  match op success:
    case P.Claim{} _:
      L.output(db, name, private)
    case P.Release{} True{}:
      D.scalar(db, "SELECT json_object('checkout',c.name,'path',c.path,'status','free','branch',r.base_branch,'head',?) "
        ++ "FROM checkouts c JOIN repositories r ON r.name=c.repository WHERE c.name=?", [head, name])
    case P.Release{} False{}:
      C.TaskIO.pure(String, "")

def report(op: P.Operation, reason: G.Check, json: String) -> C.TaskIO(String):
  match op reason:
    case _ G.Eligible{}:
      C.TaskIO.pure(String, json)
    case P.Claim{} error:
      C.abort(String, 4, "{\"error\":{\"code\":\"claim_blocked\",\"message\":\"Claim blocked. Reservation retained.\","
        ++ "\"details\":{\"reason\":\"" ++ G.code(error) ++ "\",\"reservation\":" ++ json ++ "}}}")
    case P.Release{} error:
      C.abort(String, 4, "{\"error\":{\"code\":\"release_blocked\",\"message\":\"Return blocked. Reservation retained.\","
        ++ "\"details\":{\"reason\":\"" ++ G.code(error) ++ "\"}}}")

# The checkout gate remains locked, but the pool writer lock is free while
# Git runs. Reload the persisted lease before applying the internal result.
def finish(+probe: Return.Probe, +db: U32, +name: String, +id: String, +key: P.Credentials, +op: P.Operation, result: G.Outcome) -> C.TaskIO(String):
  G.Outcome{+reason, +head} = result
  do C.TaskIO<String>:
    +success : Bool = G.ok(reason)
    D.exec(db, "BEGIN IMMEDIATE")
    Return.confirm(probe)
    Return.confirm_success(probe, success)
    +before : P.State <- L.read(db, name)
    +at : Nat <- D.now(db)
    +outcome : P.ResultOfSync = Bool.pick(P.ResultOfSync, success, P.Success{}, P.Failure{})
    B.complete(db, name, id, key, before, op, outcome)
    L.apply(db, name, at, P.act(before, key, P.Finish{op, outcome}, at), G.code(reason), head)
    out : String <- result_json(db, name, op, success, head, String.is_empty(id))
    D.exec(db, "COMMIT")
    report(op, reason, out)

def complete(+db: U32, +name: String, +id: String, +target: Return.Target, +config: G.Config, +key: P.Credentials, +op: P.Operation) -> C.TaskIO(String):
  path = Return.location(target)
  do C.TaskIO<String>:
    +policy : String <- D.scalar(db, "SELECT sync_mode FROM repositories r JOIN checkouts c ON c.repository=r.name WHERE c.name=?", [name])
    +probe : Return.Probe <- Return.prepare(db, name, id, target, config, key, policy, is_release(op))
    result : G.Outcome <- Sync.run(~Return.Probe, ~(context => Return.probe(context)), probe,
      path, config, is_release(op), is_release(op) && String.eq(policy, "on-claim"))
    finish(probe, db, name, id, key, op, result)

def committed(db: U32, name: String, id: String, target: Return.Target, config: G.Config, key: P.Credentials, job: Job) -> C.TaskIO(String):
  match job:
    case Heartbeat{}:
      L.output(db, name, False{})
    case Release{}:
      complete(db, name, id, target, config, key, P.Release{})
    case RetryRelease{}:
      complete(db, name, id, target, config, key, P.Release{})
    case _:
      complete(db, name, id, target, config, key, P.Claim{})

type Attempt is Data:
  NextCandidate{}
  Completed{json: String}

def bind_job(db: U32, name: String, key: P.Credentials, job: Job, id: String) -> C.TaskIO(String):
  match job:
    case Book{+fresh, _, repo}:
      do C.TaskIO<String>:
        B.save(db, name, repo, fresh, key)
        return fresh
    case _:
      C.TaskIO.pure(String, id)

def persist(+db: U32, +name: String, target: Return.Target, config: G.Config, +key: P.Credentials,
            +job: Job, id: String, now: Nat, skip_it: Bool, decision: P.Decision, problem: G.Check) -> C.TaskIO(Attempt):
  match skip_it decision:
    case True{} _:
      do C.TaskIO<Attempt>:
        D.exec(db, "ROLLBACK")
        return NextCandidate{}
    case False{} P.Rejected{P.NotReady{}}:
      C.abort(Attempt, 4, "{\"error\":{\"code\":\"not_ready\",\"message\":\"Checkout is not ready. Inspect status.\","
        ++ "\"details\":{\"reason\":\"" ++ G.code(problem) ++ "\"}}}")
    case False{} accepted:
      do C.TaskIO<Attempt>:
        L.apply(db, name, now, accepted, "", "")
        bound : String <- bind_job(db, name, key, job, id)
        D.exec(db, "COMMIT")
        json : String <- committed(db, name, bound, target, config, key, job)
        return Completed{json}

# Re-plan against the row in the write transaction. A delayed request
# cannot change direction or turn an ordinary return into recovery.
def command(job: Job) -> M.Command:
  match job:
    case Heartbeat{}:
      M.Resume{}
    case Release{}:
      M.LeaveRoom{}
    case _:
      M.Retry{}

def agrees(job: Job, plan: M.Plan) -> Bool:
  match job plan:
    case Heartbeat{} M.Refresh{}:
      True{}
    case Release{} M.Return{}:
      True{}
    case Resume{_} M.Recover{P.Claim{}}:
      True{}
    case RetryRelease{} M.Recover{P.Release{}}:
      True{}
    case _ _:
      False{}

def authorize(+db: U32, name: String, id: String, +key: P.Credentials, +job: Job, before: P.State) -> C.TaskIO(Unit):
  match id job:
    case "" Book{_, task, repo}:
      B.require_search(db, P.owner(key), repo, task)
    case "" _:
      C.TaskIO.pure(Unit, Unit{})
    case saved _:
      do C.TaskIO<Unit>:
        caller : M.SessionKey <- B.caller(db, P.owner(key))
        s : M.Snapshot <- B.snapshot(db, name, saved, key, before)
        C.require(agrees(job, M.plan(caller, s, command(job))), 3, "operation_changed", "Session operation changed. Inspect status.")

def start(+db: U32, +name: String, +target: Return.Target, +config: G.Config, +key: P.Credentials,
          +job: Job, +id: String, +auto: Bool, initial: P.Decision) -> C.TaskIO(Attempt):
  match initial:
    case P.Rejected{reason}:
      L.reject(Attempt, reason)
    case P.Applied{_, _}:
      do C.TaskIO<Attempt>:
        +problem : G.Check <- preflight(job, Return.location(target), config)
        ready : Bool = G.ok(problem)
        D.exec(db, "BEGIN IMMEDIATE")
        +before : P.State <- L.read(db, name)
        authorize(db, name, id, key, job, before)
        +at : Nat <- D.now(db)
        +decision : P.Decision = decide(job, before, key, at, ready)
        persist(db, name, target, config, key, job, id, at, auto && P.skip(decision), decision, problem)

def settings(checkout: R.Checkout) -> G.Config:
  R.Checkout{_, _, config} = checkout
  config

def returning(job: Job) -> Bool:
  match job:
    case Release{}:
      True{}
    case RetryRelease{}:
      True{}
    case _:
      False{}

def locked(+db: U32, +name: String, +target: Return.Target, +key: P.Credentials, +job: Job, +auto: Bool) -> C.TaskIO(Attempt):
  do C.TaskIO<Attempt>:
    Return.acquired(target, returning(job))
    # Policy may have changed between candidate selection and the marker lock.
    fresh : R.Checkout <- R.checkout(db, name, "")
    config : G.Config = settings(fresh)
    before : P.State <- L.read(db, name)
    +d : P.Decision = decide(job, before, key, 0n, True{})
    Bool.pick(C.TaskIO(Attempt), auto && P.skip(d), C.TaskIO.pure(Attempt, NextCandidate{}), start(db, name, target, config, key, job, "", auto, d))

def unavailable(auto: Bool, reason: G.Reason) -> C.TaskIO(Attempt):
  match auto reason:
    case True{} _:
      C.TaskIO.pure(Attempt, NextCandidate{})
    case False{} G.Busy{}:
      C.fail(Attempt, 3, "busy", "Another operation is using this checkout.")
    case False{} _:
      C.fail(Attempt, 4, "unavailable", "Checkout or pool binding is missing or changed.")

def booking(job: Job) -> Bool:
  match job:
    case Book{_, _, _}:
      True{}
    case _:
      False{}

def with_gate(+db: U32, +name: String, +target: Return.Target,
              key: P.Credentials, +job: Job, auto: Bool, gate: R.Gate) -> C.TaskIO(Attempt):
  match gate:
    case R.Refused{reason}:
      Recovery.guard(Attempt, db, name, Return.location(target), booking(job), unavailable(auto, reason))
    case R.Opened{+handle}:
      C.finally(Attempt, Recovery.guard(Attempt, db, name, Return.location(target), booking(job), locked(db, name, target, key, job, auto)),
        C.finally(Unit, D.exec(handle, "ROLLBACK"), D.close(handle)))

def candidate(+db: U32, checkout: R.Checkout, key: P.Credentials, +job: Job, auto: Bool) -> C.TaskIO(Attempt):
  R.Checkout{+name, +path, _} = checkout
  do C.TaskIO<Attempt>:
    id : String <- R.pool_id(db)
    target : Return.Target <- Return.capture(path, returning(job))
    gate : R.Gate <- R.gate(path, id, name, True{})
    with_gate(db, name, target, key, job, auto, gate)

def resolve(attempt: Attempt, next: Unit -> C.TaskIO(String)) -> C.TaskIO(String):
  match attempt:
    case NextCandidate{}:
      next(Unit{})
    case Completed{json}:
      C.TaskIO.pure(String, json)

def exhausted() -> C.TaskIO(String):
  C.fail(String, 3, "no_checkout", "No new reservation was made. Inspect git inn status --details and wait for a ready checkout.")

def search(xs: +List<String>, +db: U32, +key: P.Credentials, +job: Job) -> C.TaskIO(String):
  match xs:
    case Nil{}:
      exhausted()
    case Con{name, rest}:
      do C.TaskIO<String>:
        checkout : R.Checkout <- R.checkout(db, name, "")
        out : Attempt <- candidate(db, checkout, key, job, True{})
        resolve(out, _ => search(rest, db, key, job))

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
        out : Attempt <- candidate(db, checkout, key, job, False{})
        resolve(out, _ => exhausted())
