// The packages whose C code a program uses. A package is a directory
// with a doof.json, and a module belongs to the nearest one around it.

import { readFile } from "../host/host"
import { Manifest, parseManifest } from "./manifest"

export class Package {
  // With a slash at the end.
  directory: string
  manifest: Manifest
}

export class Packages {
  // The standard library, with a slash at the end. What is around it has
  // nothing to do with it.
  library: string
  // Whose part of each manifest counts.
  platform: string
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
        manifest := parseManifest(text, platform) else error { problem = "${path}: ${error}"; return none }
        package_ := Package { directory: current, manifest }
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
