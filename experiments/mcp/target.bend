import Base
import ../../src/application/common.bend as C
import ../../src/application/room.bend as Room
import ../../src/git/local.bend as Git
import ../../src/storage/db.bend as D
import ../../src/storage/sessions.bend as B

def check(ok: Bool) -> C.TaskIO(Unit):
  C.require(ok, 4, "target_changed", "Expected a stable topic checkout.")

def revision(+path: String, branch: String) -> C.TaskIO(String):
  +ref = "refs/heads/" ++ branch
  do C.TaskIO<String>:
    root : Git.Output <- Git.git(path, ["rev-parse", "--show-toplevel"])
    check(String.eq(Git.text(root), path ++ "\n"))
    # Only the exact branch can supply a target. Revision shorthand can
    # resolve refs/tags/refs/heads/... when the actual branch is absent.
    +tip : Git.Output <- Git.git(path, ["show-ref", "--verify", "--hash", ref])
    check(Git.ok(tip))
    +id : String = Git.line(tip)
    kind : Git.Output <- Git.git(path, ["cat-file", "-t", id])
    check(String.eq(Git.text(kind), "commit\n"))
    current : Git.Output <- Git.git(path, ["symbolic-ref", "-q", "--no-recurse", "HEAD"])
    check(String.eq(Git.text(current), ref ++ "\n"))
    return id

# Room.run leaves a verified read snapshot open. Preserve the private
# binding across both Git observations, even on a same-path rebooking.
def inspect(+db: U32, +session: String, repo: String, +room: String, binding: B.Binding) -> C.TaskIO(String):
  match binding:
    case B.Missing{}:
      B.stale(String)
    case B.Bound{+name, _, +id, +key, _}:
      do C.TaskIO<String>:
        +path : String <- D.scalar(db, "SELECT json_extract(?, '$.path')", [room])
        +branch : String <- D.scalar(db, "SELECT coalesce(nullif(json_extract(?1,'$.branch'),json_extract(?1,'$.base')),'')", [room])
        check(Bool.not(String.is_empty(branch)))
        +head : String <- revision(path, branch)
        D.exec(db, "COMMIT")
        fresh : String <- Room.run(db, session, repo)
        B.verify(db, name, id, key)
        check(String.eq(room, fresh))
        again : String <- revision(path, branch)
        check(String.eq(head, again))
        D.exec(db, "COMMIT")
        D.exec(db, "BEGIN")
        B.verify(db, name, id, key)
        Room.validate(db, session, name)
        D.scalar(db, "SELECT json_set(?, '$.head', ?)", [room, head])

def run(+db: U32, +session: String, +repo: String) -> C.TaskIO(String):
  do C.TaskIO<String>:
    room : String <- Room.run(db, session, repo)
    binding : B.Binding <- B.lookup(db, session)
    inspect(db, session, repo, room, binding)
