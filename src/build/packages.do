// The packages whose C or C++ code a program uses. A package is a directory
// with a doof.json, and a module belongs to the nearest one around it.

import { fileStamp, readFile } from "../host/host"
import { Manifest, parseManifest } from "./manifest"

export class Package {
  // With a slash at the end.
  directory: string
  manifest: Manifest
  // Changes when the manifest or a header does.
  state: string
  // Whether C++ of it is used. Its source files are compiled only then, as C
  // code is found beside its header.
  let cxx: bool = false
}

export class Packages {
  // The standard library, with a slash at the end. What is around it has
  // nothing to do with it.
  library: string
  found: Package[] = []
  // Why `find` failed, if it did more than find nothing.
  let problem: string = ""

  // For a directory with a slash at the end.
  find(directory: string): Package | none {
    let current = directory
    while current != "" && current != library {
      if known := found.find(=> it.directory == current) { return known }
      path := current + "doof.json"
      if text := readFile(path) {
        manifest := parseManifest(text, "macos") else error { problem = "${path}: ${error}"; return none }
        let state = fileStamp(path)
        for header of manifest.headers { state += " " + fileStamp(current + header) }
        package_ := Package { directory: current, manifest, state }
        found.push(package_)
        return package_
      }
      let end = current.length - 1
      while end > 0 && current[end - 1] != '/' { end -= 1 }
      current = if end <= 0 then "" else current.substring(0, end)
    }
    return none
  }
}
