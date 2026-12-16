// Run next to a Bend v2.0.41 source archive named upstream/.
// Count occurrences in the lowered function bodies, excluding source spans.
import * as Bend from "./upstream/bend2/bend.ts";

function count(term: unknown): number {
  if (typeof term !== "object" || term === null) return 0;
  let n = "$" in term && typeof term.$ === "string" ? 1 : 0;
  for (const [key, child] of Object.entries(term)) {
    if (key !== "s") n += count(child);
  }
  return n;
}

const book = Bend.book_nil();
await Bend.book_load(book, process.argv[2], "", new Map());
const entries: [string, number][] = [];
for (const [name, def] of Object.entries(book.tlds)) {
  if (def.$ === "Def" && def.v) entries.push([name, count(Bend.term_lower(def.v))]);
}
console.log(JSON.stringify(entries.sort((a, b) => b[1] - a[1])));
