# Inca

Inca is a statically typed language close to
[Doof](https://github.com/doof-lang/doof-lang), compiled to plain C11. The aim
is the smallest possible incremental rebuild: an edit recompiles only the C
files whose meaning changed.

> [!CAUTION]
> Inca is experimental and largely AI generated. It is not recommended for
> production use.

```inca
function main(arguments: string[]): none {
  println("Hello, ${if arguments.length > 0 then arguments[0] else "Inca"}!")
}
```

Programs are made of classes, structs, enums, interfaces, unions, generics,
`Result` and `case`, as in Doof, and run on reference counting without a
garbage collector. `async` work runs on real threads, and the compiler checks
that threads share nothing that can change. C functions can be imported directly.

## Why

Building the compiler itself (16,700 lines, 80 C files, unoptimized):

| Build | Doof | Inca |
|---|---|---|
| From nothing | 13.8 s | 0.5 s |
| Change one message in a function | 3.0 s | 0.14 s |
| Add a field to a class used throughout | 7.1 s | 0.14 s |

On a 2,134-file game, a body edit or a new field in a class that 715 files name
rebuilds in about half a second, compiling one C file. See
[spec/README.md](spec/README.md) and [bench/README.md](bench/README.md).

## Getting started

Inca is released for macOS on Apple silicon. Programs need Clang or another C11
compiler (`xcode-select --install`).

Download `inca-<version>-macos-arm64.tar.gz` from the
[releases](https://github.com/andrew24601/inca-lang/releases) and install it:

```sh
tar -xzf inca-0.0.2-macos-arm64.tar.gz
inca-0.0.2-macos-arm64/install.sh
export PATH="$HOME/.inca/bin:$PATH"      # add this to ~/.zshrc
inca --version
```

`install.sh` puts each version in `~/.inca/versions` (or `$INCA_HOME`) and links
`~/.inca/bin/inca` to the newest. Given the archive itself, as
`install.sh inca-0.0.2-macos-arm64.tar.gz`, it also checks the `.sha256` file
beside it.

Write `hello.inca` with the program above, then:

```sh
inca run hello.inca -- world     # Hello, world!
```

### From source

Inca builds itself, and needs only a C compiler to begin. The C code of an
earlier Inca is in `bootstrap/seed.tar.xz`.

```sh
git clone https://github.com/andrew24601/inca-lang.git
cd inca-lang
./install.sh                 # builds Inca and installs it in ~/.inca
```

This works on Linux too, and has been tested on Ubuntu for arm64, with Clang and
with GCC. It needs `xz`, and programs that use `std/gzip` need the headers of
zlib (`xz-utils` and `zlib1g-dev` on Ubuntu). `std/http`, `std/game`,
`std/image` and applications need macOS.

To work on Inca itself:

```sh
scripts/bootstrap.sh         # makes build/inca
scripts/release.sh           # an archive in build/inca-release, built by Inca
```

`scripts/release.sh --sign` signs the compiler with your Developer ID, and
`--macos-notary-profile <profile>` also has Apple notarize it. Without them it
is signed ad hoc, which is enough on the Mac that built it, or when the archive
is fetched with `curl`; `install.sh` clears the mark a browser puts on downloads.

## Projects

A project is a folder with a `doof.json`, the same manifest Doof uses:

```json
{ "name": "demo", "version": "0.1.0", "build": { "entry": "main.inca" } }
```

```sh
inca check                  # report errors
inca build --verbose        # build, and list what was checked and compiled
inca run -- arguments       # build and run
inca test                   # run exported test* functions in *.test.inca files
inca package                # optimized program and resources in dist/,
                            # or a signed macOS application
```

With `"target": "ios-app"` in `doof.json`, `inca run` runs the application on an
iPhone simulator, and with `--ios-destination device` on a real iPhone or iPad.
It needs Xcode; [spec/differences.md](spec/differences.md#ios) says more.

With `"target": "wasm"` in `doof.json`, or `--target wasm`, Inca makes
WebAssembly, for which it needs [Emscripten](https://emscripten.org). A program
runs in Node.js. A file without `main()` is a library, whose exported functions
JavaScript can call; [spec/differences.md](spec/differences.md#webassembly) says
how.

Each command takes a file, a folder, or nothing for the project around the
working directory. Run `inca` alone for every option. Output goes to
`build/inca-program`.

## Documentation

- [CHANGELOG.md](CHANGELOG.md): what is new in each version
- [spec/README.md](spec/README.md): status, self-hosting and measurements
- [spec/differences.md](spec/differences.md): how Inca differs from Doof; Doof's
  specification applies otherwise
- [spec/standard-library.md](spec/standard-library.md): the `std/` packages
- [spec/incremental-model.md](spec/incremental-model.md): facts, layouts and
  generated headers
- [.github/skills/inca-language](.github/skills/inca-language/SKILL.md): a
  skill for Claude, also a compact guide to the language and command line

## Developing the compiler

The compiler is written in Inca, and may use only what the compiler in
`bootstrap/seed.tar.xz` understands. To use something newer, first add it to the
compiler, then run `scripts/update-seed.sh`, which replaces the seed. Another
compiler can take the seed's place: `INCA_BOOTSTRAP=inca scripts/bootstrap.sh`.

All work goes onto `main`. Work begun on another branch is merged into it as
soon as it is done and `scripts/test.sh` passes.

```sh
scripts/test.sh                  # every check; needs only Clang, and for
                                 # WebAssembly Emscripten and Node.js
scripts/self-host.sh --release   # Inca builds itself twice; the C must match
```

Samples in `tests/samples` must print what their `expected.txt` says, run under
sanitizers and free every object. With `doof` installed,
`scripts/test-samples.sh --doof` compares Doof's output with the same files.

## License

[ISC](LICENSE). The fonts that come with it have their own: see
[THIRD_PARTY.md](THIRD_PARTY.md).
