import Base
# hhefesto-sha2 1.0.0.0
import 0x626ab1802f5b21fc5e2ae6566d88347a/Sha2.bend as Sha

# Process.run encoded each scalar as UTF-8, without normalization or a newline.
def continuation(x: U32) -> U32:
  (128 + U32.mod(x, 64) : U32)

def encode(one: Bool, two: Bool, three: Bool, +x: U32, tail: List<&2, U32>) -> List<&2, U32>:
  match one two three:
    case True{} _ _:
      x <> tail
    case _ True{} _:
      (192 + U32.shrn(x, 6n) : U32) <> continuation(x) <> tail
    case _ _ True{}:
      (224 + U32.shrn(x, 12n) : U32) <> continuation(U32.shrn(x, 6n)) <> continuation(x) <> tail
    case _ _ _:
      (240 + U32.shrn(x, 18n) : U32) <> continuation(U32.shrn(x, 12n)) <>
        continuation(U32.shrn(x, 6n)) <> continuation(x) <> tail

# Keep at most one partial block. sha.sum builds and pads a list for
# the whole input, which can exhaust the source runtime's stack.
type State is Data:
  State{bytes: U32, partial: List<&2, U32>, hash: Sha.sha.S}

def step(full: Bool, count: U32, block: List<&2, U32>, +hash: Sha.sha.S) -> State:
  match full:
    case True{}:
      State{count, [], Sha.sha.block(List.reverse(&2, U32, block), hash)}
    case False{}:
      State{count, block, hash}

def feed(bytes: List<&2, U32>, state: State) -> State:
  match bytes:
    case Nil{}:
      state
    case b <> rest:
      State{+n, block, hash} = state
      feed(rest, step(U32.is_eq(U32.mod(n, 64), 63), (n + 1 : U32), b <> block, hash))

def update(text: String, state: State) -> String:
  match text:
    case SNil{}:
      State{+n, block, +hash} = state
      Sha.sha.hex.of(Sha.sha.feed(Sha.sha.tail(n), block, U32.mod(n, 64), hash))
    case SCon{c, rest}:
      +x = Char.to_u32(c)
      bytes = encode(U32.is_lt(x, 128), U32.is_lt(x, 2048), U32.is_lt(x, 65536), x, [])
      update(rest, feed(bytes, state))

def sum(text: String) -> String:
  update(text, State{0, [], Sha.sha.h0()})
