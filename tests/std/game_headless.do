// Cycles: the handlers given to an app refer to it.
// Headless apps render real frames on the GPU into an offscreen texture, so
// these tests check actual pixels. They need a GPU-backed platform (macOS).

import { Assert } from "std/assert"
import { PixelBytes } from "std/image"

import {
  Camera,
  Canvas,
  Clear,
  Color,
  GameApp,
  GameAppOptions,
  GameEvent,
  GameEventKind,
  GameRenderMode,
  GameWindowMode,
  HeadlessOptions,
  Key,
  MouseButton,
  Point,
  Rect,
  RenderPassDescriptor,
  RenderTarget,
  Renderer,
  Texture,
  UiLayer,
  UiPanelStyle,
  initGameApp,
} from "std/game"

function headlessApp(width: int = 64, height: int = 48, scale: double = 1.0, renderMode: GameRenderMode = GameRenderMode.Continuous): GameApp {
  return initGameApp{
    title: "headless test",
    renderMode: renderMode,
    options: GameAppOptions {
      windowMode: GameWindowMode.Headless,
      windowWidth: width,
      windowHeight: height,
      headless: HeadlessOptions { scale: scale },
    },
  }
}

class Rgba {
  readonly r: int
  readonly g: int
  readonly b: int
  readonly a: int
}

function pixelAt(pixels: PixelBytes, x: int, y: int): Rgba {
  i := (y * pixels.width + x) * 4
  return Rgba {
    r: int(pixels.bytes[i]),
    g: int(pixels.bytes[i + 1]),
    b: int(pixels.bytes[i + 2]),
    a: int(pixels.bytes[i + 3]),
  }
}

function assertPixel(pixels: PixelBytes, x: int, y: int, r: int, g: int, b: int): none {
  p := pixelAt(pixels, x, y)
  close := (p.r - r) * (p.r - r) + (p.g - g) * (p.g - g) + (p.b - b) * (p.b - b) <= 12
  Assert.isTrue(close, "pixel (${x}, ${y}) is (${p.r}, ${p.g}, ${p.b}); expected (${r}, ${g}, ${b})")
}

function clearTo(renderer: Renderer, color: Color): none {
  renderer.pass(RenderPassDescriptor { clear: Clear.color(color) }, (pass): none => {})
}

export function testHeadlessSurfaceHasRequestedSize(): none {
  app := headlessApp(64, 48, 2.0)
  Assert.isTrue(app.isHeadless())
  Assert.equal(app.surface.pixelWidth(), 128)
  Assert.equal(app.surface.pixelHeight(), 96)
  Assert.equal(app.surface.width(), 64.0)
  Assert.equal(app.surface.height(), 48.0)
  Assert.isTrue(app.surface.isOffscreen())
}

export function testCaptureReadsTheRenderedFrame(): none {
  app := headlessApp()
  app.onRender((renderer): none => clearTo(renderer, Color(1.0, 0.0, 0.0)))
  app.step()!

  pixels := app.capture()!
  Assert.equal(pixels.width, 64)
  Assert.equal(pixels.height, 48)
  assertPixel(pixels, 0, 0, 255, 0, 0)
  assertPixel(pixels, 63, 47, 255, 0, 0)
}

export function testCanvasDrawsInPointsWithTopLeftOrigin(): none {
  app := headlessApp(64, 48, 2.0)
  canvas := Canvas {}
  app.onRender((renderer): none => {
    renderer.pass(RenderPassDescriptor { camera: Camera.screen(), clear: Clear.color(Color(0.0, 0.0, 0.0)) }, (pass): none => {
      canvas.begin(pass)
      // The top-left quarter, in points.
      canvas.rect(Rect(0.0, 0.0, 32.0, 24.0), Color(0.0, 1.0, 0.0))
      canvas.end()
    })
  })
  app.step()!

  pixels := app.capture()!
  assertPixel(pixels, 10, 10, 0, 255, 0)
  assertPixel(pixels, 63, 47, 0, 255, 0)
  assertPixel(pixels, 64, 48, 0, 0, 0)
  assertPixel(pixels, 127, 95, 0, 0, 0)
}

export function testUiLayerDrawsColorsAsStyled(): none {
  app := headlessApp(64, 48)
  ui := UiLayer(app)
  ui.addPanel(Rect(8.0, 8.0, 32.0, 24.0), UiPanelStyle {
    background: Color(1.0, 0.0, 1.0, 1.0),
    border: Color(0.0, 1.0, 0.0, 1.0),
    borderWidth: 2.0,
  })
  app.onRender((renderer): none => {
    renderer.pass(RenderPassDescriptor { camera: Camera.screen(), clear: Clear.color(Color(0.0, 0.0, 0.0)) }, (pass): none => {
      ui.draw(pass)
    })
  })
  app.step()!

  pixels := app.capture()!
  assertPixel(pixels, 20, 20, 255, 0, 255)
  assertPixel(pixels, 9, 20, 0, 255, 0)
  assertPixel(pixels, 50, 40, 0, 0, 0)
}

export function testRenderTextureIsDrawnSampledAndSnapshotted(): none {
  app := headlessApp(64, 64)
  target := app.createRenderTexture(16.0, 16.0)!
  Assert.isTrue(target.isRenderTarget())
  Assert.equal(target.pixelWidth(), 16)

  canvas := Canvas {}
  slot := canvas.register(target)
  app.onRender((renderer): none => {
    // Into the texture: blue background, yellow left half. Camera.screen()
    // spans the texture, not the 64x64 frame.
    renderer.pass(
      RenderPassDescriptor { target: RenderTarget.into(target), camera: Camera.screen(), clear: Clear.color(Color(0.0, 0.0, 1.0)) },
      (pass): none => {
        Assert.equal(pass.surface().width(), 16.0)
        canvas.begin(pass)
        canvas.rect(Rect(0.0, 0.0, 8.0, 16.0), Color(1.0, 1.0, 0.0))
        canvas.end()
      },
    )
    // Then sample it across the whole frame.
    renderer.pass(RenderPassDescriptor { camera: Camera.screen(), clear: Clear.color(Color(0.0, 0.0, 0.0)) }, (pass): none => {
      canvas.begin(pass)
      canvas.image(slot, Rect(0.0, 0.0, 64.0, 64.0), Rect(0.0, 0.0, 1.0, 1.0))
      canvas.end()
    })
  })
  app.step()!

  texturePixels := app.snapshot(target)!
  assertPixel(texturePixels, 2, 8, 255, 255, 0)
  assertPixel(texturePixels, 13, 8, 0, 0, 255)

  frame := app.capture()!
  assertPixel(frame, 8, 32, 255, 255, 0)
  assertPixel(frame, 56, 32, 0, 0, 255)
}

export function testRenderOffscreenOutsideTheFrameLoop(): none {
  app := headlessApp()
  target := app.createRenderTexture(8.0, 8.0)!
  app.renderOffscreen((renderer): none => {
    renderer.pass(RenderPassDescriptor { target: RenderTarget.into(target), clear: Clear.color(Color(0.0, 1.0, 1.0)) }, (pass): none => {})
  })
  assertPixel(app.snapshot(target)!, 4, 4, 0, 255, 255)
  Assert.equal(app.frameCount(), 0)
}

export function testSimulatedClockAdvancesPerFrame(): none {
  app := headlessApp()
  let renders = 0
  let lastDelta = 0.0
  app.onRender((renderer): none => {
    renders += 1
    lastDelta = app.clock().delta()
  })
  app.step(30)!
  Assert.equal(renders, 30)
  Assert.equal(app.frameCount(), 30)
  Assert.isTrue(app.seconds() > 0.49 && app.seconds() < 0.51, "seconds ${app.seconds()}")
  Assert.isTrue(lastDelta > 0.016 && lastDelta < 0.017, "delta ${lastDelta}")
}

export function testRequestedModeRendersOnlyWhenAsked(): none {
  app := headlessApp{ renderMode: GameRenderMode.Requested }
  let renders = 0
  app.onRender((renderer): none => {
    renders += 1
  })
  app.step(5)!
  Assert.equal(renders, 1)
  app.requestRender()
  app.step(5)!
  Assert.equal(renders, 2)
}

export function testInjectedKeysReachInputAndButtons(): none {
  app := headlessApp()
  let pressed = 0
  let released = 0
  let keyEvents = 0
  app.key(Key.Space).onPressed((): none => {
    pressed += 1
  }).onReleased((): none => {
    released += 1
  })
  app.onEvent((event): none => {
    keyEvents += 1
  })

  app.tapKey{ key: Key.Space, holdFrames: 3 }
  app.step()!
  Assert.isTrue(app.input.isKeyDown(Key.Space))
  Assert.equal(pressed, 1)
  app.step(2)!
  Assert.isTrue(app.input.isKeyDown(Key.Space))
  app.step()!
  Assert.isFalse(app.input.isKeyDown(Key.Space))
  Assert.equal(released, 1)
  // Key down/up are delivered to input buttons, not onEvent.
  Assert.equal(keyEvents, 0)
}

export function testInjectedClickHitsCanvasTarget(): none {
  app := headlessApp(200, 100)
  canvas := Canvas {}
  let clicked = 0
  app.onRender((renderer): none => {
    renderer.pass(RenderPassDescriptor { camera: Camera.screen(), clear: Clear.color(Color(0.0, 0.0, 0.0)) }, (pass): none => {
      canvas.begin(pass)
      button := Rect(20.0, 20.0, 60.0, 30.0)
      canvas.rect(button, Color(0.2, 0.4, 0.8))
      canvas.onClick(button, (): none => {
        clicked += 1
      })
      canvas.end()
    })
  })
  pointer := app.screenPointer()
  pointer.onReleased((p: Point): none => {
    canvas.click(p)
  })

  app.step()!
  app.click(50.0, 35.0)
  app.step(3)!
  Assert.equal(clicked, 1)
  Assert.equal(app.input.mouseX(), 50.0)

  app.click(150.0, 80.0)
  app.step(3)!
  Assert.equal(clicked, 1)
}

export function testMouseMoveReportsDeltaForOneFrame(): none {
  app := headlessApp()
  let moves = 0
  let deltaX = 0.0
  app.onEvent((event): none => {
    if event.kind() == GameEventKind.MouseMove {
      moves += 1
      deltaX = event.deltaX()
    }
  })
  let renderDelta = 0.0
  app.onRender((renderer): none => {
    renderDelta = app.input.mouseDeltaX()
  })
  app.moveMouse(10.0, 5.0)
  app.moveMouse{ x: 25.0, y: 5.0, afterFrames: 1 }
  app.step()!
  app.step()!
  Assert.equal(moves, 2)
  Assert.equal(deltaX, 15.0)
  Assert.equal(renderDelta, 15.0)
  app.step()!
  Assert.equal(renderDelta, 0.0)
}

export function testStepUntilAndStop(): none {
  app := headlessApp()
  let frames = 0
  app.onRender((renderer): none => {
    frames += 1
    if frames == 7 {
      app.stop()
    }
  })
  reached := app.stepUntil((): bool => frames >= 5)!
  Assert.isTrue(reached)
  Assert.equal(frames, 5)
  app.run()!
  Assert.equal(frames, 7)
}

export function testInjectedEventsUseCustomFactories(): none {
  app := headlessApp()
  let scrolled = 0.0
  app.onEvent((event): none => {
    if event.kind() == GameEventKind.Scroll {
      scrolled += event.scrollDeltaY()
    }
  })
  app.inject(GameEvent.scroll(5.0, 5.0, 0.0, -3.0))
  app.step()!
  Assert.equal(scrolled, -3.0)
}

export function testWindowedAppRejectsHeadlessCalls(): none {
  // Constructing a windowed app opens no window until run(), so this is safe.
  app := initGameApp{ title: "windowed", options: GameAppOptions { windowMode: GameWindowMode.Windowed } }
  Assert.isFalse(app.isHeadless())
  case app.step() {
    s: Success -> Assert.isTrue(false, "step should fail on a windowed app"),
    f: Failure -> Assert.isTrue(f.error.contains("headless")),
  }
  case app.capture() {
    s: Success -> Assert.isTrue(false, "capture should fail on a windowed app"),
    f: Failure -> Assert.isTrue(f.error.contains("render texture")),
  }
}

export function testCanvasClipCutsShapesToTheClipRect(): none {
  app := headlessApp(64, 48, 2.0)
  canvas := Canvas {}
  app.onRender((renderer): none => {
    renderer.pass(RenderPassDescriptor { camera: Camera.screen(), clear: Clear.color(Color(0.0, 0.0, 0.0)) }, (pass): none => {
      canvas.begin(pass)
      canvas.pushClip(Rect(8.0, 8.0, 16.0, 16.0))
      // Covers the whole surface but only the clip shows.
      canvas.rect(Rect(0.0, 0.0, 64.0, 48.0), Color(0.0, 1.0, 0.0))
      // A gradient crossing the clip edge keeps its colors where it shows.
      canvas.gradientH(Rect(16.0, 0.0, 32.0, 48.0), Color(1.0, 0.0, 0.0), Color(0.0, 0.0, 1.0))
      canvas.popClip()
      canvas.rect(Rect(40.0, 30.0, 8.0, 8.0), Color(1.0, 1.0, 1.0))
      canvas.end()
    })
  })
  app.step()!

  pixels := app.capture()!
  // Clip is (16..48) in pixels at scale 2.
  assertPixel(pixels, 20, 20, 0, 255, 0)
  assertPixel(pixels, 14, 20, 0, 0, 0)
  assertPixel(pixels, 20, 50, 0, 0, 0)
  // The gradient keeps its colors where it shows: mostly red near its left edge.
  edge := pixelAt(pixels, 41, 40)
  Assert.isTrue(edge.g < 10 && edge.r > 150 && edge.b > 10 && edge.b < 90, "gradient pixel is (${edge.r}, ${edge.g}, ${edge.b})")
  assertPixel(pixels, 50, 40, 0, 0, 0)
  // Drawing after popClip is not clipped.
  assertPixel(pixels, 88, 68, 255, 255, 255)
}
