import { BlobBuilder } from "std/blob"
import { writeBlob, writeText } from "std/fs"
import { join, tempDirectory } from "std/path"
import { Assert } from "std/assert"

import { Color, Point3, Vec3, glbAssetToSimpleMeshSpecs, loadGlb, loadGltf, parseGlb, parseGltf } from "std/game"

readonly GLB_MAGIC = 1179937895
readonly GLB_JSON = 1313821514
readonly GLB_BIN = 5130562

function isFailure<T, E>(result: Result<T, E>): bool {
  return case result {
    _: Success -> false,
    _: Failure -> true,
  }
}

function approxEqual(actual: double, expected: double): bool {
  delta := if actual > expected then actual - expected else expected - actual
  return delta < 0.00001
}

function assertApprox(actual: double, expected: double, message: string | none = none): none {
  Assert.isTrue(approxEqual(actual, expected), message)
}

function assertVec3Approx(actual: Vec3, expected: Vec3, message: string | none = none): none {
  assertApprox(actual.x, expected.x, message)
  assertApprox(actual.y, expected.y, message)
  assertApprox(actual.z, expected.z, message)
}

function assertPoint3Approx(actual: Point3, expected: Point3, message: string | none = none): none {
  assertApprox(actual.x, expected.x, message)
  assertApprox(actual.y, expected.y, message)
  assertApprox(actual.z, expected.z, message)
}

function paddedText(text: string): readonly byte[] {
  builder := BlobBuilder()
  builder.writeText(text)!
  while builder.length() % 4L != 0L {
    builder.writeByte(32)
  }
  return builder.build()
}

function paddedBin(data: readonly byte[]): readonly byte[] {
  builder := BlobBuilder()
  builder.writeBytes(data)
  while builder.length() % 4L != 0L {
    builder.writeByte(0)
  }
  return builder.build()
}

function buildGlb(json: string, bin: readonly byte[] = []): readonly byte[] {
  jsonBytes := paddedText(json)
  binBytes := paddedBin(bin)
  hasBin := bin.length > 0
  length := 12 + 8 + jsonBytes.length + if hasBin then 8 + binBytes.length else 0

  builder := BlobBuilder()
  builder.writeInt(GLB_MAGIC)
  builder.writeInt(2)
  builder.writeInt(length)
  builder.writeInt(jsonBytes.length)
  builder.writeInt(GLB_JSON)
  builder.writeBytes(jsonBytes)
  if hasBin {
    builder.writeInt(binBytes.length)
    builder.writeInt(GLB_BIN)
    builder.writeBytes(binBytes)
  }
  return builder.build()
}

function trianglePositionBin(): readonly byte[] {
  builder := BlobBuilder()
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  return builder.build()
}

function minimalTriangleJson(bufferLength: int): string {
  return `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bufferLength}}],
    "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],
    "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],
    "meshes":[{"name":"Triangle","primitives":[{"attributes":{"POSITION":0}}]}]
  }`
}

function minimalTriangleGltfJson(bufferLength: int, uri: string): string {
  return `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bufferLength},"uri":"${uri}"}],
    "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],
    "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],
    "meshes":[{"name":"Triangle","primitives":[{"attributes":{"POSITION":0}}]}]
  }`
}

function richTriangleBin(): readonly byte[] {
  builder := BlobBuilder()
  // POSITION
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  // NORMAL
  for normalIndex of 0..<3 {
    normalIndex
    builder.writeFloat(0.0f)
    builder.writeFloat(0.0f)
    builder.writeFloat(-2.0f)
  }
  // TEXCOORD_0
  builder.writeFloat(0.25f)
  builder.writeFloat(0.5f)
  builder.writeFloat(0.75f)
  builder.writeFloat(0.5f)
  builder.writeFloat(0.25f)
  builder.writeFloat(1.0f)
  // COLOR_0
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.5f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.6f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.7f)
  // indices
  builder.writeUnsignedShort(0)
  builder.writeUnsignedShort(1)
  builder.writeUnsignedShort(2)
  return builder.build()
}

function richTriangleJson(bufferLength: int): string {
  return `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bufferLength}}],
    "bufferViews":[
      {"buffer":0,"byteOffset":0,"byteLength":36},
      {"buffer":0,"byteOffset":36,"byteLength":36},
      {"buffer":0,"byteOffset":72,"byteLength":24},
      {"buffer":0,"byteOffset":96,"byteLength":48},
      {"buffer":0,"byteOffset":144,"byteLength":6}
    ],
    "accessors":[
      {"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},
      {"bufferView":1,"componentType":5126,"count":3,"type":"VEC3"},
      {"bufferView":2,"componentType":5126,"count":3,"type":"VEC2"},
      {"bufferView":3,"componentType":5126,"count":3,"type":"VEC4"},
      {"bufferView":4,"componentType":5123,"count":3,"type":"SCALAR"}
    ],
    "meshes":[{"name":"Rich","primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2,"COLOR_0":3},"indices":4}]}]
  }`
}

function animationBin(): readonly byte[] {
  builder := BlobBuilder()
  // input times
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  // translation output
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(10.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  // rotation output: identity to 180 degrees around Y
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(0.0f)
  builder.writeFloat(0.0f)
  // scale output
  builder.writeFloat(1.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(2.0f)
  builder.writeFloat(3.0f)
  builder.writeFloat(4.0f)
  // weights output, two weights per keyframe
  builder.writeFloat(0.1f)
  builder.writeFloat(0.2f)
  builder.writeFloat(0.9f)
  builder.writeFloat(0.4f)
  return builder.build()
}

function animationJson(bufferLength: int, interpolation: string = "LINEAR", targetPath: string = "translation", outputAccessor: int = 1, sparseOutput: bool = false): string {
  sparse := if sparseOutput then `,"sparse":{"count":0}` else ""
  return `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bufferLength}}],
    "bufferViews":[
      {"buffer":0,"byteOffset":0,"byteLength":8},
      {"buffer":0,"byteOffset":8,"byteLength":24},
      {"buffer":0,"byteOffset":32,"byteLength":32},
      {"buffer":0,"byteOffset":64,"byteLength":24},
      {"buffer":0,"byteOffset":88,"byteLength":16}
    ],
    "accessors":[
      {"bufferView":0,"componentType":5126,"count":2,"type":"SCALAR"},
      {"bufferView":1,"componentType":5126,"count":2,"type":"VEC3"${sparse}},
      {"bufferView":2,"componentType":5126,"count":2,"type":"VEC4"},
      {"bufferView":3,"componentType":5126,"count":2,"type":"VEC3"},
      {"bufferView":4,"componentType":5126,"count":4,"type":"SCALAR"}
    ],
    "nodes":[
      {"name":"Root","translation":[1,2,3],"children":[1]},
      {"name":"Animated","translation":[0,1,0],"rotation":[0,0,0,1],"scale":[1,1,1],"weights":[0.1,0.2]}
    ],
    "scenes":[{"nodes":[0]}],
    "animations":[{"name":"Move","samplers":[{"input":0,"output":${outputAccessor},"interpolation":"${interpolation}"}],"channels":[{"sampler":0,"target":{"node":1,"path":"${targetPath}"}}]}]
  }`
}

function fullAnimationJson(bufferLength: int): string {
  return `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bufferLength}}],
    "bufferViews":[
      {"buffer":0,"byteOffset":0,"byteLength":8},
      {"buffer":0,"byteOffset":8,"byteLength":24},
      {"buffer":0,"byteOffset":32,"byteLength":32},
      {"buffer":0,"byteOffset":64,"byteLength":24},
      {"buffer":0,"byteOffset":88,"byteLength":16}
    ],
    "accessors":[
      {"bufferView":0,"componentType":5126,"count":2,"type":"SCALAR"},
      {"bufferView":1,"componentType":5126,"count":2,"type":"VEC3"},
      {"bufferView":2,"componentType":5126,"count":2,"type":"VEC4"},
      {"bufferView":3,"componentType":5126,"count":2,"type":"VEC3"},
      {"bufferView":4,"componentType":5126,"count":4,"type":"SCALAR"}
    ],
    "nodes":[
      {"name":"Root","translation":[1,2,3],"children":[1]},
      {"name":"Animated","translation":[0,1,0],"rotation":[0,0,0,1],"scale":[1,1,1],"weights":[0.1,0.2]}
    ],
    "scenes":[{"nodes":[0]}],
    "animations":[{"name":"Move","samplers":[
      {"input":0,"output":1,"interpolation":"LINEAR"},
      {"input":0,"output":2,"interpolation":"LINEAR"},
      {"input":0,"output":3,"interpolation":"STEP"},
      {"input":0,"output":4,"interpolation":"LINEAR"}
    ],"channels":[
      {"sampler":0,"target":{"node":1,"path":"translation"}},
      {"sampler":1,"target":{"node":1,"path":"rotation"}},
      {"sampler":2,"target":{"node":1,"path":"scale"}},
      {"sampler":3,"target":{"node":1,"path":"weights"}}
    ]}]
  }`
}

export function testParseGlbConvertsMinimalTriangleAndComputesNormals(): none {
  bin := trianglePositionBin()
  asset := parseGlb(buildGlb(minimalTriangleJson(bin.length), bin), "triangle.glb")!
  specs := glbAssetToSimpleMeshSpecs(asset, Color.red)!
  spec := specs[0].spec

  Assert.equal(asset.meshes.length, 1)
  Assert.equal(specs[0].name!, "Triangle")
  Assert.equal(spec.vertexCount(), 3)
  Assert.equal(spec.indexCount(), 3)
  Assert.equal(spec.colors[0].r, 1.0)
  Assert.equal(spec.uvs[0].x, 0.0)
  Assert.equal(spec.normals[0].x, 0.0)
  Assert.equal(spec.normals[0].y, 0.0)
  Assert.equal(spec.normals[0].z, 1.0)
}

export function testParseGlbConvertsIndexedAttributes(): none {
  bin := richTriangleBin()
  asset := parseGlb(buildGlb(richTriangleJson(bin.length), bin), "rich.glb")!
  specs := glbAssetToSimpleMeshSpecs(asset)!
  spec := specs[0].spec

  Assert.equal(spec.vertexCount(), 3)
  Assert.equal(spec.positions[1].x, 1.0)
  Assert.equal(spec.uvs[0].x, 0.25)
  Assert.equal(spec.uvs[2].y, 1.0)
  Assert.equal(spec.colors[0].r, 1.0)
  Assert.equal(spec.colors[0].a, 0.5)
  Assert.equal(spec.colors[1].g, 1.0)
  Assert.equal(spec.normals[0].z, -1.0)
}

export function testParseGlbWarningsStillAllowStaticConversion(): none {
  bin := trianglePositionBin()
  json := `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bin.length},"uri":"external.bin"}],
    "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}],
    "accessors":[
      {"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},
      {"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","sparse":{"count":0}}
    ],
    "samplers":[{"name":"Nearest","magFilter":9728,"minFilter":9728,"wrapS":33071,"wrapT":33071}],
    "images":[{"name":"Atlas","bufferView":0,"mimeType":"image/png"}],
    "textures":[{"name":"Diffuse","sampler":0,"source":0}],
    "materials":[{"name":"Body","pbrMetallicRoughness":{"baseColorFactor":[0.5,0.25,1.0,0.75],"baseColorTexture":{"index":0,"texCoord":1},"metallicFactor":0.1,"roughnessFactor":0.9},"doubleSided":true,"alphaMode":"BLEND"}],
    "animations":[{"name":"Wave","samplers":[{"input":0,"output":1,"interpolation":"STEP"}],"channels":[{"sampler":0,"target":{"node":0,"path":"rotation"}}]}],
    "skins":[{}],
    "meshes":[{"primitives":[
      {"attributes":{"POSITION":0}},
      {"mode":1,"attributes":{"POSITION":0},"material":0,"targets":[{}]}
    ]}]
  }`

  asset := parseGlb(buildGlb(json, bin), "warnings.glb")!
  specs := glbAssetToSimpleMeshSpecs(asset)!

  Assert.equal(specs.length, 1)
  Assert.equal(asset.samplers.length, 1)
  Assert.equal(asset.samplers[0].wrapS, 33071)
  Assert.equal(asset.images.length, 1)
  Assert.equal(asset.images[0].mimeType!, "image/png")
  Assert.equal(asset.textures.length, 1)
  Assert.equal(asset.textures[0].source, 0)
  Assert.equal(asset.materials.length, 1)
  Assert.equal(asset.materials[0].name!, "Body")
  Assert.equal(asset.materials[0].baseColorFactor.r, 0.5)
  Assert.equal(asset.materials[0].baseColorFactor.a, 0.75)
  Assert.equal(asset.materials[0].baseColorTexture!.index, 0)
  Assert.equal(asset.materials[0].baseColorTexture!.texCoord, 1)
  Assert.equal(asset.materials[0].metallicFactor, 0.1)
  Assert.equal(asset.materials[0].roughnessFactor, 0.9)
  Assert.isTrue(asset.materials[0].doubleSided, "expected material double-sided flag to parse")
  Assert.equal(asset.materials[0].alphaMode, "BLEND")
  Assert.equal(asset.animations.length, 1)
  Assert.equal(asset.animations[0].name!, "Wave")
  Assert.equal(asset.animations[0].samplers[0].input, 0)
  Assert.equal(asset.animations[0].samplers[0].output, 1)
  Assert.equal(asset.animations[0].samplers[0].interpolation, "STEP")
  Assert.equal(asset.animations[0].channels[0].sampler, 0)
  Assert.equal(asset.animations[0].channels[0].target.node, 0)
  Assert.equal(asset.animations[0].channels[0].target.path, "rotation")
  Assert.isTrue(asset.warnings.length >= 5, "expected unsupported features to be reported as warnings")
}

export function testLoadGlbReadsFile(): none {
  bin := trianglePositionBin()
  path := join([tempDirectory(), "doof-game-gltf-test.glb"])
  writeBlob(path, buildGlb(minimalTriangleJson(bin.length), bin))!

  asset := loadGlb(path)!
  specs := glbAssetToSimpleMeshSpecs(asset)!

  Assert.equal(specs.length, 1)
  Assert.equal(specs[0].spec.vertexCount(), 3)
}

export function testParseGltfWithSuppliedBinConvertsTriangle(): none {
  bin := trianglePositionBin()
  asset := parseGltf(minimalTriangleJson(bin.length), "triangle.gltf", bin)!
  specs := glbAssetToSimpleMeshSpecs(asset)!

  Assert.equal(specs.length, 1)
  Assert.equal(specs[0].name!, "Triangle")
  Assert.equal(specs[0].spec.vertexCount(), 3)
  Assert.equal(specs[0].spec.positions[1].x, 1.0)
}

export function testLoadGltfReadsAssociatedBinFile(): none {
  bin := trianglePositionBin()
  root := tempDirectory()
  gltfPath := join([root, "doof-game-gltf-test.gltf"])
  binPath := join([root, "doof-game-gltf-test.bin"])
  writeBlob(binPath, bin)!
  writeText(gltfPath, minimalTriangleGltfJson(bin.length, "doof-game-gltf-test.bin"))!

  asset := loadGltf(gltfPath)!
  specs := glbAssetToSimpleMeshSpecs(asset)!

  Assert.equal(specs.length, 1)
  Assert.equal(specs[0].spec.vertexCount(), 3)
}

export function testLoadGltfRejectsMissingBinFile(): none {
  bin := trianglePositionBin()
  path := join([tempDirectory(), "doof-game-gltf-missing-bin.gltf"])
  writeText(path, minimalTriangleGltfJson(bin.length, "missing.bin"))!

  Assert.isTrue(isFailure(loadGltf(path)), "expected missing .bin to fail")
}

export function testParseGltfRejectsUnsupportedBufferLayouts(): none {
  bin := trianglePositionBin()
  multipleBuffersJson := `{
    "asset":{"version":"2.0"},
    "buffers":[
      {"byteLength":${bin.length},"uri":"a.bin"},
      {"byteLength":${bin.length},"uri":"b.bin"}
    ],
    "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36}]
  }`
  Assert.isTrue(isFailure(parseGltf(multipleBuffersJson, "multiple.gltf", bin)), "expected multiple buffers to fail")

  nonZeroBufferJson := `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bin.length},"uri":"triangle.bin"}],
    "bufferViews":[{"buffer":1,"byteOffset":0,"byteLength":36}]
  }`
  Assert.isTrue(isFailure(parseGltf(nonZeroBufferJson, "non-zero-buffer.gltf", bin)), "expected bufferView.buffer != 0 to fail")

  overrunJson := minimalTriangleJson(bin.length + 1)
  Assert.isTrue(isFailure(parseGltf(overrunJson, "overrun.gltf", bin)), "expected short bin to fail")
}

export function testLoadGltfRejectsUnsupportedBufferUri(): none {
  bin := trianglePositionBin()
  dataUriPath := join([tempDirectory(), "doof-game-gltf-data-uri.gltf"])
  writeText(dataUriPath, minimalTriangleGltfJson(bin.length, "data:application/octet-stream;base64,AAAA"))!
  Assert.isTrue(isFailure(loadGltf(dataUriPath)), "expected data URI buffer to fail")

  remoteUriPath := join([tempDirectory(), "doof-game-gltf-remote-uri.gltf"])
  writeText(remoteUriPath, minimalTriangleGltfJson(bin.length, "https://example.test/triangle.bin"))!
  Assert.isTrue(isFailure(loadGltf(remoteUriPath)), "expected remote URI buffer to fail")
}

export function testGltfPoseSamplesAnimationChannelsAndResolvesWorldTransforms(): none {
  bin := animationBin()
  asset := parseGlb(buildGlb(fullAnimationJson(bin.length), bin), "animated.glb")!
  pose := asset.createPose()
  animation := asset.getAnimation()!

  Assert.equal(animation.name!, "Move")
  Assert.equal(animation.duration, 1.0)
  Assert.equal(pose.local.length, 2)
  assertPoint3Approx(pose.local[0].position, Point3(1.0, 2.0, 3.0))
  assertPoint3Approx(pose.local[1].position, Point3(0.0, 1.0, 0.0))
  Assert.equal(pose.weights[1].length, 2)
  assertApprox(pose.weights[1][0], 0.1)
  assertApprox(pose.weights[1][1], 0.2)

  pose.applyLooping(animation, 0.5,)!
  assertPoint3Approx(pose.local[1].position, Point3(5.0, 0.0, 0.0))
  assertApprox(pose.local[1].rotation.qy, 0.70710678)
  assertApprox(pose.local[1].rotation.qw, 0.70710678)
  assertVec3Approx(pose.local[1].scale, Vec3.one, "STEP scale should hold the first keyframe")
  assertApprox(pose.weights[1][0], 0.5)
  assertApprox(pose.weights[1][1], 0.3)

  pose.resolveWorldTransforms()!
  resolved := pose.world[1].transformPoint(Point3(0.0, 0.0, 0.0))
  assertApprox(resolved.x, 6.0)
  assertApprox(resolved.y, 2.0)
  assertApprox(resolved.z, 3.0)

  pose.reset()
  pose.applyLooping(animation, 1.25)!
  assertPoint3Approx(pose.local[1].position, Point3(2.5, 0.0, 0.0), "time should loop past duration")

  pose.reset()
  pose.applyLooping(animation, -0.25)!
  assertPoint3Approx(pose.local[1].position, Point3(7.5, 0.0, 0.0), "negative time should loop from the end")
}

export function testGltfAnimationSamplingFailsFastForUnsupportedData(): none {
  bin := animationBin()

  cubic := parseGlb(buildGlb(animationJson(bin.length, "CUBICSPLINE"), bin), "cubic.glb")!
  Assert.isTrue(isFailure(cubic.createPose().applyLooping((cubic.getAnimation()!), 0.5)), "expected CUBICSPLINE to fail")

  badPath := parseGlb(buildGlb(animationJson(bin.length, "LINEAR", "color"), bin), "bad-path.glb")!
  Assert.isTrue(isFailure(badPath.createPose().applyLooping((badPath.getAnimation()!), 0.5)), "expected unknown target path to fail")

  badOutput := parseGlb(buildGlb(animationJson(bin.length, "LINEAR", "translation", 0), bin), "bad-output.glb")!
  Assert.isTrue(isFailure(badOutput.createPose().applyLooping((badOutput.getAnimation()!), 0.5)), "expected bad output accessor format to fail")

  sparse := parseGlb(buildGlb(animationJson(bin.length, "LINEAR", "translation", 1, true), bin), "sparse.glb")!
  Assert.isTrue(isFailure(sparse.createPose().applyLooping((sparse.getAnimation()!), 0.5)), "expected sparse animation accessor to fail")

  other := parseGlb(buildGlb(animationJson(bin.length), bin), "other.glb")!
  Assert.isTrue(isFailure(other.createPose().applyLooping((sparse.getAnimation()!), 0.5)), "expected animation/pose asset mismatch to fail")
}

export function testParseGlbRejectsMalformedContainers(): none {
  badMagicBuilder := BlobBuilder()
  badMagicBuilder.writeInt(0)
  badMagicBuilder.writeInt(2)
  badMagicBuilder.writeInt(12)
  Assert.isTrue(isFailure(parseGlb(badMagicBuilder.build(), "bad.glb")), "expected bad magic to fail")

  missingJsonBuilder := BlobBuilder()
  missingJsonBuilder.writeInt(GLB_MAGIC)
  missingJsonBuilder.writeInt(2)
  missingJsonBuilder.writeInt(12)
  Assert.isTrue(isFailure(parseGlb(missingJsonBuilder.build(), "missing-json.glb")), "expected missing JSON to fail")

  invalidJson := buildGlb("{", [])
  Assert.isTrue(isFailure(parseGlb(invalidJson, "invalid-json.glb")), "expected invalid JSON to fail")
}

export function testGlbConversionRejectsInvalidAccessorsAndBufferOverruns(): none {
  noSupported := parseGlb(buildGlb(`{"asset":{"version":"2.0"},"meshes":[{"primitives":[{"mode":1}]}]}`))!
  Assert.isTrue(isFailure(glbAssetToSimpleMeshSpecs(noSupported)), "expected no supported primitives to fail")

  bin := trianglePositionBin()
  overrunJson := `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bin.length}}],
    "bufferViews":[{"buffer":0,"byteOffset":24,"byteLength":36}],
    "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"}],
    "meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}]
  }`
  overrun := parseGlb(buildGlb(overrunJson, bin), "overrun.glb")!
  Assert.isTrue(isFailure(glbAssetToSimpleMeshSpecs(overrun)), "expected buffer overrun to fail")
}

function normalizedColorGlb(componentType: int): readonly byte[] {
  builder := BlobBuilder()
  builder.writeBytes(trianglePositionBin())
  short := componentType == 5123
  for value of [65535, 0, 32768, 65535, 0, 65535, 0, 0, 0, 0, 65535, 16384] {
    if short {
      builder.writeUnsignedShort(value)
    } else {
      builder.writeByte(byte(value \ 257))
    }
  }
  bin := builder.build()
  colorLength := bin.length - 36
  json := `{
    "asset":{"version":"2.0"},
    "buffers":[{"byteLength":${bin.length}}],
    "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},
      {"buffer":0,"byteOffset":36,"byteLength":${colorLength}}],
    "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},
      {"bufferView":1,"componentType":${componentType},"normalized":true,"count":3,"type":"VEC4"}],
    "meshes":[{"name":"Tinted","primitives":[{"attributes":{"POSITION":0,"COLOR_0":1}}]}]
  }`
  return buildGlb(json, bin)
}

export function testParseGlbConvertsNormalizedUnsignedColors(): none {
  for componentType of [5121, 5123] {
    asset := parseGlb(normalizedColorGlb(componentType), "tinted.glb")!
    spec := glbAssetToSimpleMeshSpecs(asset)![0].spec
    Assert.equal(asset.warnings.length, 0)
    assertApprox(spec.colors[0].r, 1.0)
    assertApprox(spec.colors[0].g, 0.0)
    Assert.isTrue(spec.colors[0].b > 0.49 && spec.colors[0].b < 0.51)
    assertApprox(spec.colors[1].g, 1.0)
    assertApprox(spec.colors[2].b, 1.0)
    Assert.isTrue(spec.colors[2].a > 0.24 && spec.colors[2].a < 0.26)
  }
}
