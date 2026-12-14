import Base
import ../src/domain/pool.bend as P
import ../src/domain/session.bend as S

def key() -> S.SessionKey:
  S.SessionKey{"/pool", "session-a"}

def binding() -> S.Binding:
  S.Binding{key(), "repo", "one", "r1", P.Credentials{"owner", "private"}}

def room(repo: String, name: String, id: String, owner: String, token: String, phase: P.Phase) -> S.Snapshot:
  S.Snapshot{binding(), repo, name, P.Held{P.Lease{id, P.Credentials{owner, token}, "task", 1n}, phase, 2n}}

def live(phase: P.Phase) -> S.Snapshot:
  room("repo", "one", "r1", "owner", "private", phase)

def booking(first: S.Booking, again: S.Booking, task: S.Booking, repo: S.Booking) -> Bool:
  match first again task repo:
    case S.Search{} S.Reuse{} S.Conflict{} S.Conflict{}:
      True{}
    case _ _ _ _:
      False{}

def claimed(resume: S.Plan, leave: S.Plan, retry: S.Plan) -> Bool:
  match resume leave retry:
    case S.Refresh{} S.Return{} S.NothingPending{}:
      True{}
    case _ _ _:
      False{}

def active() -> Bool:
  +s = live(P.Claimed{})
  booking(S.book(key(), None{}, "repo", "task"), S.book(key(), Some{s}, "repo", "task"),
          S.book(key(), Some{s}, "repo", "other"), S.book(key(), Some{s}, "other", "task"))
    && claimed(S.plan(key(), s, S.Resume{}), S.plan(key(), s, S.LeaveRoom{}), S.plan(key(), s, S.Retry{}))

def stopped(op: P.Operation, book: S.Booking, resume: S.Plan, leave: S.Plan, retry: S.Plan) -> Bool:
  match op book resume leave retry:
    case P.Claim{} S.Interrupted{P.Claim{}} S.NeedsRetry{P.Claim{}} S.NeedsRetry{P.Claim{}} S.Recover{P.Claim{}}:
      True{}
    case P.Release{} S.Interrupted{P.Release{}} S.NeedsRetry{P.Release{}} S.NeedsRetry{P.Release{}} S.Recover{P.Release{}}:
      True{}
    case _ _ _ _ _:
      False{}

def interrupted(+s: S.Snapshot, op: P.Operation) -> Bool:
  stopped(op, S.book(key(), Some{s}, "repo", "task"), S.plan(key(), s, S.Resume{}),
          S.plan(key(), s, S.LeaveRoom{}), S.plan(key(), s, S.Retry{}))

def rejected(book: S.Booking, command: S.Plan, saved: Maybe<S.Binding>) -> Bool:
  match book command saved:
    case S.Stale{} S.Denied{} Some{_}:
      True{}
    case _ _ _:
      False{}

def stale(+caller: S.SessionKey, +s: S.Snapshot) -> Bool:
  rejected(S.book(caller, Some{s}, "repo", "task"), S.plan(caller, s, S.LeaveRoom{}),
           S.after(caller, s, P.Release{}, P.Success{}))

def mismatches(+phase: P.Phase) -> Bool:
  stale(S.SessionKey{"/other", "session-a"}, live(phase))
    && stale(S.SessionKey{"/pool", "session-b"}, live(phase))
    && stale(key(), room("other", "one", "r1", "owner", "private", phase))
    && stale(key(), room("repo", "two", "r1", "owner", "private", phase))
    && stale(key(), room("repo", "one", "r2", "owner", "private", phase))
    && stale(key(), room("repo", "one", "r1", "other", "private", phase))
    && stale(key(), room("repo", "one", "r1", "owner", "other", phase))
    && stale(key(), S.Snapshot{binding(), "repo", "one", P.Free{}})

def returned(claim: Maybe<S.Binding>, failed: Maybe<S.Binding>, blocked: Maybe<S.Binding>, done: Maybe<S.Binding>) -> Bool:
  match claim failed blocked done:
    case Some{_} Some{_} Some{_} None{}:
      True{}
    case _ _ _ _:
      False{}

def check(name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.die(Unit, 1, "FAIL " ++ name)

def main() -> IO(Unit):
  +claim = live(P.Pending{P.Claim{}})
  +release = live(P.Pending{P.Release{}})
  +blocked = live(P.Blocked{P.Release{}})
  do IO<Unit>:
    check("session booking and claimed commands", active())
    check("pending and blocked claims", interrupted(claim, P.Claim{}) && interrupted(live(P.Blocked{P.Claim{}}), P.Claim{}))
    check("pending and blocked returns", interrupted(release, P.Release{}) && interrupted(blocked, P.Release{}))
    check("session and lease mismatches", mismatches(P.Claimed{}) && mismatches(P.Pending{P.Release{}}))
    check("clear only on return", returned(
      S.after(key(), claim, P.Claim{}, P.Success{}), S.after(key(), release, P.Release{}, P.Failure{}),
      S.after(key(), blocked, P.Release{}, P.Success{}), S.after(key(), release, P.Release{}, P.Success{})))
