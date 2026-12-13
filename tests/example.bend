import Base
import ../src/domain/pool.bend as P

# A local simulation. There is deliberately no Git or database access.
def describe(decision: P.Decision) -> String:
  match decision:
    case P.Rejected{_}:
      "rejected"
    case P.Applied{P.Free{}, _}:
      "free"
    case P.Applied{P.Held{_, P.Pending{P.Claim{}}, _}, _}:
      "claiming"
    case P.Applied{P.Held{_, P.Pending{P.Release{}}, _}, _}:
      "releasing"
    case P.Applied{P.Held{_, P.Claimed{}, _}, _}:
      "claimed"
    case P.Applied{P.Held{_, P.Blocked{P.Claim{}}, _}, _}:
      "blocked (claim)"
    case P.Applied{P.Held{_, P.Blocked{P.Release{}}, _}, _}:
      "blocked (release)"

def show(selection: P.Selection, +key: P.Credentials) -> IO(Unit):
  match selection:
    case P.Selected{name, +pending, _}:
      +failure = P.act(pending, key, P.Finish{P.Claim{}, P.Failure{}}, 11n)
      +blocked = P.next(pending, failure)
      +retry = P.act(blocked, key, P.Resume{"Demo", True{}}, 12n)
      +resumed = P.next(blocked, retry)
      +success = P.act(resumed, key, P.Finish{P.Claim{}, P.Success{}}, 13n)
      +claimed = P.next(resumed, success)
      +release = P.act(claimed, key, P.BeginRelease{}, 14n)
      releasing = P.next(claimed, release)
      done = P.act(releasing, key, P.Finish{P.Release{}, P.Success{}}, 15n)
      do IO<Unit>:
        IO.print("claim auto      " ++ name)
        IO.print("fetch failed    " ++ describe(failure))
        IO.print("retry claim     " ++ describe(retry))
        IO.print("sync succeeded  " ++ describe(success))
        IO.print("begin release   " ++ describe(release))
        IO.print("sync succeeded  " ++ describe(done))
    case _:
      IO.die(Unit, 1, "No checkout selected")

def main() -> IO(Unit):
  +key = {P.Credentials{"demo", "demo-token"} : P.Credentials}
  lease = {P.Lease{"r1", key, "Demo", 10n} : P.Lease}
  show(P.auto([P.Candidate{"c1", P.Free{}, False{}},
               P.Candidate{"c2", P.Free{}, True{}},
               P.Candidate{"c3", P.Free{}, True{}}], lease), key)
