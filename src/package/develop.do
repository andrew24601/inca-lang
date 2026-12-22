// The application bundle that `inca build` makes and `inca run` runs. Its
// resources are links, and it is made again only when something in it changed.

import { Project } from "../build/project"
import { copyFile, deleteFile, fileExists, fileStamp, makeDirectory, readFile, removeTree, writeIfChanged } from "../host/host"
import { appProblem, information, makeIcon } from "./app"
import { placeLinks, planLinks, within } from "./resources"

// Returns the path of the program in the bundle.
export function developmentApp(project: Project, program: string, directory: string): Result<string, string> {
  app := project.manifest.app
  if problem := appProblem(app) { return Failure(problem) }
  try links := planLinks(project.directory, project.manifest.resources)
  let icon = ""
  if app.icon != "" {
    try inside := within(app.icon)
    icon = "${project.directory}/${inside}"
    if !fileExists(icon) { return Failure("Cannot find the icon ${icon}") }
  }
  bundle := "${directory}/${app.executable}.app"
  contents := bundle + "/Contents"
  inside := "${contents}/MacOS/${app.executable}"

  let made = information(app)
  if icon != "" { made += "${icon} ${fileStamp(icon)}\n" }
  for link of links { made += "${link.to} ${link.from}\n" }
  // Written last, so that a bundle that was not finished is made again.
  record := directory + "/bundle.txt"
  if readFile(record) != made || !fileExists(bundle) {
    deleteFile(record)
    try removeTree(bundle)
    makeDirectory(contents + "/Resources")
    _ := writeIfChanged(contents + "/Info.plist", information(app))
    _ := writeIfChanged(contents + "/PkgInfo", "APPL????")
    placeLinks(links, contents + "/Resources")
    if icon != "" { try makeIcon(icon, "${contents}/Resources/${app.executable}.icns", directory + "/icon.iconset") }
    _ := writeIfChanged(record, made)
  }
  // A copy, as macOS finds the bundle through the program's own path.
  copied := directory + "/bundle-program.txt"
  stamp := fileStamp(program)
  if readFile(copied) != stamp || !fileExists(inside) {
    try copyFile(program, inside)
    _ := writeIfChanged(copied, stamp)
  }
  return Success(inside)
}
