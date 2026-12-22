// The packages whose C++ code a program uses. A package is a directory with a
// doof.json, and a module belongs to the nearest one around it.

import { fileStamp, readFile } from "../host/host"
import { Manifest, parseManifest } from "./manifest"

export class Package {
  // With a slash at the end.
  directory: string
  manifest: Manifest
  // Changes when the manifest or a header does.
  state: string
}

export class Packages {
  found: Package[] = []
  // Why `find` failed, if it did more than find nothing.
  let problem: string = ""

  // For a directory with a slash at the end.
  find(directory: string): Package | none {
    let current = directory
    while current != "" {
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
