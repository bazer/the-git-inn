import Base

# Prove the positive path for arbitrary text, including owner, token and task.
law bit_refl:
  for +b: Bool
  {Bool.cmp(b, b) == EQ{} : Cmp}

def bit_refl(b):
  match b:
    case False{}:
      {==}
    case True{}:
      {==}

law word_refl:
  for n: Nat
  for +w: Word(n)
  {Word.cmp(n, w, w) == EQ{} : Cmp}

def word_refl(n, w):
  match n:
    case 0n:
      {==}
    case 1n+p:
      match w:
        case WCon{b, t}:
          %Equal.sym(Cmp, Word.cmp(p, t, t), EQ{}, word_refl(p, t)) :
            {Word.cmp.fin(b, b, _) == EQ{} : Cmp}
          bit_refl(b)

law char_refl:
  for +c: Char
  {Char.is_eq(c, c) == True{} : Bool}

def char_refl(c):
  match c:
    case Chr{U32{w}}:
      Equal.cong(Cmp, Bool, Cmp.is_eq, Word.cmp(32n, w, w), EQ{}, word_refl(32n, w))

law text_refl:
  for +s: String
  {String.eq(s, s) == True{} : Bool}

def text_refl(s):
  match s:
    case SNil{}:
      {==}
    case SCon{h, t}:
      %Equal.sym(Bool, Char.is_eq(h, h), True{}, char_refl(h)) :
        {String.eq.go(t, t, _) == True{} : Bool}
      text_refl(t)
