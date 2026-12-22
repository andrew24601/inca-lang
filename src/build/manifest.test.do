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
