import Base
import ../../src/domain/pool.bend as P
import ./worker.bend as W
import 0x244a8dc4388b93088fc9417f57a9eccb/src/server.bend as MCP
import 0x244a8dc4388b93088fc9417f57a9eccb/src/rpc.bend as Rpc
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../src/application/common.bend as C

def tool(name: String, description: String) -> MCP.ToolSpec:
  MCP.ToolSpec{name, description, J.obj([("type", J.str("object")), ("properties", J.obj([])), ("additionalProperties", J.bool(False{}))])}

def server(write: Bool) -> MCP.Server:
  actions = Bool.pick(List<&2, MCP.ToolSpec>, write, [
    tool("book_room", "Book or repeat the launcher's task."),
    tool("resume_room", "Refresh this session's heartbeat."),
    tool("leave_room", "Return this session's room. May switch branches.")], [])
  MCP.Server{"git-inn-mcp", "0.1.0", "", tool("current_room", "Verify and locate this session's claimed checkout.")
    <> tool("checkout_target", "Recheck this session's topic checkout and include its local commit ID.")
    <> tool("pool_status", "Show this room's state and branch.")
    <> tool("pool_maintenance", "Check maintenance eligibility for this room.") <> actions}

def failure(code: String) -> Rpc.Out:
  Rpc.Ok{MCP.structured(J.obj([("error", J.str(code))]), True{})}

def diagnostic(code: Maybe<&2, String>) -> Rpc.Out:
  match code:
    case Some{+value}:
      allowed : +List<String> = ["no_session", "session_ambiguous", "session_changed", "session_conflict", "session_stale",
        "session_pending", "binding_invalid", "remote_changed", "branch_unavailable", "target_changed", "busy", "no_checkout",
        "claim_blocked", "release_blocked"]
      failure(Bool.pick(String, C.contains(allowed, value), value, "operation_failed"))
    case None{}:
      failure("operation_failed")

def parsed(value: Maybe<&2, V.Json>, bad: Bool) -> Rpc.Out:
  match value bad:
    case Some{doc} False{}:
      Rpc.Ok{MCP.structured(doc, False{})}
    case Some{doc} True{}:
      diagnostic(J.as_str(J.get(J.get(doc, "error"), "code")))
    case _ _:
      failure("operation_failed")

def outcome(result: Result<&1, &1, C.Problem, String>) -> Rpc.Out:
  match result:
    case Done{doc}:
      parsed(J.parse(doc), False{})
    case Fail{C.Diagnostic{_, doc}}:
      parsed(J.parse(doc), True{})
    case _:
      failure("operation_failed")

def count(+doc: V.Json, keys: +List<String>) -> U32:
  match keys:
    case Nil{}:
      0
    case key <> rest:
      (Bool.pick(U32, J.has(doc, key), 1, 0) + count(doc, rest) : U32)

# Count fields as well as checking names to reject duplicates. A call may
# omit arguments or supply an empty object. No caller-supplied context.
def fields(+doc: V.Json, keys: +List<String>) -> Bool:
  U32.is_eq(J.len(doc), count(doc, keys))

def answer(worker: W.Worker, rev: String, id: V.Json, step: MCP.Step, valid: Bool) -> IO(Unit):
  match step valid:
    case MCP.Call{name, V.JObj{V.JNil{}}} True{}:
      do IO<Unit>:
        result : Result<&1, &1, C.Problem, String> <- W.run(worker, name)
        IO.print(J.print(MCP.ran(rev, id, outcome(result))))
    case MCP.Now{Rpc.Ok{doc}} True{}:
      IO.print(J.print(Rpc.reply(id, Rpc.Ok{doc})))
    case MCP.Now{Rpc.Err{Rpc.MethodNotFound{}, _}} _:
      IO.print(J.print(Rpc.reply(id, Rpc.Err{Rpc.MethodNotFound{}, "Unknown method"})))
    case _ _:
      IO.print(J.print(Rpc.reply(id, Rpc.Err{Rpc.InvalidParams{}, "Invalid tool or parameters"})))

type Phase is Data:
  Fresh{}
  Waiting{revision: String}
  Initialized{revision: String}

def nonempty(value: Maybe<&2, String>) -> Bool:
  match value:
    case Some{text}:
      P.present(text)
    case None{}:
      False{}

def token(+value: V.Json) -> Bool:
  match value:
    case V.JNum{_}:
      True{}
    case _:
      Rpc.id.ok(value)

# Metadata is never passed to the worker or merged into arguments.
def metadata(+params: V.Json) -> Bool:
  +meta = J.get(params, "_meta")
  Bool.not(J.has(params, "_meta")) || (J.is_obj(meta) &&
    (Bool.not(J.has(meta, "progressToken")) || token(J.get(meta, "progressToken"))))

def initialization(+params: V.Json) -> Bool:
  +info = J.get(params, "clientInfo")
  fields(params, ["protocolVersion", "capabilities", "clientInfo", "_meta"]) &&
    nonempty(J.as_str(J.get(params, "protocolVersion"))) && J.is_obj(J.get(params, "capabilities")) &&
    nonempty(J.as_str(J.get(info, "name"))) && nonempty(J.as_str(J.get(info, "version")))

def reply(phase: Phase, id: V.Json, out: Rpc.Out) -> IO(Phase):
  do IO<Phase>:
    IO.print(J.print(Rpc.reply(id, out)))
    return phase

def invalid(phase: Phase, id: V.Json) -> IO(Phase):
  reply(phase, id, Rpc.Err{Rpc.InvalidParams{}, "Invalid parameters"})

def begin(worker: W.Worker, id: V.Json, +params: V.Json, valid: Bool) -> IO(Phase):
  match valid:
    case False{}:
      invalid(Fresh{}, id)
    case True{}:
      rev = MCP.negotiate(J.as_str(J.get(params, "protocolVersion")))
      reply(Waiting{rev}, id, Rpc.Ok{MCP.init(server(W.writable(worker)), params)})

def ask(+worker: W.Worker, +method: String, id: V.Json, +phase: Phase, +params: V.Json) -> IO(Phase):
  match method phase:
    case "ping" _:
      reply(phase, id, Rpc.Ok{J.obj([])})
    case "initialize" Fresh{}:
      begin(worker, id, params, initialization(params))
    case "initialize" _:
      reply(phase, id, Rpc.Err{Rpc.InvalidRequest{}, "Already initialized"})
    case "notifications/initialized" _:
      reply(phase, id, Rpc.Err{Rpc.InvalidRequest{}, "Expected a notification"})
    case _ Initialized{+rev}:
      do IO<Phase>:
        ok : Bool = Bool.not(String.eq(method, "tools/call")) || fields(params, ["name", "arguments", "_meta"])
        answer(worker, rev, id, MCP.dispatch(server(W.writable(worker)), method, params), ok)
        return Initialized{rev}
    case _ _:
      reply(phase, id, Rpc.Err{Rpc.InvalidRequest{}, "Initialization required"})

def request(worker: W.Worker, msg: Rpc.Msg, valid: Bool, params_ok: Bool, +phase: Phase) -> IO(Phase):
  match msg valid params_ok:
    case Rpc.Ask{id, method, params} True{} True{}:
      ask(worker, method, id, phase, params)
    case Rpc.Ask{id, _, _} True{} False{}:
      invalid(phase, id)
    case Rpc.Ask{id, _, _} False{} _:
      reply(phase, id, Rpc.Err{Rpc.InvalidRequest{}, "Invalid request"})
    case Rpc.Junk{id, _} _ _:
      reply(phase, id, Rpc.Err{Rpc.InvalidRequest{}, "Invalid request"})
    case Rpc.Tell{"notifications/initialized", params} True{} True{}:
      match phase:
        case Waiting{+rev}:
          IO.pure(Phase, Bool.pick(Phase, fields(params, ["_meta"]), Initialized{rev}, Waiting{rev}))
        case _:
          IO.pure(Phase, phase)
    case _ _ _:
      IO.pure(Phase, phase)

def message(worker: W.Worker, phase: Phase, doc: Maybe<&2, V.Json>) -> IO(Phase):
  match doc:
    case Some{+value}:
      +params = J.get(value, "params")
      valid = fields(value, ["jsonrpc", "id", "method", "params"])
      params_ok = Bool.not(J.has(value, "params")) || (J.is_obj(params) && metadata(params))
      request(worker, Rpc.classify(value), valid, params_ok, phase)
    case None{}:
      reply(phase, J.null(), Rpc.Err{Rpc.ParseError{}, "Invalid JSON"})

def finish_line(file: File, line: String, again: String -> File -> IO(Unit), complete: Bool) -> IO(Unit):
  match complete:
    case True{}:
      again(line, file)
    case False{}:
      do IO<Unit>:
        File.close(file)
        IO.die(Unit, 1, "Incomplete frame.")

def received(pair: File & Result<&1, &1, U32 & String, String>, again: String -> File -> IO(Unit)) -> IO(Unit):
  (file, result) = pair
  match result:
    case Done{""}:
      File.close(file)
    case Done{+line}:
      finish_line(file, line, again, String.ends_with(line, "\n"))
    case Fail{_}:
      do IO<Unit>:
        File.close(file)
        IO.die(Unit, 1, "Input failed.")

# Require a complete newline-delimited frame. Never interpret the suffix
# of a truncated or oversized frame as a separate command.
@unsafe def loop(+worker: W.Worker, phase: Phase, input: File) -> IO(Unit):
  IO.bind(File & Result<&1, &1, U32 & String, String>, Unit, File.read_line(input, 65536),
    pair => received(pair, line => file => IO.bind(Phase, Unit, message(worker, phase, J.parse(line)),
      next => loop(worker, next, file))))

def opened(worker: W.Worker, result: Result<&1, &1, U32 & String, File>) -> IO(Unit):
  match result:
    case Done{file}:
      loop(worker, Fresh{}, file)
    case Fail{_}:
      IO.die(Unit, 1, "Expected a stdin pipe.")

def start(result: Result<&1, &1, C.Problem, W.Worker>) -> IO(Unit):
  match result:
    case Fail{_}:
      IO.die(Unit, 2, "Invalid worker binding.")
    case Done{worker}:
      IO.bind(Result<&1, &1, U32 & String, File>, Unit, File.open("/dev/stdin", "r"), opened(worker))

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    binding : Result<&1, &1, C.Problem, W.Worker> <- W.configure(List.drop(&1, String, args, 1n))
    start(binding)
