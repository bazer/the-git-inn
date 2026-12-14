import Base
import ../domain/readiness.bend as G
import ../application/common.bend as C
import ./local.bend as Git

# An empty remote means a local-only repo. Never put a URL in this value.
def base(config: G.Config) -> String:
  G.Config{branch, _, _} = config
  branch

def upstream(remote: String, branch: String) -> String:
  "refs/remotes/" ++ remote ++ "/" ++ branch

# Strip userinfo only within a URI authority. An @ in the path, query or
# fragment is part of the repository identity. SCP-style URLs stay opaque.
def authority(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      String.reverse(acc)
    case SCon{'@', more}:
      authority(more, "")
    case SCon{'/', more}:
      String.reverse(acc) ++ "/" ++ more
    case SCon{'?', more}:
      String.reverse(acc) ++ "?" ++ more
    case SCon{'#', more}:
      String.reverse(acc) ++ "#" ++ more
    case SCon{c, more}:
      authority(more, SCon{c, acc})

def normalize(+url: String, path: String, prefix: String) -> C.TaskIO(String):
  match prefix:
    case "":
      do C.TaskIO<String>:
        local : String = Bool.pick(String, String.starts_with(url, "/"), url, path ++ "/" ++ url)
        r : Git.Output <- Git.run("realpath", ["-m", "--", local])
        return Git.line(r)
    case +scheme:
      +start = scheme ++ "://"
      C.TaskIO.pure(String, Bool.pick(String, String.starts_with(url, start),
        start ++ authority(String.drop(url, String.length(start)), ""), url))

# Git treats a colon as an SCP separator only before the first slash.
# A URI has a scheme followed by ://. Both network forms stay independent
# of the checkout path, while local paths are resolved from that checkout.
def prefix(parts: +List<String>) -> String:
  match parts:
    case +first <> Con{_, _}:
      Bool.pick(String, String.contains(first, "/"), "", first)
    case _:
      ""

# Hash on stdin. Never expose a remote URL or Git diagnostic in the pool,
# command arguments, status, history or errors.
def digest(+url: String, path: String, valid: Bool) -> C.TaskIO(String):
  match valid:
    case False{}:
      C.TaskIO.pure(String, "")
    case True{}:
      do C.TaskIO<String>:
        +value : String <- normalize(url, path, prefix(String.split(url, ':')))
        hash : Git.Output <- Git.process("sha256sum", [], value, 15000)
        +hex : String = String.take(Git.line(hash), 64n)
        return Bool.pick(String, Bool.not(String.is_empty(value)) && Nat.is_eq(String.length(hex), 64n), hex, "")

def url_identity(path: String, +url: String) -> C.TaskIO(String):
  digest(url, path, Bool.not(String.is_empty(url) || String.contains(url, "\n") || String.contains(url, "\r")))

def read_identity(+reader: Git.Reader, remote: String) -> C.TaskIO(String):
  Git.Reader{path, _} = reader
  match remote:
    case "":
      C.TaskIO.pure(String, "")
    case name:
      do C.TaskIO<String>:
        r : Git.Output <- Git.read(reader, ["remote", "get-url", name])
        url_identity(path, Git.line(r))

def identity(path: String, remote: String) -> C.TaskIO(String):
  read_identity(Git.Reader{path, False{}}, remote)

def unknown(reason: G.Check) -> G.Tracking:
  G.Tracking{reason, "", "", "", ""}

def distance(ref: String, tip: String, fields: +List<String>) -> G.Tracking:
  match fields:
    case +ahead <> behind <> Nil{}:
      reason = Bool.pick(G.Check, String.eq(ahead, "0"), G.Eligible{}, G.Ineligible{G.BaseAhead{}})
      G.Tracking{reason, ref, tip, ahead, behind}
    case _:
      unknown(G.Ineligible{G.UpstreamInvalid{}})

def compare(reader: Git.Reader, local: String, +ref: String, +tip: String, valid: Bool) -> C.TaskIO(G.Tracking):
  match valid:
    case False{}:
      C.TaskIO.pure(G.Tracking, unknown(G.Ineligible{G.UpstreamInvalid{}}))
    case True{}:
      do C.TaskIO<G.Tracking>:
        counts : Git.Output <- Git.read(reader, ["rev-list", "--left-right", "--count", local ++ "..." ++ tip])
        return distance(ref, tip, String.split(Git.line(counts), '\t'))

# Check the actual mapping in addition to the configured remote and merge
# ref. Reject symbolic destinations before writing the tracking ref.
def tracking(+reader: Git.Reader, +branch: String, +name: String, +local: String) -> C.TaskIO(G.Tracking):
  do C.TaskIO<G.Tracking>:
    +source : String = "refs/heads/" ++ branch
    +ref : String = upstream(name, branch)
    remote : Git.Output <- Git.read(reader, ["config", "--get-all", "branch." ++ branch ++ ".remote"])
    merge : Git.Output <- Git.read(reader, ["config", "--get-all", "branch." ++ branch ++ ".merge"])
    mapped : Git.Output <- Git.read(reader, ["for-each-ref", "--format=%(refname)%09%(upstream)%09%(symref)", source])
    target : Git.Output <- Git.read(reader, ["for-each-ref", "--format=%(refname)%09%(objectname)%09%(symref)", ref])
    revision : Git.Output <- Git.read(reader, ["rev-parse", "--verify", ref ++ "^{commit}"])
    +tip : String = Git.line(revision)
    valid : Bool = String.eq(Git.line(remote), name) && String.eq(Git.line(merge), source)
      && String.eq(Git.line(mapped), source ++ "\t" ++ ref ++ "\t")
      && String.eq(Git.line(target), ref ++ "\t" ++ tip ++ "\t")
      && Bool.not(String.is_empty(tip) || String.is_empty(local))
    compare(reader, local, ref, tip, valid)

def read_tracking(+reader: Git.Reader, local: String, config: G.Config) -> C.TaskIO(G.Tracking):
  match config:
    case G.Config{_, "", _}:
      C.TaskIO.pure(G.Tracking, unknown(G.Eligible{}))
    case G.Config{branch, +name, expected}:
      do C.TaskIO<G.Tracking>:
        +actual : String <- read_identity(reader, name)
        valid : Bool = Bool.not(String.is_empty(actual)) && String.eq(actual, expected)
        Bool.pick(C.TaskIO(G.Tracking), valid, tracking(reader, branch, name, local), C.TaskIO.pure(G.Tracking, unknown(G.Ineligible{G.RemoteChanged{}})))

def inspect(path: String, local: String, config: G.Config) -> C.TaskIO(G.Tracking):
  read_tracking(Git.Reader{path, False{}}, local, config)
