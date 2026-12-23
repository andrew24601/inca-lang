// Usage: node use.js <the library>. What it prints is in expected.txt.
const load = require(process.argv[2]);
const said = [];
const host = (inca) => ({
  showMessage(text) { said.push(inca.text(text)); },
  setting(at) {
    const name = inca.text(at);
    if (name == "broken") throw new Error("no such setting");
    return inca.give(name == "a" ? "välue" : null);
  },
});
const attempt = (work) => {
  try { return work(); } catch (error) { return `${error.name}: ${error.message}` + ("value" in error ? ` ${JSON.stringify(error.value)}` : ""); }
};
const print = (...values) => console.log(...values.map((value) => typeof value == "string" ? value : JSON.stringify(value)));

(async () => {
  const library = await load(host);
  print(library.add(1, 2), library.add(1));
  print(attempt(() => library.add("x")));
  print(attempt(() => library.add()));
  print(attempt(() => library.add(1, 2, 3)));
  print(library.greet("Zoë"), library.find("a\nTODO // x b\n\"q\""));
  print(library.count([{ title: "x", line: 1, level: "high" }, { title: "y", line: 1 }], "high"), library.count([{ title: "x", line: 1 }]));
  print(library.parse("1"), attempt(() => library.parse("2")));
  print(library.check(true) === undefined, attempt(() => library.check(false)));
  // A panic ends the call, not the library.
  print(attempt(() => library.outside()), library.tick(), library.tick());
  print(library.lookup("a"), library.lookup("b"));
  print(attempt(() => library.lookup("broken")), library.lookup("a"));
  library.later();
  library.shown();
  print(said);
  // More than the memory that scripts/test-wasm.sh allows, unless calls free
  // what they are given.
  const long = "x".repeat(1 << 18);
  for (let index = 0; index < 400; index++) if (library.find(long).length) throw new Error("found something");
  // Each has a memory of its own, and a host can be plain functions.
  const other = await load({ showMessage() {}, setting() { return 0; } });
  print(other.tick(), library.tick());
  print(await load({}).catch((error) => error.message));
  print(attempt(() => other.deep(1e8)).startsWith("Error: The library has stopped: "), attempt(() => other.tick()).startsWith("Error: The library has stopped: "), library.tick());
})();
