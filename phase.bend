import Base
import ./pool.bend as P

def decode(state: String, op: String) -> Maybe<P.Phase>:
  match state op:
    case "claiming" "claim":
      Some{P.Pending{P.Claim{}}}
    case "claimed" "":
      Some{P.Claimed{}}
    case "releasing" "release":
      Some{P.Pending{P.Release{}}}
    case "blocked" "release":
      Some{P.Blocked{P.Release{}}}
    case "blocked" "claim":
      Some{P.Blocked{P.Claim{}}}
    case _ _:
      None{}

def state_name(phase: P.Phase) -> String:
  match phase:
    case P.Pending{P.Claim{}}:
      "claiming"
    case P.Pending{P.Release{}}:
      "releasing"
    case P.Claimed{}:
      "claimed"
    case P.Blocked{_}:
      "blocked"

def operation(phase: P.Phase) -> String:
  match phase:
    case P.Pending{P.Claim{}}:
      "claim"
    case P.Blocked{P.Claim{}}:
      "claim"
    case P.Claimed{}:
      ""
    case _:
      "release"
