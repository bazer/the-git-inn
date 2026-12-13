import Base
import ../src/domain/pool.bend as P

def key() -> P.Credentials:
  P.Credentials{"émile", "token-1"}

def lease() -> P.Lease:
  P.Lease{"r1", key(), "Review café menu", 10n}

def held(phase: P.Phase) -> P.State:
  P.Held{lease(), phase, 10n}

def check(name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.die(Unit, 1, "FAIL " ++ name)

def rejected_invalid(d: P.Decision) -> Bool:
  match d:
    case P.Rejected{P.InvalidLease{}}:
      True{}
    case _:
      False{}

def invalid(l: P.Lease) -> Bool:
  rejected_invalid(P.claim(P.Free{}, l, True{}))

def inputs() -> Bool:
  invalid(P.Lease{"", key(), "task", 0n})
    && invalid(P.Lease{"id", P.Credentials{"  ", "token"}, "task", 0n})
    && invalid(P.Lease{"id", P.Credentials{"owner", ""}, "task", 0n})
    && invalid(P.Lease{"id", key(), "  ", 0n})

def is_denied(d: P.Decision) -> Bool:
  match d:
    case P.Rejected{P.NotOwner{}}:
      True{}
    case _:
      False{}

def ownership() -> Bool:
  +s = held(P.Claimed{})
  is_denied(P.act(s, P.Credentials{"Émile", "token-1"}, P.BeginRelease{}, 11n))
    && is_denied(P.act(s, P.Credentials{"émile", "token-2"}, P.Heartbeat{}, 11n))
    && is_denied(P.act(P.Free{}, key(), P.Heartbeat{}, 11n))

def is_reserved(d: P.Decision) -> Bool:
  match d:
    case P.Rejected{P.Reserved{}}:
      True{}
    case _:
      False{}

def refreshed_blocked(d: P.Decision) -> Bool:
  match d:
    case P.Applied{P.Held{_, P.Blocked{P.Claim{}}, at}, P.HeartbeatRecorded{}}:
      Nat.is_eq(at, 80n)
    case _:
      False{}

def heartbeat() -> Bool:
  +s = held(P.Blocked{P.Claim{}})
  +beat = P.act(s, key(), P.Heartbeat{}, 80n)
  Bool.not(P.stale(s, 70n, 60n)) && P.stale(s, 71n, 60n)
    && refreshed_blocked(beat) && Bool.not(P.stale(P.next(s, beat), 81n, 60n))
    && is_reserved(P.claim(s, P.Lease{"r2", P.Credentials{"new", "t"}, "other", 80n}, True{}))

def cannot_resume(d: P.Decision) -> Bool:
  match d:
    case P.Rejected{P.CannotResume{}}:
      True{}
    case _:
      False{}

def retry_guards() -> Bool:
  +retry = {P.Resume{"Review café menu", True{}} : P.Action}
  cannot_resume(P.act(held(P.Claimed{}), key(), retry, 11n))
    && cannot_resume(P.act(held(P.Pending{P.Release{}}), key(), retry, 11n))
    && cannot_resume(P.act(held(P.Blocked{P.Release{}}), key(), retry, 11n))
    && cannot_resume(P.act(held(P.Blocked{P.Claim{}}), key(), P.Resume{"other", True{}}, 11n))

def not_ready(d: P.Decision) -> Bool:
  match d:
    case P.Rejected{P.NotReady{}}:
      True{}
    case _:
      False{}

def readiness() -> Bool:
  not_ready(P.claim(P.Free{}, lease(), False{}))
    && not_ready(P.act(held(P.Pending{P.Claim{}}), key(), P.Resume{"Review café menu", False{}}, 11n))

def unexpected(d: P.Decision) -> Bool:
  match d:
    case P.Rejected{P.UnexpectedResult{}}:
      True{}
    case _:
      False{}

def late_results() -> Bool:
  +failed = {P.Finish{P.Claim{}, P.Failure{}} : P.Action}
  +released = {P.Finish{P.Release{}, P.Success{}} : P.Action}
  unexpected(P.act(held(P.Claimed{}), key(), failed, 12n))
    && unexpected(P.act(held(P.Pending{P.Claim{}}), key(), released, 12n))
    && unexpected(P.act(held(P.Pending{P.Release{}}), key(), failed, 12n))
    && unexpected(P.act(held(P.Blocked{P.Release{}}), key(), released, 12n))

def release_result(failed: P.Decision, done: P.Decision, fresh: P.Decision) -> Bool:
  match failed done fresh:
    case P.Applied{P.Held{_, P.Blocked{P.Release{}}, _}, P.Failed{P.Release{}}}
         P.Applied{P.Free{}, P.Released{}}
         P.Applied{current, P.ClaimStarted{}}:
      is_denied(P.act(current, key(), P.BeginRelease{}, 16n))
    case _ _ _:
      False{}

def release_recovery() -> Bool:
  +s = held(P.Claimed{})
  +pending = P.next(s, P.act(s, key(), P.BeginRelease{}, 11n))
  +failed = P.act(pending, key(), P.Finish{P.Release{}, P.Failure{}}, 12n)
  +blocked = P.next(pending, failed)
  +retry = P.next(blocked, P.act(blocked, key(), P.BeginRelease{}, 13n))
  +done = P.act(retry, key(), P.Finish{P.Release{}, P.Success{}}, 14n)
  free = P.next(retry, done)
  other = {P.Lease{"r2", P.Credentials{"émile", "token-2"}, "Review café menu", 15n} : P.Lease}
  release_result(failed, done, P.claim(free, other, True{}))

def claim_result(failed: P.Decision, retry: P.Decision, done: P.Decision) -> Bool:
  match failed retry done:
    case P.Applied{P.Held{_, P.Blocked{P.Claim{}}, _}, P.Failed{P.Claim{}}}
         P.Applied{_, P.ClaimResumed{}}
         P.Applied{P.Held{P.Lease{id, creds, task, started}, P.Claimed{}, _}, P.ClaimFinished{}}:
      String.eq(id, "r1") && P.matches(creds, key()) && String.eq(task, "Review café menu") && Nat.is_eq(started, 10n)
    case _ _ _:
      False{}

def claim_recovery(chosen: P.Selection) -> Bool:
  match chosen:
    case P.Selected{name, +s, P.ClaimStarted{}}:
      +failed = P.act(s, key(), P.Finish{P.Claim{}, P.Failure{}}, 11n)
      +blocked = P.next(s, failed)
      +retry = P.act(blocked, key(), P.Resume{"Review café menu", True{}}, 12n)
      resumed = P.next(blocked, retry)
      done = P.act(resumed, key(), P.Finish{P.Claim{}, P.Success{}}, 13n)
      String.eq(name, "c3") && claim_result(failed, retry, done)
    case _:
      False{}

def exhausted(result: P.Selection) -> Bool:
  match result:
    case P.NoCheckout{}:
      True{}
    case _:
      False{}

def main() -> IO(Unit):
  +busy = {P.Candidate{"c1", held(P.Claimed{}), True{}} : P.Candidate}
  +dirty = {P.Candidate{"c2", P.Free{}, False{}} : P.Candidate}
  selected = P.auto([busy, dirty, P.Candidate{"c3", P.Free{}, True{}},
                     P.Candidate{"c4", P.Free{}, True{}}], lease())
  do IO<Unit>:
    check("required fields", inputs())
    check("owner and token", ownership())
    check("heartbeat and stale threshold", heartbeat())
    check("resume guards", retry_guards())
    check("unready checkout", readiness())
    check("late and mismatched completions", late_results())
    check("auto with no eligible checkout", exhausted(P.auto([busy, dirty], lease())))
    check("auto selection, failed claim and recovery", claim_recovery(selected))
    check("failed release, retry and token rotation", release_recovery())
