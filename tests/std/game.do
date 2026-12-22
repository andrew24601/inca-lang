import { Assert } from "std/assert"
import { BlobBuilder, BlobReader } from "std/blob"
import { setInterval } from "std/event"
import { Image, PixelBytes } from "std/image"
import { approxEqual, sqrt } from "std/math"
import { Duration } from "std/time"

import {
  Blend,
  BlendMode,
  Atlas,
  BitmapFont,
  Camera,
  CameraKind,
  Clear,
  ClearKind,
  Color,
  ControllerAxis,
  ControllerButton,
  ControllerSlot,
  ControllerStick,
  CullMode,
  Depth,
  DepthMode,
  GameAppOptions,
  GameApp,
  GameEventKind,
  GameRenderMode,
  GameWindowMode,
  GameSurface,
  Key,
  Mat4,
  Mat3,
  MeshUv,
  MouseButton,
  ParticleConfig,
  ParticleLayer,
  ParticleLayerConfig,
  Point,
  Point3,
  Rect,
  RenderPass,
  Rotation,
  Scene,
  SkyMap,
  SimpleMaterial,
  SimpleModel,
  SimpleModelBatch,
  SimpleMeshBuilder,
  SimpleMeshLighting,
  SimpleMeshSpec,
  Texture,
  Transform,
  UiLayer,
  Vec2,
  Vec3,
  WindingMode,
  RenderPassDescriptor,
  ShaderBuffer,
  ShaderBytesBuilder,
  ShaderDraw,
  ShaderPipeline,
  ShaderPipelineDescriptor,
  ShaderProgram,
  ShaderStages,
  ShaderTextureBinding,
  ShaderTextureSlot,
  ShaderUniformBinding,
  ShaderUniformSlot,
  ShaderVertexAttribute,
  ShaderVertexBufferBinding,
  ShaderVertexFormat,
  ShaderVertexLayout,
  ShaderVertexStepFunction,
  createIcosphereMeshSpec,
  createSphereMeshSpec,
  drawShader,
  drawSimpleModelBatch,
  drawSimpleModel,
  drawSimpleMesh,
  drawEquirectangularSkyMap,
  drawTexturedSimpleMesh,
  gameEventKindFromCode,
  initGameApp,
  keyCode,
  keyFromCode,
  mouseButtonCode,
  mouseButtonFromCode,
  controllerAxisCode,
  controllerAxisFromCode,
  controllerButtonCode,
  controllerButtonFromCode,
  controllerSlotCode,
  controllerSlotFromCode,
} from "std/game"

function assertApprox(actual: double, expected: double, message: string | none = none): none {
  Assert.isTrue(approxEqual(actual, expected), message)
}

function assertVec3Approx(actual: Vec3, expected: Vec3, message: string | none = none): none {
  assertApprox(actual.x, expected.x, message)
  assertApprox(actual.y, expected.y, message)
  assertApprox(actual.z, expected.z, message)
}

function assertPoint3Approx(actual: Point3, expected: Point3): none {
  assertApprox(actual.x, expected.x)
  assertApprox(actual.y, expected.y)
  assertApprox(actual.z, expected.z)
}

function assertReaderFloatApprox(reader: BlobReader, expected: double): none {
  assertApprox(double(reader.readFloat()), expected)
}

export function testShaderBytesBuilderPacksGameTypes(): none {
  bytes := ShaderBytesBuilder()
    .float2(1.0, 2.0)
    .point3(Point3(3.0, 4.0, 5.0))
    .vec3(Vec3.xyz(6.0, 7.0, 8.0))
    .color(Color(0.1, 0.2, 0.3, 0.4))
    .uint32(9L)
    .paddingFloat32()
    .build()

  reader := BlobReader(bytes)
  assertReaderFloatApprox(reader, 1.0)
  assertReaderFloatApprox(reader, 2.0)
  assertReaderFloatApprox(reader, 3.0)
  assertReaderFloatApprox(reader, 4.0)
  assertReaderFloatApprox(reader, 5.0)
  assertReaderFloatApprox(reader, 6.0)
  assertReaderFloatApprox(reader, 7.0)
  assertReaderFloatApprox(reader, 8.0)
  assertReaderFloatApprox(reader, 0.1)
  assertReaderFloatApprox(reader, 0.2)
  assertReaderFloatApprox(reader, 0.3)
  assertReaderFloatApprox(reader, 0.4)
  Assert.equal(reader.readUnsignedInt(), 9L)
  assertReaderFloatApprox(reader, 0.0)
  Assert.equal(reader.remaining(), 0L)
}

function verifyGameAppPanGestureApi(app: GameApp): none {
  app.beginPanGesture(10.0, 20.0)
  app.updatePanGesture(12.0, 24.0)
  app.endPanGesture()
  app.cancelPanInertia()
  app.cancelPanGesture()
}

function verifyGameAppControllerApi(app: GameApp): none {
  connected := app.input.isControllerConnected(ControllerSlot.One)
  queryConnected := app.input.controllers().connected(ControllerSlot.One)
  name := app.input.controllers().name(ControllerSlot.One)
  south := app.controllerButton(ControllerSlot.One, ControllerButton.South)
  leftX := app.controllerAxis(ControllerSlot.One, ControllerAxis.LeftX).withDeadzone(0.15)
  leftStick := app.controllerStick(ControllerSlot.One, ControllerStick.Left).withDeadzone(0.2).invertedY()

  connected
  queryConnected
  name
  south.pressed()
  leftX.value()
  leftStick.x()
}

function subtractPoint3(a: Point3, b: Point3): Point3 {
  return Point3(a.x - b.x, a.y - b.y, a.z - b.z)
}

function crossPoint3(a: Point3, b: Point3): Point3 {
  return Point3(
    a.y * b.z - a.z * b.y,
    a.z * b.x - a.x * b.z,
    a.x * b.y - a.y * b.x,
  )
}

function dotPoint3(a: Point3, b: Point3): double {
  return a.x * b.x + a.y * b.y + a.z * b.z
}

function compileMeshSmoke(surface: GameSurface, pass: RenderPass): none {
  builder := SimpleMeshBuilder()
  a := builder.vertex{
    position: Point3(-0.5, -0.5, 0.0),
    color: Color(0.0, 0.7, 1.0),
  }
  b := builder.vertex{
    position: Point3(0.5, -0.5, 0.0),
    color: Color(0.0, 0.7, 1.0),
  }
  c := builder.vertex{
    position: Point3(0.0, 0.5, 0.0),
    color: Color(0.0, 0.7, 1.0),
  }
  builder.triangle(a, b, c)
  builder.quad{
    a: Point3(-0.25, -0.25, 0.0),
    b: Point3(0.25, -0.25, 0.0),
    c: Point3(0.25, 0.25, 0.0),
    d: Point3(-0.25, 0.25, 0.0),
    color: Color(1.0, 0.3, 0.1),
  }

  mesh := builder.build(surface)
  lighting := SimpleMeshLighting {
    ambient: 0.35,
    directional: 0.65,
    direction: Point3(-0.2, 0.8, 0.4),
  }
  drawSimpleMesh(
    pass,
    mesh,
    Mat4.identity,
    SimpleMaterial { specular: 0.2, shininess: 24.0, fresnel: 0.1 },
    lighting,
  )

  model := SimpleModel(mesh)
  model
    .moveWorldBy(Vec3.xyz(1.0, 2.0, 3.0))
    .rotateLocalY(45.0)
    .scaleBy(0.5)
  drawSimpleModel(pass, model, lighting)
}

function compileTexturedSimpleMeshSmoke(texture: Texture, surface: GameSurface, pass: RenderPass): none {
  builder := SimpleMeshBuilder()
  builder.quad{
    a: Point3(-0.5, -0.5, 0.0),
    b: Point3(0.5, -0.5, 0.0),
    c: Point3(0.5, 0.5, 0.0),
    d: Point3(-0.5, 0.5, 0.0),
    color: Color.white,
    uvA: Point(0.0, 1.0),
    uvB: Point(1.0, 1.0),
    uvC: Point(1.0, 0.0),
    uvD: Point(0.0, 0.0),
  }

  mesh := builder.build(surface)
  lighting := SimpleMeshLighting {
    ambient: 0.45,
    directional: 0.55,
    direction: Point3(0.3, 0.6, 0.7),
  }
  material := SimpleMaterial {
    tint: Color(0.9, 1.0, 1.0, 1.0),
    uvOffset: Vec2.zero,
    uvScale: Vec2.one,
    specular: 0.35,
    shininess: 48.0,
    fresnel: 0.15,
    fresnelPower: 4.0,
  }
  drawTexturedSimpleMesh(pass, mesh, texture, Mat4.identity, material, lighting)
  drawSimpleModel(pass, SimpleModel(mesh, texture).setMaterial(material), lighting)
}

function compileUiLayerSmoke(font: BitmapFont, texture: Texture, surface: GameSurface, pass: RenderPass): none {
  ui := UiLayer(surface)
  ui.addPanel(Rect(16.0, 16.0, 240.0, 124.0), {})
  ui.addLabel("Score 1200", Rect(24.0, 24.0, 220.0, 40.0), {})
  ui.addButton("Start", Rect(24.0, 76.0, 160.0, 44.0), { font }, (): none => {})
  ui.draw(pass)
}

function compileSkyMapSmoke(texture: Texture, pass: RenderPass): none {
  skyMap := SkyMap { texture: texture }
  drawEquirectangularSkyMap(pass, skyMap, 1.0471975512, 1.0)
}

function compileSimpleModelBatchSmoke(texture: Texture, surface: GameSurface, pass: RenderPass): none {
  builder := SimpleMeshBuilder()
  builder.quad{
    a: Point3(0.0, 0.0, 0.0),
    b: Point3(121.0, 0.0, 0.0),
    c: Point3(121.0, 176.0, 0.0),
    d: Point3(0.0, 176.0, 0.0),
    color: Color.white,
    uvA: Point(0.0, 0.0),
    uvB: Point(1.0, 0.0),
    uvC: Point(1.0, 1.0),
    uvD: Point(0.0, 1.0),
  }
  mesh := builder.build(surface)
  batch := SimpleModelBatch {
    surface: surface,
    mesh: mesh,
    texture: texture,
    capacity: 4,
  }
  first := batch.add{
    transform: Transform.identity().withPosition(Point3(80.0, 90.0, 0.0)),
    material: SimpleMaterial {
      whiteBlend: 0.4,
      uvOffset: Vec2.zero,
      uvScale: Vec2.xy(1.0 / 14.0, 1.0 / 4.0),
      specular: 0.25,
      shininess: 32.0,
      fresnel: 0.2,
      fresnelPower: 5.0,
    },
  }
  second := batch.add{
    transform: Transform.identity().withPosition(Point3(220.0, 90.0, 0.0)),
    material: SimpleMaterial {
      tint: Color(1.0, 1.0, 1.0, 0.75),
      uvOffset: Vec2.xy(10.0 / 14.0, 1.0 / 4.0),
      uvScale: Vec2.xy(1.0 / 14.0, 1.0 / 4.0),
    },
  }
  first.moveWorldBy(Vec3.xyz(1.0, 0.0, 0.0))
  first.setMaterial(SimpleMaterial { whiteBlend: 0.6, uvScale: Vec2.xy(1.0 / 14.0, 1.0 / 4.0) })
  Assert.equal(first.material().whiteBlend, 0.6)
  second.remove()

  Assert.equal(batch.count(), 1)
  Assert.isFalse(second.isLive())
  drawSimpleModelBatch(
    pass,
    batch,
    SimpleMeshLighting {
      ambient: 0.3,
      directional: 0.7,
      direction: Point3(0.0, 1.0, 0.5),
    },
  )

  scene := Scene {}
  scene.addSimpleModel(SimpleModel(mesh))
  scene.addSimpleModelBatch(batch)
  scene.draw(pass)
}

function compileParticleLayerSmoke(surface: GameSurface, pass: RenderPass): none {
  particles := ParticleLayer(surface, ParticleLayerConfig { capacity: 8 })
  particles.emit(
    ParticleConfig {
      count: 3,
      x: 40.0,
      y: 50.0,
      minSpeed: 12.0,
      maxSpeed: 24.0,
      lifetime: 1.0,
      size: 5.0,
      color: Color(1.0, 0.8, 0.2, 1.0),
    },
  )
  particles.update(0.016)
  particles.draw(pass)
}

function customShaderSource(): string {
  return "#include <metal_stdlib>\n" +
    "using namespace metal;\n" +
    "struct VertexIn { float2 position [[attribute(0)]]; float4 color [[attribute(1)]]; };\n" +
    "struct VertexOut { float4 position [[position]]; float4 color; };\n" +
    "vertex VertexOut shader_vertex(VertexIn in [[stage_in]]) {\n" +
    "  VertexOut out;\n" +
    "  out.position = float4(in.position, 0.0, 1.0);\n" +
    "  out.color = in.color;\n" +
    "  return out;\n" +
    "}\n" +
    "fragment float4 shader_fragment(VertexOut in [[stage_in]], constant float4& tint [[buffer(0)]], texture2d<float> tex [[texture(0)]], sampler textureSampler [[sampler(0)]]) {\n" +
    "  return in.color * tint * tex.sample(textureSampler, float2(0.5, 0.5));\n" +
    "}\n"
}

function writeShaderVertex(builder: BlobBuilder, x: float, y: float, r: float, g: float, b: float, a: float): none {
  builder.writeFloat(x)
  builder.writeFloat(y)
  builder.writeFloat(r)
  builder.writeFloat(g)
  builder.writeFloat(b)
  builder.writeFloat(a)
}

function shaderVertexBytes(): readonly byte[] {
  builder := BlobBuilder {}
  writeShaderVertex(builder, -0.6f, -0.6f, 1.0f, 0.0f, 0.0f, 1.0f)
  writeShaderVertex(builder, 0.6f, -0.6f, 0.0f, 1.0f, 0.0f, 1.0f)
  writeShaderVertex(builder, 0.0f, 0.6f, 0.0f, 0.0f, 1.0f, 1.0f)
  return builder.build()
}

function shaderIndexBytes(): readonly byte[] {
  builder := BlobBuilder {}
  builder.writeUnsignedInt(0L)
  builder.writeUnsignedInt(1L)
  builder.writeUnsignedInt(2L)
  return builder.build()
}

function shaderTintBytes(): readonly byte[] {
  builder := BlobBuilder {}
  builder.writeFloat(1.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(1.0f)
  builder.writeFloat(1.0f)
  return builder.build()
}

function instancedShaderSource(): string {
  return "#include <metal_stdlib>\n" +
    "using namespace metal;\n" +
    "struct VertexIn { float2 position [[attribute(0)]]; float4 color [[attribute(1)]]; float2 offset [[attribute(2)]]; float4 instanceColor [[attribute(3)]]; };\n" +
    "struct VertexOut { float4 position [[position]]; float4 color; };\n" +
    "vertex VertexOut shader_vertex(VertexIn in [[stage_in]]) {\n" +
    "  VertexOut out;\n" +
    "  out.position = float4(in.position + in.offset, 0.0, 1.0);\n" +
    "  out.color = in.color * in.instanceColor;\n" +
    "  return out;\n" +
    "}\n" +
    "fragment float4 shader_fragment(VertexOut in [[stage_in]]) {\n" +
    "  return in.color;\n" +
    "}\n"
}

function createShaderPipeline(surface: GameSurface): ShaderPipeline {
  return ShaderPipeline(
    surface,
    ShaderPipelineDescriptor {
      program: ShaderProgram {
        vertexSource: customShaderSource(),
        vertexFunction: "shader_vertex",
        fragmentFunction: "shader_fragment",
      },
      attributes: [
        ShaderVertexAttribute {
          attribute: 0,
          buffer: 0,
          offset: 0,
          format: ShaderVertexFormat.Float2,
        },
        ShaderVertexAttribute {
          attribute: 1,
          buffer: 0,
          offset: 8,
          format: ShaderVertexFormat.Float4,
        },
      ],
      layouts: [
        ShaderVertexLayout {
          buffer: 0,
          stride: 24,
        },
      ],
      uniforms: [ShaderUniformSlot { name: "Tint", index: 0, stages: ShaderStages.Fragment }],
      textures: [ShaderTextureSlot { name: "tex", index: 0 }],
    },
  )!
}

function shaderInstanceBytes(): readonly byte[] {
  builder := BlobBuilder {}
  builder.writeFloat(-0.2f); builder.writeFloat(0.0f)
  builder.writeFloat(1.0f); builder.writeFloat(0.7f); builder.writeFloat(0.7f); builder.writeFloat(1.0f)
  builder.writeFloat(0.2f); builder.writeFloat(0.0f)
  builder.writeFloat(0.7f); builder.writeFloat(0.7f); builder.writeFloat(1.0f); builder.writeFloat(1.0f)
  return builder.build()
}

function createInstancedShaderPipeline(surface: GameSurface): ShaderPipeline {
  return ShaderPipeline(
    surface,
    ShaderPipelineDescriptor {
      program: ShaderProgram {
        vertexSource: instancedShaderSource(),
        vertexFunction: "shader_vertex",
        fragmentFunction: "shader_fragment",
      },
      attributes: [
        ShaderVertexAttribute {
          attribute: 0,
          buffer: 0,
          offset: 0,
          format: ShaderVertexFormat.Float2,
        },
        ShaderVertexAttribute {
          attribute: 1,
          buffer: 0,
          offset: 8,
          format: ShaderVertexFormat.Float4,
        },
        ShaderVertexAttribute {
          attribute: 2,
          buffer: 1,
          offset: 0,
          format: ShaderVertexFormat.Float2,
        },
        ShaderVertexAttribute {
          attribute: 3,
          buffer: 1,
          offset: 8,
          format: ShaderVertexFormat.Float4,
        },
      ],
      layouts: [
        ShaderVertexLayout {
          buffer: 0,
          stride: 24,
        },
        ShaderVertexLayout {
          buffer: 1,
          stride: 24,
          stepFunction: ShaderVertexStepFunction.PerInstance,
        },
      ],
    },
  )!
}

function assertShaderDrawFailure(result: Result<none, string>): none {
  case result {
    s: Success -> Assert.isTrue(false, "expected shader draw to fail")
    f: Failure -> Assert.isTrue(f.error.length > 0)
  }
}

function assertShaderPipelineFailure(result: Result<ShaderPipeline, string>): none {
  case result {
    s: Success -> Assert.isTrue(false, "expected shader pipeline creation to fail")
    f: Failure -> Assert.isTrue(f.error.length > 0)
  }
}

function compileShaderSmoke(texture: Texture, surface: GameSurface, pass: RenderPass): none {
  pipeline := createShaderPipeline(surface)
  vertexBuffer := ShaderBuffer.create(surface, shaderVertexBytes())!
  instanceBuffer := ShaderBuffer.create(surface, shaderInstanceBytes())!
  indexBuffer := ShaderBuffer.create(surface, shaderIndexBytes())!
  tintBuffer := ShaderBuffer.allocate(surface, 16)!
  tintBuffer.update(shaderTintBytes())!
  tint := ShaderUniformBinding { name: "Tint", bytes: shaderTintBytes() }
  bufferedTint := ShaderUniformBinding { name: "Tint", buffer: tintBuffer }

  drawShader(
    pass,
    ShaderDraw {
      pipeline,
      vertexBuffers: [
        ShaderVertexBufferBinding {
          index: 0,
          buffer: vertexBuffer,
        },
      ],
      vertexCount: 3,
      uniforms: [tint],
      textures: [ShaderTextureBinding { name: "tex", texture }],
    },
  )!

  drawShader(
    pass,
    ShaderDraw {
      pipeline,
      vertexBuffers: [
        ShaderVertexBufferBinding {
          index: 0,
          buffer: vertexBuffer,
        },
      ],
      indexBuffer,
      indexCount: 3,
      uniforms: [bufferedTint],
      textures: [ShaderTextureBinding { name: "tex", texture }],
    },
  )!

  instancedPipeline := createInstancedShaderPipeline(surface)
  drawShader(
    pass,
    ShaderDraw {
      pipeline: instancedPipeline,
      vertexBuffers: [
        ShaderVertexBufferBinding {
          index: 0,
          buffer: vertexBuffer,
        },
        ShaderVertexBufferBinding {
          index: 1,
          buffer: instanceBuffer,
        },
      ],
      vertexCount: 3,
      instanceCount: 2,
    },
  )!

  emptyPipeline := ShaderPipeline(
    surface,
    ShaderPipelineDescriptor {
      program: ShaderProgram {
        vertexSource: "",
        vertexFunction: "shader_vertex",
        fragmentFunction: "shader_fragment",
      },
      attributes: [],
      layouts: [],
    },
  )
  assertShaderPipelineFailure(emptyPipeline)

  missingFunction := ShaderPipeline(
    surface,
    ShaderPipelineDescriptor {
      program: ShaderProgram {
        vertexSource: customShaderSource(),
        vertexFunction: "",
        fragmentFunction: "shader_fragment",
      },
      attributes: [],
      layouts: [ShaderVertexLayout { stride: 24 }],
    },
  )
  assertShaderPipelineFailure(missingFunction)

  invalidLayout := ShaderPipeline(
    surface,
    ShaderPipelineDescriptor {
      program: ShaderProgram {
        vertexSource: customShaderSource(),
        vertexFunction: "shader_vertex",
        fragmentFunction: "shader_fragment",
      },
      attributes: [],
      layouts: [ShaderVertexLayout { stride: 0 }],
    },
  )
  assertShaderPipelineFailure(invalidLayout)

  invalidStepRate := ShaderPipeline(
    surface,
    ShaderPipelineDescriptor {
      program: ShaderProgram {
        vertexSource: customShaderSource(),
        vertexFunction: "shader_vertex",
        fragmentFunction: "shader_fragment",
      },
      attributes: [],
      layouts: [ShaderVertexLayout { stride: 24, stepRate: 0 }],
    },
  )
  assertShaderPipelineFailure(invalidStepRate)

  badIndexBuffer := ShaderBuffer.create(surface, [0, 1, 2])!
  badIndexDraw := drawShader(
    pass,
    ShaderDraw {
      pipeline,
      vertexBuffers: [
        ShaderVertexBufferBinding {
          index: 0,
          buffer: vertexBuffer,
        },
      ],
      indexBuffer: badIndexBuffer,
      indexCount: 1,
    },
  )
  assertShaderDrawFailure(badIndexDraw)

  badInstanceDraw := drawShader(
    pass,
    ShaderDraw {
      pipeline,
      vertexBuffers: [
        ShaderVertexBufferBinding {
          index: 0,
          buffer: vertexBuffer,
        },
      ],
      vertexCount: 3,
      instanceCount: 0,
    },
  )
  assertShaderDrawFailure(badInstanceDraw)
}

function compileGameAppSmoke(): Result<none, string> {
  app := initGameApp{ title: "Doof Game Smoke" }
  Assert.equal(app.renderMode, GameRenderMode.Continuous)
  requestedApp := initGameApp{ title: "Doof Game Requested Smoke", renderMode: GameRenderMode.Requested }
  Assert.equal(requestedApp.renderMode, GameRenderMode.Requested)
  windowedApp := initGameApp{
    title: "Doof Game Windowed Smoke",
    options: GameAppOptions {
      windowMode: GameWindowMode.Windowed,
      windowWidth: 800,
      windowHeight: 600,
    },
  }
  Assert.equal(windowedApp.options.windowMode, GameWindowMode.Windowed)
  Assert.equal(windowedApp.options.windowWidth, 800)
  Assert.equal(windowedApp.options.windowHeight, 600)
  inMemoryPixels := PixelBytes(1, 1, [255, 255, 255, 255])
  inMemoryImage := Image.fromPixelBytes(inMemoryPixels)!
  inMemoryTexture := app.createTexture(inMemoryImage)!
  pixelTexture := app.createTextureFromPixels(inMemoryPixels)!
  Assert.equal(inMemoryTexture.pixelWidth(), 1)
  Assert.equal(inMemoryTexture.pixelHeight(), 1)
  Assert.equal(pixelTexture.pixelWidth(), 1)
  let held = false

  verifyGameAppPanGestureApi(app)
  verifyGameAppControllerApi(app)

  simulationTimer := setInterval{
    interval: Duration.ofMillis(16L),
    handler: (): none => {
      held = app.input.isKeyDown(Key.Space)
      app.requestRender()
    },
  }

  heartbeatTimer := setInterval{
    interval: Duration.ofMillis(250L),
    handler: (): none => {},
  }

  app.key(Key.Escape).onPressed((): none => app.stop())

  app.onEvent((event): none => {
    if event.kind() == GameEventKind.CloseRequested {
      app.stop()
    }
  })

  app.onRender((renderer): none => {
    rendererTexture := renderer.createTexture(inMemoryImage)!
    rendererPixelTexture := renderer.createTextureFromPixels(inMemoryPixels)!
    depthTexture := renderer.createDepthTexture(64, 64)!
    Assert.equal(rendererTexture.pixelWidth(), 1)
    Assert.equal(rendererPixelTexture.pixelWidth(), 1)
    Assert.equal(depthTexture.pixelWidth(), 64)
    Assert.equal(depthTexture.pixelHeight(), 64)
    surface := app.surface
    renderer.depthPass(
      depthTexture,
      RenderPassDescriptor {
        camera: Camera.orthographic(-1.0, 1.0, -1.0, 1.0, 0.1, 10.0),
        clear: Clear.depth(1.0),
        depth: Depth.readWrite(),
        blend: Blend.opaque(),
        cull: CullMode.Back,
      },
      (pass): none => {
        Assert.isFalse(pass.hasColorAttachment())
        Assert.isTrue(pass.hasDepthAttachment())
        compileMeshSmoke(surface, pass)
      },
    )
    renderer.pass(
      RenderPassDescriptor {
        clear: Clear.colorDepth(Color.black, 1.0),
        depth: Depth.readWrite(),
        blend: Blend.opaque(),
      },
      (pass): none => {
        passSurface := pass.surface()
        surfaceWidth := passSurface.width()
        surfaceHeight := passSurface.height()
        Assert.isTrue(surfaceWidth > 0.0)
        Assert.isTrue(surfaceHeight > 0.0)
        perspectiveMatrix := Camera
          .perspective(1.5707963267948966, 0.1, 100.0)
          .withView(Mat4.scale(2.0, 3.0, 1.0))
          .matrix(passSurface)
        assertApprox(perspectiveMatrix.m00, (surfaceHeight / surfaceWidth) * 2.0)
        assertApprox(perspectiveMatrix.m11, 3.0)
        encoderHandle := pass.metalRenderCommandEncoderHandle()
        deviceHandle := pass.metalDeviceHandle()
        blendCode := pass.nativeBlendModeCode()
        hasColor := pass.hasColorAttachment()
        hasDepth := pass.hasDepthAttachment()
        Assert.isTrue(hasColor)
        Assert.isTrue(hasDepth)
        topLeft := pass.camera().project(passSurface, Point3(0.0, 0.0, 0.0))
        bottomRight := pass.camera().project(passSurface, Point3(surfaceWidth, surfaceHeight, 0.0))
        assertApprox(topLeft.x, -1.0)
        assertApprox(topLeft.y, 1.0)
        assertApprox(bottomRight.x, 1.0)
        assertApprox(bottomRight.y, -1.0)
        projected := pass.camera().project(passSurface, Point3(10.0, 20.0, 0.0))
        matrixProjected := pass.camera().matrix(passSurface).transformPoint(Point3(10.0, 20.0, 0.0))
        Assert.isTrue(approxEqual(projected.x, matrixProjected.x))
        Assert.isTrue(approxEqual(projected.y, matrixProjected.y))
        Assert.isTrue(approxEqual(projected.z, matrixProjected.z))
        Assert.isTrue(approxEqual(projected.w, matrixProjected.w))
        compileMeshSmoke(passSurface, pass)
        compileTexturedSimpleMeshSmoke(inMemoryTexture, passSurface, pass)
        compileSimpleModelBatchSmoke(inMemoryTexture, passSurface, pass)
        compileParticleLayerSmoke(passSurface, pass)
        compileShaderSmoke(inMemoryTexture, passSurface, pass)
      },
    )
    renderer.pass(
      RenderPassDescriptor {
        clear: Clear.disabled(),
        depth: Depth.readOnly(),
        blend: Blend.alpha(),
      },
      (pass): none => {
        passCamera := pass.camera()
        commandBufferHandle := pass.metalCommandBufferHandle()
      },
    )
  })

  return app.run()
}

export function testKeyCodeRoundTripsCommonKeys(): none {
  Assert.equal(keyFromCode(keyCode(Key.A)), Key.A)
  Assert.equal(keyFromCode(keyCode(Key.Z)), Key.Z)
  Assert.equal(keyFromCode(keyCode(Key.Digit0)), Key.Digit0)
  Assert.equal(keyFromCode(keyCode(Key.Digit9)), Key.Digit9)
  Assert.equal(keyFromCode(keyCode(Key.ArrowLeft)), Key.ArrowLeft)
  Assert.equal(keyFromCode(keyCode(Key.ArrowRight)), Key.ArrowRight)
  Assert.equal(keyFromCode(keyCode(Key.ArrowUp)), Key.ArrowUp)
  Assert.equal(keyFromCode(keyCode(Key.ArrowDown)), Key.ArrowDown)
  Assert.equal(keyFromCode(keyCode(Key.Escape)), Key.Escape)
  Assert.equal(keyFromCode(keyCode(Key.Enter)), Key.Enter)
  Assert.equal(keyFromCode(keyCode(Key.Space)), Key.Space)
  Assert.equal(keyFromCode(keyCode(Key.Backspace)), Key.Backspace)
  Assert.equal(keyFromCode(keyCode(Key.Tab)), Key.Tab)
  Assert.equal(keyFromCode(keyCode(Key.Shift)), Key.Shift)
  Assert.equal(keyFromCode(keyCode(Key.Control)), Key.Control)
  Assert.equal(keyFromCode(keyCode(Key.Option)), Key.Option)
  Assert.equal(keyFromCode(keyCode(Key.Command)), Key.Command)
  Assert.equal(keyFromCode(keyCode(Key.F1)), Key.F1)
  Assert.equal(keyFromCode(keyCode(Key.F12)), Key.F12)
}

export function testUnknownKeyCodeMapsToUnknown(): none {
  Assert.equal(keyCode(Key.Unknown), 0)
  Assert.equal(keyFromCode(-1), Key.Unknown)
  Assert.equal(keyFromCode(999), Key.Unknown)
}

export function testMouseButtonCodeRoundTrips(): none {
  Assert.equal(mouseButtonFromCode(mouseButtonCode(MouseButton.Left)), MouseButton.Left)
  Assert.equal(mouseButtonFromCode(mouseButtonCode(MouseButton.Right)), MouseButton.Right)
  Assert.equal(mouseButtonFromCode(mouseButtonCode(MouseButton.Middle)), MouseButton.Middle)
  Assert.equal(mouseButtonFromCode(mouseButtonCode(MouseButton.Other)), MouseButton.Other)
  Assert.equal(mouseButtonFromCode(999), MouseButton.Other)
}

export function testControllerCodeRoundTrips(): none {
  Assert.equal(controllerSlotFromCode(controllerSlotCode(ControllerSlot.One)), ControllerSlot.One)
  Assert.equal(controllerSlotFromCode(controllerSlotCode(ControllerSlot.Four)), ControllerSlot.Four)
  Assert.equal(controllerButtonFromCode(controllerButtonCode(ControllerButton.South)), ControllerButton.South)
  Assert.equal(controllerButtonFromCode(controllerButtonCode(ControllerButton.North)), ControllerButton.North)
  Assert.equal(controllerButtonFromCode(controllerButtonCode(ControllerButton.DPadRight)), ControllerButton.DPadRight)
  Assert.equal(controllerAxisFromCode(controllerAxisCode(ControllerAxis.LeftX)), ControllerAxis.LeftX)
  Assert.equal(controllerAxisFromCode(controllerAxisCode(ControllerAxis.RightTrigger)), ControllerAxis.RightTrigger)
}

export function testUnknownControllerCodesMapToSafeDefaults(): none {
  Assert.equal(controllerSlotFromCode(999), ControllerSlot.One)
  Assert.equal(controllerButtonFromCode(999), ControllerButton.South)
  Assert.equal(controllerAxisFromCode(999), ControllerAxis.LeftX)
}

export function testGameEventKindMapping(): none {
  Assert.equal(gameEventKindFromCode(0), GameEventKind.CloseRequested)
  Assert.equal(gameEventKindFromCode(1), GameEventKind.Resized)
  Assert.equal(gameEventKindFromCode(2), GameEventKind.KeyDown)
  Assert.equal(gameEventKindFromCode(3), GameEventKind.KeyUp)
  Assert.equal(gameEventKindFromCode(4), GameEventKind.MouseDown)
  Assert.equal(gameEventKindFromCode(5), GameEventKind.MouseUp)
  Assert.equal(gameEventKindFromCode(6), GameEventKind.MouseMove)
  Assert.equal(gameEventKindFromCode(7), GameEventKind.Scroll)
  Assert.equal(gameEventKindFromCode(8), GameEventKind.DoubleTap)
  Assert.equal(gameEventKindFromCode(9), GameEventKind.Magnify)
  Assert.equal(gameEventKindFromCode(10), GameEventKind.Pan)
  Assert.equal(gameEventKindFromCode(11), GameEventKind.ControllerConnected)
  Assert.equal(gameEventKindFromCode(12), GameEventKind.ControllerDisconnected)
}

export function testRenderPassDescriptorDefaults(): none {
  desc := RenderPassDescriptor {}

  Assert.equal(desc.camera.kind, CameraKind.Screen)
  Assert.equal(desc.clear.kind, ClearKind.None)
  Assert.equal(desc.clear.depthValue, 1.0)
  Assert.equal(desc.depth.mode, DepthMode.Disabled)
  Assert.equal(desc.blend.mode, BlendMode.Opaque)
  Assert.equal(desc.winding, WindingMode.CounterClockwise)
  Assert.equal(desc.cull, CullMode.None)
}

export function testCameraHelpersBuildExpectedKinds(): none {
  Assert.equal(Camera.screen().kind, CameraKind.Screen)
  Assert.equal(Camera.identity().kind, CameraKind.Identity)
  Assert.equal(Camera.orthographic(-1.0, 1.0, -1.0, 1.0).kind, CameraKind.Orthographic)
  Assert.equal(Camera.perspective(1.0, 0.1, 100.0).kind, CameraKind.Perspective)
}

export function testCameraLookAtPointsForwardAtTarget(): none {
  camera := Camera
    .perspective(1.0, 0.1, 100.0)
    .withPosition(Point3(2.0, 3.0, 4.0))
    .lookAt(Point3(2.0, 3.0, -6.0))

  assertVec3Approx(camera.transform.rotation.apply(Vec3.forward), Vec3.forward)
  Assert.equal(camera.transform.position.z, 4.0)

  angled := Camera
    .identity()
    .withPosition(Point3(0.0, 0.0, 0.0))
    .lookAt(Point3(-2.0, 0.0, -2.0))
  expected := Vec3.toNormalized(-2.0, 0.0, -2.0)

  assertVec3Approx(angled.transform.rotation.apply(Vec3.forward), expected)
}

export function testMat4IdentityTranslationAndScale(): none {
  point := Point3(1.0, 2.0, 3.0)
  moved := Mat4.translation(4.0, 5.0, 6.0).transformPoint(point)
  scaled := Mat4.scale(2.0, 3.0, 4.0).transformPoint(point)
  combined := Mat4.translation(4.0, 5.0, 6.0).multiply(Mat4.scale(2.0, 3.0, 4.0)).transformPoint(point)

  Assert.equal(Mat4.identity.transformPoint(point).x, 1.0)
  Assert.equal(moved.x, 5.0)
  Assert.equal(moved.y, 7.0)
  Assert.equal(moved.z, 9.0)
  Assert.equal(scaled.x, 2.0)
  Assert.equal(scaled.y, 6.0)
  Assert.equal(scaled.z, 12.0)
  Assert.equal(combined.x, 6.0)
  Assert.equal(combined.y, 11.0)
  Assert.equal(combined.z, 18.0)
  Assert.equal(combined.w, 1.0)
}

export function testMat4Rotations(): none {
  quarterTurn := 1.5707963267948966

  rotatedX := Mat4.rotationX(quarterTurn).transformPoint(Point3(0.0, 1.0, 0.0))
  rotatedY := Mat4.rotationY(quarterTurn).transformPoint(Point3(0.0, 0.0, 1.0))
  rotatedZ := Mat4.rotationZ(quarterTurn).transformPoint(Point3(1.0, 0.0, 0.0))

  Assert.isTrue(approxEqual(rotatedX.y, 0.0))
  Assert.isTrue(approxEqual(rotatedX.z, 1.0))
  Assert.isTrue(approxEqual(rotatedY.x, 1.0))
  Assert.isTrue(approxEqual(rotatedY.z, 0.0))
  Assert.isTrue(approxEqual(rotatedZ.x, 0.0))
  Assert.isTrue(approxEqual(rotatedZ.y, 1.0))
}

export function testMat4OrthographicMapsBoundsToClipSpace(): none {
  matrix := Mat4.orthographic(10.0, 30.0, 20.0, 60.0, -1.0, 1.0)
  bottomLeft := matrix.transformPoint(Point3(10.0, 20.0, 0.0))
  topRight := matrix.transformPoint(Point3(30.0, 60.0, 0.0))

  Assert.isTrue(approxEqual(bottomLeft.x, -1.0))
  Assert.isTrue(approxEqual(bottomLeft.y, -1.0))
  Assert.isTrue(approxEqual(topRight.x, 1.0))
  Assert.isTrue(approxEqual(topRight.y, 1.0))
  Assert.equal(bottomLeft.w, 1.0)
}

export function testMat4PerspectiveProducesPerspectiveDivideW(): none {
  matrix := Mat4.perspective(1.5707963267948966, 1.0, 1.0, 10.0)
  projected := matrix.transformPoint(Point3(0.0, 0.0, -5.0))

  Assert.isTrue(approxEqual(projected.x, 0.0))
  Assert.isTrue(approxEqual(projected.y, 0.0))
  Assert.equal(projected.w, 5.0)
}

export function testMat4InverseRestoresTransformedPoint(): none {
  matrix := Mat4
    .translation(3.0, -2.0, 5.0)
    .multiply(Mat4.rotationY(0.35))
    .multiply(Mat4.scale(2.0, 3.0, 4.0))
  point := Point3(7.0, 11.0, -13.0)
  transformed := matrix.projectPoint(point)
  restored := matrix.inverse().projectPoint(transformed)
  identity := matrix.multiply(matrix.inverse())
  identityPoint := identity.projectPoint(point)

  assertPoint3Approx(restored, point)
  assertPoint3Approx(identityPoint, point)
}

export function testMat4NormalMatrixUsesInverseTranspose(): none {
  matrix := Mat4
    .rotationY(0.35)
    .multiply(Mat4.scale(2.0, 3.0, 4.0))
  normalMatrix := matrix.toNormalMat3()
  expected := Transform {
    position: Point3(0.0, 0.0, 0.0),
    rotation: Rotation.y(20.05352282957881),
    scale: Vec3.xyz(2.0, 3.0, 4.0),
  }.toNormalMat3()

  assertApprox(normalMatrix.m00, expected.m00)
  assertApprox(normalMatrix.m01, expected.m01)
  assertApprox(normalMatrix.m02, expected.m02)
  assertApprox(normalMatrix.m10, expected.m10)
  assertApprox(normalMatrix.m11, expected.m11)
  assertApprox(normalMatrix.m12, expected.m12)
  assertApprox(normalMatrix.m20, expected.m20)
  assertApprox(normalMatrix.m21, expected.m21)
  assertApprox(normalMatrix.m22, expected.m22)
  assertVec3Approx(normalMatrix.transformVector(Vec3.zAxis).normalized(), expected.transformVector(Vec3.zAxis).normalized())
}

export function testMat4ProjectPointDividesByClipW(): none {
  matrix := Mat4.perspective(1.5707963267948966, 1.0, 1.0, 10.0)
  projected := matrix.projectPoint(Point3(2.0, 4.0, -5.0))

  Assert.isTrue(approxEqual(projected.x, 0.4))
  Assert.isTrue(approxEqual(projected.y, 0.8))
}

export function testVec3Helpers(): none {
  value := Vec3.xyz(3.0, 4.0, 0.0)
  unit := value.normalized()
  cross := Vec3.right.cross(Vec3.up)

  Assert.equal(value.length(), 5.0)
  assertVec3Approx(unit, Vec3.xyz(0.6, 0.8, 0.0))
  assertVec3Approx(cross, Vec3.back)
  Assert.equal(Vec3.fromPoint(Point3(1.0, 2.0, 3.0)).z, 3.0)
}

export function testRotationCompositionInverseAndSlerp(): none {
  yaw := Rotation.y(90.0)
  pitch := Rotation.x(90.0)
  yawThenPitch := yaw.andThen(pitch)
  pitchThenYaw := pitch.andThen(yaw)
  forward := yawThenPitch.apply(Vec3.forward)
  manualForward := pitch.apply(yaw.apply(Vec3.forward))
  original := yawThenPitch.inverse().apply(forward)
  halfway := Rotation.slerp(Rotation.identity, yaw, 0.5).apply(Vec3.forward)

  assertVec3Approx(Rotation.x(90.0).apply(Vec3.forward), Vec3.up)
  assertVec3Approx(Rotation.x(90.0).apply(Vec3.forward), Rotation.axisAngle(Vec3.xAxis, 90.0).apply(Vec3.forward))
  assertVec3Approx(forward, manualForward, "andThen should match applying this rotation, then the next rotation")
  assertVec3Approx(forward, Vec3.left, "yaw then world-space pitch leaves the left vector on the X axis")
  assertVec3Approx(original, Vec3.forward, "applying the inverse rotation should return to the original vector")
  Assert.isFalse(approxEqual(yawThenPitch.apply(Vec3.forward).y, pitchThenYaw.apply(Vec3.forward).y), "order of composition should matter")
  assertApprox(halfway.x, -0.7071067811865476)
  assertApprox(halfway.z, -0.7071067811865476)
}

export function testRotationLookAtAndEuler(): none {
  aim := Rotation.lookAt{ direction: Vec3.forward, up: Vec3.up }
  euler := Rotation.euler{
    yaw: 90.0,
    pitch: 0.0,
    roll: 0.0
  }
  free := Rotation.axisAngle(Vec3.toNormalized(1.0, 1.0, 0.0), 30.0)

  assertVec3Approx(aim.apply(Vec3.forward), Vec3.forward)
  assertVec3Approx(euler.apply(Vec3.forward), Vec3.left)
  Assert.isTrue(approxEqual(free.apply(Vec3.forward).length(), 1.0))
}

export function testTransformReplacementRelativeMotionAndMatrices(): none {
  t1 := Transform {
    position: Point3(0.0, 0.0, -4.0),
    rotation: Rotation.y(90.0),
    scale: Vec3.one,
  }
  t2 := t1
    .withPosition(Point3(2.0, 0.0, -4.0))
    .withRotation(Rotation.identity)
    .withScale(Vec3.xyz(2.0, 2.0, 2.0))
  t3 := t1
    .movedBy(Vec3.xyz(0.0, 1.0, 0.0))
    .rotatedLocalY(15.0)
    .scaledBy(1.5)
  localMove := t1.movedLocalBy(Vec3.forward.times(2.0))
  worldMove := t1.movedWorldBy(Vec3.forward.times(2.0))
  worldPoint := t1.applyPoint(Point3(0.0, 0.0, -1.0))
  worldVector := t1.applyVector(Vec3.forward)
  localPitch := t1.rotatedLocalX(90.0).applyVector(Vec3.forward)
  worldPitch := t1.rotatedWorldX(90.0).applyVector(Vec3.forward)
  modelMatrix := t1.toMat4()
  matrixPoint := modelMatrix.transformPoint(Point3(0.0, 0.0, -1.0))
  inverseMatrixPoint := t1.toInverseMat4().transformPoint(worldPoint)
  normalMatrix := t2.toNormalMat3()

  assertPoint3Approx(t2.position, Point3(2.0, 0.0, -4.0))
  assertVec3Approx(t2.scale, Vec3.xyz(2.0, 2.0, 2.0))
  assertVec3Approx(t3.scale, Vec3.xyz(1.5, 1.5, 1.5))
  assertPoint3Approx(localMove.position, Point3(-2.0, 0.0, -4.0))
  assertPoint3Approx(worldMove.position, Point3(0.0, 0.0, -6.0))
  assertPoint3Approx(worldPoint, Point3(-1.0, 0.0, -4.0))
  assertVec3Approx(worldVector, Vec3.left)
  assertVec3Approx(localPitch, Vec3.up)
  assertVec3Approx(worldPitch, Vec3.left)
  assertApprox(matrixPoint.x, worldPoint.x)
  assertApprox(matrixPoint.y, worldPoint.y)
  assertApprox(matrixPoint.z, worldPoint.z)
  assertApprox(inverseMatrixPoint.x, 0.0)
  assertApprox(inverseMatrixPoint.y, 0.0)
  assertApprox(inverseMatrixPoint.z, -1.0)
  assertApprox(normalMatrix.m00, 0.5)
}

export function testClearHelpers(): none {
  color := Color(0.1, 0.2, 0.3, 0.4)
  clearColor := Clear.color(color)
  clearDepth := Clear.depth(0.5)
  clearColorDepth := Clear.colorDepth(color, 0.25)

  Assert.equal(clearColor.kind, ClearKind.Color)
  Assert.equal(clearColor.colorValue.r, 0.1)
  Assert.equal(clearColor.colorValue.g, 0.2)
  Assert.equal(clearColor.colorValue.b, 0.3)
  Assert.equal(clearColor.colorValue.a, 0.4)
  Assert.equal(clearDepth.kind, ClearKind.Depth)
  Assert.equal(clearDepth.depthValue, 0.5)
  Assert.equal(clearColorDepth.kind, ClearKind.ColorDepth)
  Assert.equal(clearColorDepth.depthValue, 0.25)
}

export function testDepthAndBlendHelpers(): none {
  Assert.equal(Depth.disabled().mode, DepthMode.Disabled)
  Assert.equal(Depth.readOnly().mode, DepthMode.ReadOnly)
  Assert.equal(Depth.readWrite().mode, DepthMode.ReadWrite)
  Assert.equal(Blend.opaque().mode, BlendMode.Opaque)
  Assert.equal(Blend.alpha().mode, BlendMode.Alpha)
}

export function testPointRectAndColorHelpers(): none {
  point := Point(3.0, 4.0)
  rect := Rect(10.0, 20.0, 30.0, 40.0)
  white := Color.white
  red := Color.red

  Assert.equal(point.x, 3.0)
  Assert.equal(point.y, 4.0)
  Assert.equal(rect.x, 10.0)
  Assert.equal(rect.y, 20.0)
  Assert.equal(rect.width, 30.0)
  Assert.equal(rect.height, 40.0)
  Assert.equal(white.r, 1.0)
  Assert.equal(white.g, 1.0)
  Assert.equal(white.b, 1.0)
  Assert.equal(white.a, 1.0)
  Assert.equal(red.r, 1.0)
  Assert.equal(red.g, 0.0)
  Assert.equal(red.b, 0.0)
  Assert.equal(red.a, 1.0)
}

export function testSimpleMeshBuilderVertexDefaults(): none {
  builder := SimpleMeshBuilder()
  index := builder.vertex{ position: Point3(1.0, 2.0, 3.0) }
  spec := builder.buildSpec()

  Assert.equal(index, 0)
  Assert.equal(spec.vertexCount(), 1)
  Assert.equal(spec.indexCount(), 0)
  Assert.equal(spec.positions[0].x, 1.0)
  Assert.equal(spec.positions[0].y, 2.0)
  Assert.equal(spec.positions[0].z, 3.0)
  Assert.equal(spec.colors[0].r, 1.0)
  Assert.equal(spec.colors[0].g, 1.0)
  Assert.equal(spec.colors[0].b, 1.0)
  Assert.equal(spec.colors[0].a, 1.0)
  Assert.equal(spec.uvs[0].x, 0.0)
  Assert.equal(spec.uvs[0].y, 0.0)
  Assert.equal(spec.normals[0].x, 0.0)
  Assert.equal(spec.normals[0].y, 0.0)
  Assert.equal(spec.normals[0].z, 1.0)
}

export function testSimpleMeshBuilderTriangleAndQuadSpec(): none {
  builder := SimpleMeshBuilder()
  i0 := builder.vertex{
    position: Point3(0.0, 0.0, 0.0),
    color: Color.red,
    uv: Point(0.25, 0.5),
    normal: Point3(1.0, 0.0, 0.0),
  }
  i1 := builder.vertex{ position: Point3(1.0, 0.0, 0.0) }
  i2 := builder.vertex{ position: Point3(0.0, 1.0, 0.0) }
  builder.triangle(i0, i1, i2)
  builder.quad{
    a: Point3(-1.0, -1.0, 0.0),
    b: Point3(1.0, -1.0, 0.0),
    c: Point3(1.0, 1.0, 0.0),
    d: Point3(-1.0, 1.0, 0.0),
    color: Color(0.2, 0.3, 0.4),
    normal: Point3(0.0, 1.0, 0.0),
    uvA: Point(0.0, 1.0),
    uvB: Point(1.0, 1.0),
    uvC: Point(1.0, 0.0),
    uvD: Point(0.0, 0.0),
  }

  spec := builder.buildSpec()

  Assert.equal(spec.vertexCount(), 7)
  Assert.equal(spec.indexCount(), 9)
  Assert.equal(spec.indices[0], 0)
  Assert.equal(spec.indices[1], 1)
  Assert.equal(spec.indices[2], 2)
  Assert.equal(spec.indices[3], 3)
  Assert.equal(spec.indices[4], 4)
  Assert.equal(spec.indices[5], 5)
  Assert.equal(spec.indices[6], 3)
  Assert.equal(spec.indices[7], 5)
  Assert.equal(spec.indices[8], 6)
  Assert.equal(spec.colors[0].r, 1.0)
  Assert.equal(spec.uvs[0].x, 0.25)
  Assert.equal(spec.uvs[0].y, 0.5)
  Assert.equal(spec.normals[0].x, 1.0)
  Assert.equal(spec.normals[3].y, 1.0)
  Assert.equal(spec.uvs[3].x, 0.0)
  Assert.equal(spec.uvs[4].x, 1.0)
  Assert.equal(spec.uvs[5].y, 0.0)
}

function assertTriangleFaces(spec: SimpleMeshSpec, triangleOffset: int, expected: Point3): none {
  first := spec.positions[spec.indices[triangleOffset]]
  second := spec.positions[spec.indices[triangleOffset + 1]]
  third := spec.positions[spec.indices[triangleOffset + 2]]
  actual := crossPoint3(subtractPoint3(second, first), subtractPoint3(third, first))
  Assert.isTrue(dotPoint3(actual, expected) > 0.0)
}

export function testSimpleMeshBuilderBoxBuildsUvMappedFaces(): none {
  spec := SimpleMeshBuilder()
    .box{
      center: Point3(1.0, 2.0, 3.0),
      size: Vec3.xyz(2.0, 4.0, 6.0),
      color: Color(0.25, 0.5, 0.75),
    }
    .buildSpec()

  Assert.equal(spec.vertexCount(), 24)
  Assert.equal(spec.indexCount(), 36)

  Assert.equal(spec.positions[0].x, 0.0)
  Assert.equal(spec.positions[0].y, 0.0)
  Assert.equal(spec.positions[0].z, 6.0)
  Assert.equal(spec.positions[23].x, 0.0)
  Assert.equal(spec.positions[23].y, 0.0)
  Assert.equal(spec.positions[23].z, 6.0)
  Assert.equal(spec.colors[0].r, 0.25)
  Assert.equal(spec.colors[0].g, 0.5)
  Assert.equal(spec.colors[0].b, 0.75)

  assertTriangleFaces(spec, 0, Point3(0.0, 0.0, 1.0))
  assertTriangleFaces(spec, 6, Point3(0.0, 0.0, -1.0))
  assertTriangleFaces(spec, 24, Point3(0.0, 1.0, 0.0))
  assertTriangleFaces(spec, 30, Point3(0.0, -1.0, 0.0))
  Assert.equal(spec.normals[0].z, 1.0)
  Assert.equal(spec.normals[4].z, -1.0)
  Assert.equal(spec.normals[16].y, 1.0)
  Assert.equal(spec.normals[20].y, -1.0)

  Assert.equal(spec.uvs[0].x, 0.0)
  Assert.equal(spec.uvs[0].y, 0.0)
  Assert.equal(spec.uvs[1].x, 1.0)
  Assert.equal(spec.uvs[1].y, 0.0)
  Assert.equal(spec.uvs[2].x, 1.0)
  Assert.equal(spec.uvs[2].y, 1.0)
  Assert.equal(spec.uvs[3].x, 0.0)
  Assert.equal(spec.uvs[3].y, 1.0)
}

export function testSimpleMeshBuilderBoxSupportsUvRects(): none {
  spec := SimpleMeshBuilder()
    .boxFromBounds{
      min: Point3(-1.0, -1.0, -1.0),
      max: Point3(1.0, 1.0, 1.0),
      uv: MeshUv.rect(0.25, 0.5, 0.75, 1.0),
    }
    .buildSpec()

  Assert.equal(spec.uvs[0].x, 0.25)
  Assert.equal(spec.uvs[0].y, 0.5)
  Assert.equal(spec.uvs[1].x, 0.75)
  Assert.equal(spec.uvs[2].y, 1.0)
  Assert.equal(spec.uvs[20].x, 0.25)
  Assert.equal(spec.uvs[22].x, 0.75)
}

export function testSimpleMeshBuilderAppendCopiesAndOffsetsSpecs(): none {
  source := SimpleMeshBuilder()
  source.vertex{
    position: Point3(0.0, 0.0, 0.0),
    color: Color.red,
    uv: Point(0.25, 0.5),
    normal: Point3(0.0, 1.0, 0.0),
  }
  source.vertex{ position: Point3(1.0, 0.0, 0.0) }
  source.vertex{ position: Point3(0.0, 1.0, 0.0) }
  source.triangle(0, 1, 2)
  sourceSpec := source.buildSpec()

  combined := SimpleMeshBuilder()
    .append(sourceSpec)
    .appendTranslated(sourceSpec, Point3(10.0, 20.0, 30.0))
    .buildSpec()

  Assert.equal(combined.vertexCount(), 6)
  Assert.equal(combined.indexCount(), 6)
  Assert.equal(combined.indices[0], 0)
  Assert.equal(combined.indices[1], 1)
  Assert.equal(combined.indices[2], 2)
  Assert.equal(combined.indices[3], 3)
  Assert.equal(combined.indices[4], 4)
  Assert.equal(combined.indices[5], 5)
  Assert.equal(combined.positions[3].x, 10.0)
  Assert.equal(combined.positions[3].y, 20.0)
  Assert.equal(combined.positions[3].z, 30.0)
  Assert.equal(combined.positions[4].x, 11.0)
  Assert.equal(combined.colors[3].r, 1.0)
  Assert.equal(combined.uvs[3].x, 0.25)
  Assert.equal(combined.uvs[3].y, 0.5)
  Assert.equal(combined.normals[3].y, 1.0)
}

export function testCreateSphereMeshSpecBuildsEquirectangularSphere(): none {
  spec := createSphereMeshSpec{
    radius: 2.0,
    tessellation: 4,
    color: Color(0.2, 0.4, 0.8),
  }

  Assert.equal(spec.vertexCount(), 45)
  Assert.equal(spec.indexCount(), 192)
  Assert.equal(spec.positions[0].x, 0.0)
  Assert.equal(spec.positions[0].y, 2.0)
  Assert.isTrue(approxEqual(spec.positions[0].z, 0.0))
  Assert.equal(spec.uvs[0].x, 1.0)
  Assert.equal(spec.uvs[0].y, 0.0)
  Assert.equal(spec.uvs[8].x, 0.0)
  Assert.equal(spec.uvs[8].y, 0.0)
  Assert.isTrue(approxEqual(spec.positions[18].x, 0.0))
  Assert.isTrue(approxEqual(spec.positions[18].y, 0.0))
  Assert.isTrue(approxEqual(spec.positions[18].z, -2.0))
  Assert.equal(spec.uvs[20].x, 0.75)
  Assert.isTrue(approxEqual(spec.positions[20].x, 2.0))
  Assert.isTrue(approxEqual(spec.normals[18].z, -1.0))
  Assert.equal(spec.colors[18].r, 0.2)
  Assert.equal(spec.indices[0], 0)
  Assert.equal(spec.indices[1], 1)
  Assert.equal(spec.indices[2], 9)

  a := spec.positions[9]
  b := spec.positions[10]
  c := spec.positions[18]
  normal := crossPoint3(subtractPoint3(b, a), subtractPoint3(c, a))
  outward := Point3(
    (a.x + b.x + c.x) / 3.0,
    (a.y + b.y + c.y) / 3.0,
    (a.z + b.z + c.z) / 3.0,
  )
  Assert.isTrue(normal.x * outward.x + normal.y * outward.y + normal.z * outward.z > 0.0)
}

export function testCreateIcosphereMeshSpecBuildsSubdividedIcosahedron(): none {
  spec := createIcosphereMeshSpec{
    radius: 2.0,
    subdivisions: 1,
    color: Color(0.9, 0.5, 0.2),
  }

  Assert.equal(spec.vertexCount(), 42)
  Assert.equal(spec.indexCount(), 240)
  Assert.equal(spec.colors.length, spec.positions.length)
  Assert.equal(spec.uvs.length, spec.positions.length)
  Assert.equal(spec.normals.length, spec.positions.length)
  Assert.equal(spec.colors[0].r, 0.9)

  for position of spec.positions {
    radius := sqrt(position.x * position.x + position.y * position.y + position.z * position.z)
    Assert.isTrue(approxEqual(radius, 2.0))
  }

  for normal of spec.normals {
    length := sqrt(normal.x * normal.x + normal.y * normal.y + normal.z * normal.z)
    Assert.isTrue(approxEqual(length, 1.0))
  }

  first := spec.positions[spec.indices[0]]
  second := spec.positions[spec.indices[1]]
  third := spec.positions[spec.indices[2]]
  normal := crossPoint3(subtractPoint3(second, first), subtractPoint3(third, first))
  outward := Point3(
    (first.x + second.x + third.x) / 3.0,
    (first.y + second.y + third.y) / 3.0,
    (first.z + second.z + third.z) / 3.0,
  )
  Assert.isTrue(normal.x * outward.x + normal.y * outward.y + normal.z * outward.z > 0.0)
}

function compileAtlasCellSmoke(texture: Texture): Rect {
  atlas := Atlas {
    texture: texture,
    columns: 14,
    rows: 4,
  }

  return atlas.cellRect(13, 2)
}
