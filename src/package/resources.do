// Copies what a manifest lists as resources to where a program finds them.

import { Resource } from "../build/manifest"
import { copyFile, fileExists, isDirectory, listFiles, replaceLink } from "../host/host"

// One file to copy, or one file or directory to link to. `to` is relative to the directory for resources.
export class Copy { from: string; to: string }

// What to copy, for a project directory without a slash at the end.
export function planResources(project: string, resources: Resource[]): Result<Copy[], string> {
  let copies: Copy[] = []
  places: Set<string> := []
  for resource_ of resources {
    if resource_.from.contains("*") { return Failure("The resource \"${resource_.from}\" is a pattern, which is not supported; name its directory") }
    try from := within(resource_.from)
    let to = from
    path := if from == "" then project else "${project}/${from}"
    if !fileExists(path) { return Failure("The resource \"${resource_.from}\" does not exist") }
    if given := resource_.to {
      try directory := within(given)
      to = if isDirectory(path) then directory else joined(directory, from.substring(lastSlash(from) + 1))
    }
    before := copies.length
    addFiles(path, to, copies)
    for index of before..<copies.length {
      if places.has(copies[index].to) { return Failure("Two resources would both be \"${copies[index].to}\"") }
      places.add(copies[index].to)
    }
  }
  return Success(copies)
}

export function copyResources(copies: Copy[], directory: string): Result<none, string> {
  for copy of copies { try copyFile(copy.from, "${directory}/${copy.to}") }
  return Success()
}

function addFiles(from: string, to: string, copies: Copy[]): none {
  if !isDirectory(from) { copies.push(Copy { from, to }); return }
  for name of listFiles(from) {
    // Finder's notes about how a window looks.
    if name != ".DS_Store" { addFiles("${from}/${name}", joined(to, name), copies) }
  }
}

// What to link to while developing, so that changes to resources need no build.
export function planLinks(project: string, resources: Resource[]): Result<Copy[], string> {
  let links: Copy[] = []
  for resource_ of resources {
    try from := within(resource_.from)
    path := "${project}/${from}"
    if resource_.from.contains("*") { return Failure("The resource \"${resource_.from}\" is a pattern, which is not supported; name its directory") }
    if from == "" || !fileExists(path) { return Failure("The resource \"${resource_.from}\" does not exist") }
    if given := resource_.to {
      try directory := within(given)
      if isDirectory(path) { addChildren(path, directory, links) }
      else { links.push(Copy { from: path, to: joined(directory, from.substring(lastSlash(from) + 1)) }) }
    } else { links.push(Copy { from: path, to: from }) }
  }
  // A link to a directory cannot hold other resources: they would end up in the
  // project. Its files get links of their own instead.
  let index = 0
  while index < links.length {
    link := links[index]
    if !isDirectory(link.from) || !links.some((other): bool => other.to.startsWith(link.to + "/")) { index += 1; continue }
    let apart: Copy[] = []
    for other of links { if other.to != link.to || other.from != link.from { apart.push(other) } }
    addChildren(link.from, link.to, apart)
    links = apart
    index = 0
  }
  return Success(links)
}

function addChildren(from: string, to: string, links: Copy[]): none {
  for name of listFiles(from) { links.push(Copy { from: "${from}/${name}", to: joined(to, name) }) }
}

export function placeLinks(links: Copy[], directory: string): none {
  for link of links { replaceLink(link.from, "${directory}/${link.to}") }
}

// A path in its shortest form, which may not lead out of where it starts.
export function within(path: string): Result<string, string> {
  if path.startsWith("/") { return Failure("\"${path}\" in doof.json must be relative to the project") }
  let parts: string[] = []
  for part of path.split("/") {
    if part == "" || part == "." { continue }
    if part != ".." { parts.push(part); continue }
    if parts.length == 0 { return Failure("\"${path}\" in doof.json leads out of the project") }
    _ := parts.pop()
  }
  let result = ""
  for part of parts { result = joined(result, part) }
  return Success(result)
}

function joined(directory: string, name: string): string => if directory == "" then name else "${directory}/${name}"

function lastSlash(path: string): int {
  let index = path.length - 1
  while index >= 0 && path[index] != '/' { index -= 1 }
  return index
}
