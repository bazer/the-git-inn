import Base
import ../application/common.bend as C

# The source launcher supplies this value. Native builds replace this module
# in a private copy of the runtime before compilation.
def identity() -> C.TaskIO(String):
  C.env("GIT_INN_BUILD")
