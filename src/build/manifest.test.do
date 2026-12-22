import { Assert } from "std/assert"
import { parseManifest } from "./manifest"

readonly GAME = `{
  "name": "game",
  "resources": ["art", { "from": "a/b.txt", "to": "texts" }],
  "build": {
    "entry": "src/main.do",
    "native": {
      "sourceFiles": ["common.cpp"],
      "macos": { "sourceFiles": ["mac.mm"], "extraCopyPaths": ["mac.hpp"], "frameworks": ["Metal"], "linkLibraries": ["z"] }
    },
    "resources": ["story"]
  }
}`

export function testReadsAManifestForItsPlatform(): none {
  manifest := parseManifest(GAME, "macos")!
  Assert.equal(manifest.entry, "src/main.do")
  Assert.equal("${manifest.sources}", "[common.cpp, mac.mm]")
  Assert.equal("${manifest.headers}", "[mac.hpp]")
  Assert.equal("${manifest.frameworks}", "[Metal]")
  Assert.equal("${manifest.libraries}", "[z]")
  Assert.equal(manifest.resources.length, 3)
  Assert.equal(manifest.resources[0].from, "art")
  Assert.equal(manifest.resources[1].to ?? "", "texts")
  Assert.equal(manifest.resources[2].from, "story")
  linux := parseManifest(GAME, "linux")!
  Assert.equal("${linux.sources}", "[common.cpp]")
}

export function testAManifestMaySayNothing(): none {
  Assert.equal(parseManifest("{}", "macos")!.sources.length, 0)
  Assert.isTrue(parseManifest("{", "macos").isFailure())
}

function refusal(text: string): string {
  case parseManifest(text, "macos") {
    _: Success -> { return "" }
    f: Failure -> { return f.error }
  }
}

export function testRefusesAManifestOfTheWrongShape(): none {
  Assert.equal(refusal("[]"), "It must hold an object, {...}")
  Assert.equal(refusal("{ \"name\": 5 }"), "\"name\" must be a string")
  Assert.equal(refusal("{ \"build\": \"main.do\" }"), "\"build\" must be an object, {...}")
  Assert.equal(refusal("{ \"build\": { \"entry\": 7 } }"), "\"build.entry\" must be a string")
  Assert.equal(refusal("{ \"build\": { \"native\": { \"macos\": { \"frameworks\": [1] } } } }"), "\"build.native.macos.frameworks\" must be a list of strings")
  Assert.equal(refusal("{ \"resources\": \"art\" }"), "\"resources\" must be a list")
  Assert.equal(refusal("{ \"resources\": [{ \"to\": \"art\" }] }"), "Each of \"resources\" must be a path, or an object with \"from\"")
  Assert.equal(refusal("{ \"target\": \"toaster\" }"), "There is no target \"toaster\"; it can be \"macos-app\", \"ios-app\" or \"wasm\"")
}

export function testNotesWhatIsProbablyMisspelled(): none {
  notes := (text: string): string => "${parseManifest(text, "macos")!.notes}"
  Assert.equal(notes("{ \"bulid\": { } }"), "[\"bulid\" is ignored; did you mean \"build\"?]")
  Assert.equal(notes("{ \"build\": { \"entrypoint\": \"a\", \"native\": { \"framework\": [] } } }"), "[\"build.native.framework\" is ignored; did you mean \"frameworks\"?]")
  // Doof reads these, and anybody may add keys of their own.
  Assert.equal(notes("{ \"observe\": { }, \"x-mine\": 1, \"build\": { \"iosApp\": { }, \"native\": { \"compilerFlags\": [] } } }"), "[]")
}
