import Base
# bend-kit-property 0.4.0.4
import 0xb5b63869b88da43e04bd5b1218a934c8/property.bend as Prop
import 0xb5b63869b88da43e04bd5b1218a934c8/generate.bend as Gen
import 0xb5b63869b88da43e04bd5b1218a934c8/shrink.bend as Shrink

import ../src/domain/pool.bend as P
import ../src/domain/session.bend as S

# The original id survives independently of the model's lease and binding.
type Room is Data:
  Empty{}
  Live{id: String, saved: S.Binding, state: P.State}
  Broken{}

def key() -> S.SessionKey:
  S.SessionKey{"pool", "alice"}

def credentials(+id: String) -> P.Credentials:
  P.Credentials{"alice", "ticket-" ++ id}

def snapshot(saved: S.Binding, state: P.State) -> S.Snapshot:
  S.Snapshot{saved, "repo", "room", state}

def intact(+id: String, saved: S.Binding, state: P.State) -> Bool:
  S.Binding{S.SessionKey{root, name}, repo, room, bound, P.Credentials{owner, token}} = saved
  match state:
    case P.Free{}:
      False{}
    case P.Held{P.Lease{live, P.Credentials{who, secret}, task, _}, _, _}:
      String.eq(root, "pool") && String.eq(name, "alice") && String.eq(repo, "repo")
        && String.eq(room, "room") && String.eq(bound, id) && String.eq(live, id)
        && String.eq(owner, "alice") && String.eq(who, "alice") && String.eq(task, "task")
        && String.eq(token, "ticket-" ++ id) && String.eq(secret, "ticket-" ++ id)

def opened(+id: String, booking: S.Booking, decision: P.Decision) -> Room:
  match booking decision:
    case S.Search{} P.Applied{P.Held{lease, P.Pending{P.Claim{}}, at}, P.ClaimStarted{}}:
      Live{id, S.Binding{key(), "repo", "room", id, credentials(id)}, P.Held{lease, P.Pending{P.Claim{}}, at}}
    case _ _:
      Broken{}

def duplicate(room: Room, phase: P.Phase, booking: S.Booking, claim: P.Decision) -> Room:
  match phase booking claim:
    case P.Claimed{} S.Reuse{} P.Rejected{P.Reserved{}}:
      room
    case P.Pending{P.Claim{}} S.Interrupted{P.Claim{}} P.Rejected{P.Reserved{}}:
      room
    case P.Blocked{P.Claim{}} S.Interrupted{P.Claim{}} P.Rejected{P.Reserved{}}:
      room
    case P.Pending{P.Release{}} S.Interrupted{P.Release{}} P.Rejected{P.Reserved{}}:
      room
    case P.Blocked{P.Release{}} S.Interrupted{P.Release{}} P.Rejected{P.Reserved{}}:
      room
    case _ _ _:
      Broken{}

def conflict(room: Room, task: S.Booking, repo: S.Booking) -> Room:
  match task repo:
    case S.Conflict{} S.Conflict{}:
      room
    case _ _:
      Broken{}

def foreign(room: Room, plan: S.Plan, action: P.Decision) -> Room:
  match plan action:
    case S.Denied{} P.Rejected{P.NotOwner{}}:
      room
    case _ _:
      Broken{}

def stale(id: String, state: P.State, plan: S.Plan, binding: Maybe<S.Binding>) -> Room:
  match plan binding:
    case S.Denied{} Some{saved}:
      Live{id, saved, state}
    case _ _:
      Broken{}

def pending(id: String, saved: S.Binding, op: P.Operation, decision: P.Decision) -> Room:
  match op decision:
    case P.Claim{} P.Applied{P.Held{lease, P.Pending{P.Claim{}}, at}, P.ClaimResumed{}}:
      Live{id, saved, P.Held{lease, P.Pending{P.Claim{}}, at}}
    case P.Release{} P.Applied{P.Held{lease, P.Pending{P.Release{}}, at}, P.ReleaseStarted{}}:
      Live{id, saved, P.Held{lease, P.Pending{P.Release{}}, at}}
    case _ _:
      Broken{}

def command(+id: String, saved: S.Binding, +state: P.State, phase: P.Phase, request: S.Command, plan: S.Plan, at: Nat) -> Room:
  match phase request plan:
    case P.Claimed{} S.LeaveRoom{} S.Return{}:
      pending(id, saved, P.Release{}, P.act(state, credentials(id), P.BeginRelease{}, at))
    case P.Claimed{} S.Retry{} S.NothingPending{}:
      Live{id, saved, state}
    case P.Pending{P.Claim{}} S.Retry{} S.Recover{P.Claim{}}:
      pending(id, saved, P.Claim{}, P.act(state, credentials(id), P.Resume{"task", True{}}, at))
    case P.Blocked{P.Claim{}} S.Retry{} S.Recover{P.Claim{}}:
      pending(id, saved, P.Claim{}, P.act(state, credentials(id), P.Resume{"task", True{}}, at))
    case P.Pending{P.Release{}} S.Retry{} S.Recover{P.Release{}}:
      pending(id, saved, P.Release{}, P.act(state, credentials(id), P.BeginRelease{}, at))
    case P.Blocked{P.Release{}} S.Retry{} S.Recover{P.Release{}}:
      pending(id, saved, P.Release{}, P.act(state, credentials(id), P.BeginRelease{}, at))
    case P.Pending{_} S.LeaveRoom{} S.NeedsRetry{_}:
      Live{id, saved, state}
    case P.Blocked{_} S.LeaveRoom{} S.NeedsRetry{_}:
      Live{id, saved, state}
    case _ _ _:
      Broken{}

def completed(id: String, op: P.Operation, result: P.ResultOfSync, decision: P.Decision, binding: Maybe<S.Binding>) -> Room:
  match op result decision binding:
    case P.Release{} P.Success{} P.Applied{P.Free{}, P.Released{}} None{}:
      Empty{}
    case P.Claim{} P.Success{} P.Applied{P.Held{lease, P.Claimed{}, at}, P.ClaimFinished{}} Some{saved}:
      Live{id, saved, P.Held{lease, P.Claimed{}, at}}
    case P.Claim{} P.Failure{} P.Applied{P.Held{lease, P.Blocked{P.Claim{}}, at}, P.Failed{P.Claim{}}} Some{saved}:
      Live{id, saved, P.Held{lease, P.Blocked{P.Claim{}}, at}}
    case P.Release{} P.Failure{} P.Applied{P.Held{lease, P.Blocked{P.Release{}}, at}, P.Failed{P.Release{}}} Some{saved}:
      Live{id, saved, P.Held{lease, P.Blocked{P.Release{}}, at}}
    case _ _ _ _:
      Broken{}

# A late return result on a claimed or blocked room cannot release it.
def late(id: String, state: P.State, decision: P.Decision, binding: Maybe<S.Binding>) -> Room:
  match decision binding:
    case P.Rejected{P.UnexpectedResult{}} Some{saved}:
      Live{id, saved, state}
    case _ _:
      Broken{}

def complete(+id: String, saved: S.Binding, +state: P.State, phase: P.Phase, +result: P.ResultOfSync, at: Nat) -> Room:
  match phase:
    case P.Pending{+op}:
      completed(id, op, result, P.act(state, credentials(id), P.Finish{op, result}, at),
        S.after(key(), snapshot(saved, state), op, result))
    case _:
      late(id, state, P.act(state, credentials(id), P.Finish{P.Release{}, result}, at),
        S.after(key(), snapshot(saved, state), P.Release{}, result))

def step(+id: String, +saved: S.Binding, +state: P.State, +phase: P.Phase, action: String, +at: Nat) -> Room:
  match action:
    case "book":
      duplicate(Live{id, saved, state}, phase, S.book(key(), Some{snapshot(saved, state)}, "repo", "task"),
        P.claim(state, P.Lease{"other", credentials("other"), "task", at}, True{}))
    case "conflict":
      +s = snapshot(saved, state)
      conflict(Live{id, saved, state}, S.book(key(), Some{s}, "repo", "other"), S.book(key(), Some{s}, "other", "task"))
    case "foreign":
      foreign(Live{id, saved, state}, S.plan(S.SessionKey{"pool", "bob"}, snapshot(saved, state), S.LeaveRoom{}),
        P.act(state, P.Credentials{"bob", "ticket-" ++ id}, P.BeginRelease{}, at))
    case "stale":
      +old = snapshot(saved, P.Held{P.Lease{"old", credentials(id), "task", at}, phase, at})
      stale(id, state, S.plan(key(), old, S.Retry{}), S.after(key(), old, P.Release{}, P.Success{}))
    case "leave":
      command(id, saved, state, phase, S.LeaveRoom{}, S.plan(key(), snapshot(saved, state), S.LeaveRoom{}), at)
    case "retry":
      command(id, saved, state, phase, S.Retry{}, S.plan(key(), snapshot(saved, state), S.Retry{}), at)
    case "finish":
      complete(id, saved, state, phase, P.Success{}, at)
    case "fail":
      complete(id, saved, state, phase, P.Failure{}, at)
    case _:
      Broken{}

def history(xs: +List<String>, room: Room, +at: Nat) -> Bool:
  match xs room:
    case Nil{} Empty{}:
      True{}
    case Nil{} Live{id, saved, state}:
      intact(id, saved, state)
    case "book" <> rest Empty{}:
      +id = Nat.show(at)
      history(rest, opened(id, S.book(key(), None{}, "repo", "task"),
        P.claim(P.Free{}, P.Lease{id, credentials(id), "task", at}, True{})), 1n+at)
    case _ <> rest Empty{}:
      history(rest, Empty{}, 1n+at)
    case action <> rest Live{+id, +saved, P.Held{lease, +phase, updated}}:
      +state : P.State = P.Held{lease, phase, updated}
      intact(id, saved, state) && history(rest, step(id, saved, state, phase, action, at), 1n+at)
    case _ _:
      False{}

# Weight successful completion three times to reach more return cycles.
def operation(n: U32) -> String:
  match n:
    case 0: "book"
    case 1: "leave"
    case 2: "retry"
    case 3: "fail"
    case 4: "conflict"
    case 5: "foreign"
    case 6: "stale"
    case _: "finish"

def copy(+xs: +List<String>) -> +List<String> & +List<String>:
  (xs, xs)

def test(+xs: +List<String>) -> +List<String> & Bool:
  (xs, history(xs, Empty{}, 1n))

def report(seed: U32, result: Maybe<&1, Prop.Failure<List<&2, String>>>) -> IO(Unit):
  match result:
    case None{}:
      IO.print("PASS seed=" ++ U32.show(seed))
    case Some{Prop.Failure{s, trial, +xs}}:
      IO.die(Unit, 1, "FAIL seed=" ++ U32.show(s) ++ " trial=" ++ Nat.show(trial)
        ++ " reduced=" ++ String.join(xs, " ") ++ "\nmake replay-properties STEPS='" ++ String.join(xs, " ") ++ "'")

# Delete chunks without rewriting the remaining operations.
def run(+seed: U32) -> IO(Unit):
  report(seed, Prop.check(~List<&2, String>,
    ~(r => Gen.list.of(~String, ~(g => Gen.map(~U32, ~String, ~operation, ~(s => Gen.u32.range(0, 10, s)), g)), 32n, r)),
    ~(xs => copy(xs)), ~(xs => Shrink.list(~String, ~(_ => []), xs)), ~(xs => test(xs)), seed, 64n))

def known(action: String) -> Bool:
  match action:
    case "book": True{}
    case "leave": True{}
    case "retry": True{}
    case "fail": True{}
    case "conflict": True{}
    case "foreign": True{}
    case "stale": True{}
    case "finish": True{}
    case _: False{}

def replay(valid: Bool, ok: Bool) -> IO(Unit):
  match valid ok:
    case False{} _:
      IO.die(Unit, 2, "Expected space-separated operations in STEPS")
    case True{} False{}:
      IO.die(Unit, 1, "FAIL replay")
    case True{} True{}:
      IO.print("PASS replay")

def dispatch(args: List<String>) -> IO(Unit):
  match args:
    case Nil{}:
      do IO<Unit>:
        run(42)
        run(731)
        run(2026)
    case steps <> Nil{}:
      +xs = String.split(steps, ' ')
      replay(List.all(~&2, ~String, ~known, xs), history(xs, Empty{}, 1n))
    case _:
      IO.die(Unit, 2, "Expected a single quoted sequence")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    dispatch(List.drop(&1, String, args, 1n))
