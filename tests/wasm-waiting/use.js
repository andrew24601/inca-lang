// Usage: node use.js <the library>. What it prints is in expected.txt.
const load = require(process.argv[2]);
const sleep = (millis) => new Promise((resolve) => setTimeout(resolve, millis));
const notes = [];
let library, within = async () => {};
const host = (inca) => ({
  async readFile(at) {
    const path = inca.text(at);
    await sleep(2);
    if (path == "broken") throw new Error("disk on fire");
    await within(path);
    return inca.give(path == "none" ? null : `contents of ${path}`);
  },
  // Need not be a promise.
  pause: (millis) => {
    if (millis < 0) return Promise.reject(new Error("negative"));
    return millis == 0 ? 0 : sleep(millis).then(() => millis);
  },
  note(at) {
    const text = inca.text(at);
    notes.push(text == "nested" ? `${text} ${library.add(20, 1)}` : text);
  },
});
const print = (...values) => console.log(...values.map((value) => typeof value == "string" ? value : JSON.stringify(value)));
const attempt = async (work) => { try { return await work(); } catch (error) { return `${error.name}: ${error.message}`; } };

(async () => {
  library = await load(host);
  print(await library.load("a"), await attempt(() => library.load("none")));
  // Slow ones first: each still sees what the one before it did.
  print("in turn:", await Promise.all([30, 1, 15, 0, 5].map((millis) => library.next(millis))));
  print(await library.through(true), await library.through(false), library.fixed());
  print(await library.inLambda(), await library.inDestructor());
  print(await library.byDefault(), await library.byDefault(7), await library.viaModule(), library.nested());
  await library.inWork();
  await library.keep();
  print("kept:", await library.useKept(), notes);

  // While one waits, the others that do not wait are refused, and work again after.
  const waiting = library.next(10);
  await sleep(3);
  print(await attempt(() => library.counted()));
  print(await waiting, library.counted());

  // Failures end the call, not the library, wherever they come from.
  print(await attempt(() => library.load("broken")));
  print(await attempt(() => library.outside()));
  print(await library.caught("broken"), "/", await library.caught("b"));
  const mixed = [library.load("broken"), library.load("fine"), library.load("none")].map((each) => attempt(() => each));
  print(await Promise.all(mixed));
  print(await attempt(() => library.load(1)), await attempt(() => library.next(1, 2)));

  // The host function that the library waits for must not wait for the library.
  within = async (path) => { if (path == "loop") await library.next(1); };
  print(await attempt(() => library.load("loop")));
  // It can still have it do something later.
  let later;
  within = async (path) => { if (path == "later") later = sleep(20).then(() => library.next(0)); };
  print(await library.load("later"), typeof await later);
  within = async () => {};

  print("deep:", await library.deep(5000) == library.add(0, await library.deep(5000)));
  // More than the memory that scripts/test-wasm.sh allows, unless calls free
  // what they are given and what they leave when they fail in the end.
  const long = "x".repeat(1 << 18);
  for (let index = 0; index < 300; index++) await library.load(long);
  print("many:", (await Promise.all(Array.from({ length: 2000 }, () => library.next(0)))).length);

  const after = [library.lost(), library.next(1)].map((each) => attempt(() => each));
  print(await Promise.all(after), await attempt(() => library.add(1, 2)));

  const { Suspending } = WebAssembly;
  delete WebAssembly.Suspending;
  print((await attempt(() => load(host))).slice(0, 60));
  WebAssembly.Suspending = Suspending;
})();
