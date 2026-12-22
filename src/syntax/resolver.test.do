import { Assert } from "std/assert"
import { ModuleResolver, noSourceLoader, locate } from "./resolver"
import { Diagnostic, SemanticLocation, SemanticSpan, SourceFile } from "./semantic"

export function testResolvesStdlibPackageBarrels(): none {
  resolver := ModuleResolver { sources: [
    SourceFile { path: "/main.do", source: "" },
    SourceFile { path: "/@std/fs/index.do", source: "" },
    SourceFile { path: "/@std/fs/runtime.do", source: "" },
  ], loader: noSourceLoader }

  Assert.equal(resolver.resolve("/main.do", "std/fs"), "/@std/fs/index.do")
  Assert.equal(resolver.resolve("/main.do", "std/fs/runtime"), "/@std/fs/runtime.do")
}

export function testExplicitStdlibMappingWinsOverBarrel(): none {
  resolver := ModuleResolver { sources: [
    SourceFile { path: "/main.do", source: "" },
    SourceFile { path: "/@std/fs.do", source: "" },
    SourceFile { path: "/@std/fs/index.do", source: "" },
  ], loader: noSourceLoader }

  Assert.equal(resolver.resolve("/main.do", "std/fs"), "/@std/fs.do")
}

export function testBareAndRelativeResolutionRemainUnchanged(): none {
  resolver := ModuleResolver { sources: [SourceFile { path: "/main.do", source: "" }], loader: noSourceLoader }

  Assert.equal(resolver.resolve("/main.do", "vendor/math"), "/vendor/math.do")
  Assert.equal(resolver.resolve("/nested/main.do", "../shared"), "/shared.do")
}

export function testLoadsCandidatesOnDemandAndCachesThem(): none {
  let requested: string[] = []
  loader := (path: string): Result<SourceFile | none, Diagnostic> => {
    requested.push(path)
    if path == "/lib/index.do" { return Success(SourceFile { path, source: "" }) }
    return Success(none)
  }
  resolver := ModuleResolver { sources: [SourceFile { path: "/main.do", source: "" }], loader }

  Assert.equal(resolver.resolve("/main.do", "./lib"), "/lib/index.do")
  Assert.equal(resolver.resolve("/main.do", "./lib"), "/lib/index.do")
  Assert.equal("${requested}", "[/lib.do, /lib.inca, /lib/index.do]")
  Assert.equal(resolver.find("/lib/index.do") != none, true)
}

export function testPrefersTheImportersExtension(): none {
  resolver := ModuleResolver { sources: [
    SourceFile { path: "/a.do", source: "" }, SourceFile { path: "/a.inca", source: "" }, SourceFile { path: "/b.do", source: "" },
  ], loader: noSourceLoader }

  Assert.equal(resolver.resolve("/main.do", "./a"), "/a.do")
  Assert.equal(resolver.resolve("/main.inca", "./a"), "/a.inca")
  Assert.equal(resolver.resolve("/main.inca", "./b"), "/b.do")
  Assert.equal(resolver.resolve("/main.inca", "./missing"), "/missing.inca")
}

export function testRecordsLoaderFailuresSeparatelyFromMissingSources(): none {
  zero := SemanticLocation { line: 0, column: 0, offset: 0 }
  loader := (path: string): Result<SourceFile | none, Diagnostic> => Failure(Diagnostic {
    severity: "error",
    message: "Could not read source file: permission denied",
    span: SemanticSpan { start: zero, end: zero },
    module: path,
  })
  resolver := ModuleResolver { sources: [], loader }

  Assert.equal(resolver.find("/private.do"), none)
  Assert.equal(resolver.failed("/private.do"), true)
  Assert.equal(resolver.diagnostics.length, 1)
  Assert.equal(resolver.diagnostics[0].message, "Could not read source file: permission denied")
}

export function testFilesAboveTheRootHaveOnePath(): none {
  resolver := ModuleResolver { sources: [], loader: noSourceLoader, root: "/home/project/app" }
  Assert.equal(resolver.resolve("/main.do", "../lib/a"), "/../lib/a.do")
  Assert.equal(resolver.resolve("/../lib/a.do", "./b"), "/../lib/b.do")
  Assert.equal(resolver.resolve("/../lib/a.do", "../../x/y"), "/../../x/y.do")
  // Back into the root by its own name.
  Assert.equal(resolver.resolve("/../lib/a.do", "../app/main"), "/main.do")
  Assert.equal(resolver.resolve("/../../x/y.do", "../project/app/sub/c"), "/sub/c.do")
  Assert.equal(resolver.resolve("/../../x/y.do", "../project/lib/a"), "/../lib/a.do")
  Assert.equal(resolver.resolve("/sub/c.do", "./../sub/./d"), "/sub/d.do")
  Assert.equal(locate("/home/project/app", "/main.do"), "/home/project/app/main.do")
  Assert.equal(locate("/home/project/app", "/../lib/a.do"), "/home/project/lib/a.do")
  Assert.equal(locate("/home/project/app", "/../../x"), "/home/x")
  Assert.equal(locate("/app", "/../x"), "/x")
}
