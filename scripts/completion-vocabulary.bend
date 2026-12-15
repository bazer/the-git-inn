import Base
import ../src/cli/catalog.bend as Catalog

# Generate data only. The completion adapters never invoke Git Inn or Bend.
def patterns(xs: +List<Catalog.Entry>) -> String:
  match xs:
    case Nil{}:
      ""
    case +e <> rest:
      "    offer '" ++ Catalog.usage(e) ++ "' '" ++ String.join(Catalog.options(e), " ") ++ "'\n" ++ patterns(rest)

def main() -> IO(Unit):
  IO.print("flags='" ++ String.join(Catalog.flags(), " ") ++ "'\nvalues='" ++ String.join(Catalog.values(), " ")
    ++ "'\nvocabulary() {\n" ++ patterns(Catalog.entries()) ++ "}")
