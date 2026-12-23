
// How JavaScript calls the library; this part is written by Inca.
//   const load = require("./<name>.js");
//   const library = await load(host);
//   library.add(1, 2);
// `host` has the functions that the library's C headers declare with
// INCA_HOST, or is a function that returns them, given { text, give } to read a
// C string and to return one. `options.wasm` can be the bytes of the .wasm
// file, or a WebAssembly.Module, where the file is not beside this one.
//
// Functions that can get to one of INCA_HOST_ASYNC return promises. They run
// one after another, since all of them use the same stack and module values.
// While one waits for the host, the other functions cannot be called.
var incaLoad = (() => {
  const create = incaCreate;
  const functions = INCA_FUNCTIONS;
  const file = INCA_WASM;
  const script = typeof document == "object" && document?.currentScript?.src || typeof location == "object" && location?.href || "";
  const waits = Object.values(functions).some((known) => known.waits);
  const inNode = typeof process == "object" && !!process.versions?.node && typeof __dirname == "string";

  async function compile(given) {
    if (given instanceof WebAssembly.Module) return given;
    if (!given && inNode) given = await require("node:fs").promises.readFile(require("node:path").join(__dirname, file));
    if (!given) {
      const response = await fetch(new URL(file, script));
      if (!response.ok) throw new Error(`Cannot load ${response.url}: ${response.status}`);
      given = await response.arrayBuffer();
    }
    return WebAssembly.compile(given);
  }

  return async function load(host = {}, options = {}) {
    let module, raw, lent = 0, panic = "", ended = "";
    // The function that runs, or waits, and the one in turn if it may wait.
    let current = { name: "load", waits: false }, active = null;
    // How many host functions are running, not counting what they await, and
    // the last of those that the library waits for.
    let hosting = 0, asked = null;
    let queue = Promise.resolve();
    // Node.js can tell which host function a call comes from, even after that
    // has awaited something. Elsewhere this is known only until it does.
    const context = waits && inNode ? new (require("node:async_hooks").AsyncLocalStorage)() : null;
    if (waits && typeof WebAssembly.Suspending != "function") {
      throw new Error("The library waits for functions of its host, for which this version of JavaScript is too old: it has no JavaScript Promise Integration (JSPI)");
    }
    const allocate = (text) => {
      const size = module.lengthBytesUTF8(text) + 1, at = module._malloc(size);
      module.stringToUTF8(text, at, size);
      return at;
    };
    const inca = {
      text: (at) => at ? module.UTF8ToString(at) : null,
      // The library copies the text at once, so one at a time is enough.
      give(text) {
        module._free(lent);
        return lent = text == null ? 0 : allocate(String(text));
      },
    };
    // Makes what a host function threw a panic of the library code that called it.
    const fail = (name, problem) => {
      if (ended) throw problem;
      module._inca_library_panic(inca.give(`${name}: ${problem?.message ?? problem}`));
    };
    // A host function that may return a promise. What a panic throws goes
    // through the promise to the library code that waits.
    const waiting = (name) => (...given) => {
      if (!current.waits) fail(name, unknown(current.name));
      const request = { name, done: false }, before = asked;
      let result, problem, failed = false;
      hosting++;
      asked = request;
      try {
        const work = () => provided[name](...given);
        result = context ? context.run(request, work) : work();
      } catch (error) { failed = true; problem = error; } finally { hosting--; asked = before; }
      if (failed) { request.done = true; fail(name, problem); }
      if (typeof result?.then != "function") { request.done = true; return result; }
      active.request = request;
      return Promise.resolve(result).then(
        (value) => { request.done = true; return value; },
        (error) => { request.done = true; fail(name, error); });
    };
    const provided = typeof host == "function" ? host(inca) : host;
    const compiled = await compile(options.wasm);
    const imported = {};
    for (const { module: from, name: whole } of WebAssembly.Module.imports(compiled)) {
      if (from != "host") continue;
      const name = whole.replace(/^inca_(host|wait)_/, "");
      if (typeof provided[name] != "function") throw new Error(`The library needs a host function "${name}"`);
      imported[whole] = whole.startsWith("inca_wait_") ? new WebAssembly.Suspending(waiting(name)) : (...given) => {
        let problem;
        hosting++;
        try { return provided[name](...given); } catch (error) { problem = error; } finally { hosting--; }
        fail(name, problem);
      };
    }

    // WebAssembly refuses to wait below a function that returns no promise.
    const unknown = (name) => `"${name}" got to a function of INCA_HOST_ASYNC in a way that Inca did not see, so it cannot wait; import that function straight from its header, not through other C code`;
    const stopped = (error) => {
      const unseen = WebAssembly.SuspendError && error instanceof WebAssembly.SuspendError;
      ended ||= `The library has stopped: ${panic || (unseen ? unknown(current.name) : error?.message ?? error)}`;
      return new Error(ended, { cause: error });
    };
    const read = (at) => {
      if (!at) return "";
      const answer = module.UTF8ToString(at);
      module._free(at);
      if (answer[0] == "!") throw new Error(`panic: ${answer.slice(1)}`);
      return answer.slice(1);
    };
    // These run library code. If that ends in anything but a return, what the
    // library was doing is lost, and it cannot go on.
    const run = (name, work) => {
      if (ended) throw new Error(ended);
      if (active && !hosting) throw new Error(`${name} cannot be called now, as ${active.name} ${active.request ? `waits for "${active.request.name}"` : "has not finished"}; await that first`);
      const before = current;
      current = { name, waits: false };
      let at;
      try { at = work(); } catch (error) { throw stopped(error); } finally { current = before; }
      return read(at);
    };
    const runInTurn = async (name, work) => {
      if (ended) throw new Error(ended);
      const before = current;
      current = active = { name, waits: true, request: null };
      let at;
      try { at = await work(); } catch (error) { throw stopped(error); } finally { current = before; active = null; }
      return read(at);
    };

    module = await new Promise((resolve, reject) => create({
      printErr(line) { if (line.startsWith("panic: ")) panic = line; console.error(line); },
      instantiateWasm(imports, receive) {
        WebAssembly.instantiate(compiled, { ...imports, host: imported }).then((instance) => { raw = instance.exports; receive(instance, compiled); }).catch(reject);
        return {};
      },
    }).then(resolve, reject));
    run("load", () => module._inca_library_begin());

    const library = {};
    for (const [name, { waits, parameters }] of Object.entries(functions)) {
      const write = (values) => {
        if (values.length > parameters.length) throw new TypeError(`${name} takes at most ${parameters.length} arguments, not ${values.length}`);
        const given = {};
        parameters.forEach(([parameter, optional], index) => {
          if (values[index] !== undefined) given[parameter] = values[index];
          else if (!optional) given[parameter] = null;
        });
        return JSON.stringify(given);
      };
      const result = (text) => {
        const answer = JSON.parse(text);
        if ("panic" in answer) throw new TypeError(`${name}: ${answer.panic}`);
        if (!("error" in answer)) return answer.value;
        const error = new Error(typeof answer.error == "string" ? answer.error : JSON.stringify(answer.error));
        error.value = answer.error;
        throw error;
      };
      if (!waits) {
        library[name] = (...values) => {
          const text = write(values);
          return result(run(name, () => {
            const at = allocate(text), answer = raw["inca_export_" + name](at);
            module._free(at);
            return answer;
          }));
        };
        continue;
      }
      const start = WebAssembly.promising(raw["inca_export_" + name]);
      library[name] = async (...values) => {
        const from = asked ?? context?.getStore();
        if (from && !from.done) throw new Error(`${name} was called by the host function "${from.name}" while the library waits for that, so neither could finish; call it once "${from.name}" has returned`);
        const text = write(values);
        const turn = queue.then(() => runInTurn(name, async () => {
          const at = allocate(text), answer = await start(at);
          module._free(at);
          return answer;
        }));
        // The next one's turn comes whatever became of this one.
        queue = turn.then(() => {}, () => {});
        return result(await turn);
      };
    }
    return library;
  };
})();
if (typeof module == "object" && typeof exports == "object") {
  module.exports = incaLoad;
  module.exports.default = incaLoad;
}
