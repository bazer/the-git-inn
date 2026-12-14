import Base
import ../src/application/common.bend as C

# Authoritative command errors survive a second failure during cleanup.
def verify(a: Result<&1, &1, C.Problem, Unit>, b: Result<&1, &1, C.Problem, Unit>) -> IO(Unit):
  match a b:
    case Fail{C.Diagnostic{4, "first"}} Fail{C.Diagnostic{1, "cleanup"}}:
      IO.print("PASS cleanup preserves the original error and reports standalone failures")
    case _ _:
      IO.die(Unit, 1, "Incorrect cleanup result")

def main() -> IO(Unit):
  do IO<Unit>:
    a : Result<&1, &1, C.Problem, Unit> <- C.finally(Unit, C.abort(Unit, 4, "first"), C.abort(Unit, 1, "cleanup"))
    b : Result<&1, &1, C.Problem, Unit> <- C.finally(Unit, C.TaskIO.pure(Unit, Unit{}), C.abort(Unit, 1, "cleanup"))
    verify(a, b)
