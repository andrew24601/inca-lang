import {
  clearMainEventWakeHandler,
  drainMainEventLoop,
  setMainEventWakeHandler,
} from "std/event"
import { Image, ImageFormat, PixelBytes } from "std/image"
import { ceil, max } from "std/math"
import { parseInt } from "std/parse"
import { MonotonicInstant } from "std/time"

import {
  NativeGameApp,
  NativeGameEvent,
  NativeRenderFrame,
  NativeGameSurface,
  NativeInputState,
  gameEnvironmentValue,
  requestGameAppRender,
  requestGameAppStop,
  requestGameAppWake,
  beginGameAppPanGesture,
  updateGameAppPanGesture,
  endGameAppPanGesture,
  cancelGameAppPanGesture,
  cancelGameAppPanInertia,
} from "./native"

import { FrameClock } from "./clock"
import { GameEvent } from "./event"
import { controllerStickXAxis, controllerStickYAxis } from "./controller"
import { InputAxis, InputStick } from "./input_axis"
import { InputButton } from "./input_button"
import { InputState } from "./input"
import { loadIntrinsicBitmapFontForSurface } from "./intrinsic_font"
import {
  Point,
  Renderer,
  Texture,
  createOffscreenRenderer,
  createRenderTextureForSurface,
  createRenderer,
  createTexture as textureFromNative,
  createTextureForSurface,
  createTextureFromPixelsForSurface,
  loadTextureForSurface,
} from "./render"
import { ScreenGesture, ScreenGestures } from "./screen_gestures"
import { ScreenPointer } from "./screen_pointer"
import { Sound, loadSound as loadSoundFile, loadSoundResource as loadSoundResourceFile } from "./sound"
import { GameSurface } from "./surface"
import { BitmapFont, loadBitmapFontForSurface } from "./text"
import { ControllerAxis, ControllerButton, ControllerSlot, ControllerStick, GameEventKind, GameRenderMode, Key, MouseButton } from "./types"
import { controllerAxisCode, controllerButtonCode, controllerSlotCode } from "./controller"
import { keyCode } from "./keys"
import { mouseButtonCode } from "./mouse"
import { resourcePath } from "std/path"

function defaultGameEventHandler(event: GameEvent): none {}

function defaultGameRenderHandler(renderer: Renderer): none {}

// A change a headless app applies at the start of frame `frame`: an injected
// event or a polled controller state.
class HeadlessAction {
  readonly frame: int
  readonly apply: (): none
}

// Frame loop state of a headless app, which owns its own clock and input.
class HeadlessHost {
  nativeSurface: NativeGameSurface
  nativeInput: NativeInputState
  let frame: int = 0
  let seconds: double = 0.0
  let renderRequested: bool = true
  let stopRequested: bool = false
  let actions: HeadlessAction[] = []
}

export class GameApp {
  readonly title: string
  readonly renderMode: GameRenderMode
  // The options in effect, after DOOF_GAME_* environment overrides.
  readonly options: GameAppOptions
  private native: NativeGameApp | none
  private headless: HeadlessHost | none
  // Why the app cannot run, when creating its surface failed.
  private initializationError: string | none
  let input: InputState
  let surface: GameSurface
  private inputButtons: InputButton[] = []
  private screenGestures: ScreenGestures[] = []
  private screenPointers: ScreenPointer[] = []
  private let onEventHandler: (event: GameEvent): none
  private let onRenderHandler: (renderer: Renderer): none
  private frameClock: FrameClock
  private started: MonotonicInstant

  static constructor(
    title: string,
    renderMode: GameRenderMode = GameRenderMode.Continuous,
    options: GameAppOptions = GameAppOptions {},
  ): GameApp {
    resolved := applyEnvironmentOverrides(options)
    let headless: HeadlessHost | none = none
    let initializationError: string | none = none
    if resolved.windowMode == GameWindowMode.Headless {
      scale := resolved.headless.scale
      case NativeGameSurface.createOffscreen(
        int(ceil(double(resolved.windowWidth) * scale)),
        int(ceil(double(resolved.windowHeight) * scale)),
        scale,
      ) {
        s: Success -> {
          headless = HeadlessHost { nativeSurface: s.value, nativeInput: NativeInputState.create() }
        },
        f: Failure -> {
          initializationError = f.error
        },
      }
    }

    // Also the fallback when a headless surface could not be created, so the
    // app still has a surface; run() then reports the error.
    let native: NativeGameApp | none = none
    if headless == none {
      native = NativeGameApp.create(title, resolved.windowMode != GameWindowMode.FullScreen, resolved.windowWidth, resolved.windowHeight)
    }

    return GameApp {
      title: title,
      renderMode: renderMode,
      options: resolved,
      native: native,
      headless: headless,
      initializationError: initializationError,
      input: InputState(hostInput(headless, native)),
      surface: GameSurface(hostSurface(headless, native)),
      inputButtons: [],
      screenGestures: [],
      screenPointers: [],
      onEventHandler: defaultGameEventHandler,
      onRenderHandler: defaultGameRenderHandler,
      frameClock: FrameClock {},
      started: MonotonicInstant.now(),
    }
  }

  // Frame time: advanced just before each onRender. Use it to animate and
  // pace the game in seconds instead of frames.
  clock(): FrameClock => frameClock

  // Seconds since the app was created, read from the system clock now. Use it
  // in event handlers, which run between frames. A headless app reports its
  // simulated time instead: frames stepped times `headless.frameSeconds`.
  seconds(): double {
    if host := headless {
      return host.seconds
    }
    return MonotonicInstant.now().durationSince(started).toSeconds()
  }

  // True when the app renders into an offscreen texture instead of a window
  // and is driven by `step`, `run` and the injection helpers.
  isHeadless(): bool => headless != none

  // Frames a headless app has stepped. 0 for a windowed app.
  frameCount(): int {
    if host := headless {
      return host.frame
    }
    return 0
  }

  onEvent(handler: (event: GameEvent): none): GameApp {
    this.onEventHandler = handler
    return this
  }

  onRender(handler: (renderer: Renderer): none): GameApp {
    this.onRenderHandler = handler
    return this
  }

  key(key: Key): InputButton {
    button := InputButton.source((): bool => this.input.isKeyDown(key))
    inputButtons.push(button)
    return button
  }

  mouseButton(button: MouseButton): InputButton {
    inputButton := InputButton.source((): bool => this.input.isMouseButtonDown(button))
    inputButtons.push(inputButton)
    return inputButton
  }

  controllerButton(slot: ControllerSlot, button: ControllerButton): InputButton {
    inputButton := InputButton.source((): bool => this.input.isControllerButtonDown(slot, button))
    inputButtons.push(inputButton)
    return inputButton
  }

  controllerAxis(slot: ControllerSlot, axis: ControllerAxis): InputAxis {
    return InputAxis.source((): double => this.input.controllerAxis(slot, axis))
  }

  controllerStick(slot: ControllerSlot, stick: ControllerStick): InputStick {
    return InputStick.source(
      (): double => this.input.controllerAxis(slot, controllerStickXAxis(stick)),
      (): double => this.input.controllerAxis(slot, controllerStickYAxis(stick)),
    )
  }

  screenPointer(): ScreenPointer {
    pointer := ScreenPointer.fromInput(this.input)
    screenPointers.push(pointer)
    return pointer
  }

  gestures(): ScreenGestures {
    screenGesture := ScreenGestures {}
    screenGestures.push(screenGesture)
    return screenGesture
  }

  requestRender(): none {
    if host := headless {
      host.renderRequested = true
      return
    }
    requestGameAppRender()
  }

  fps(): double {
    if headless != none {
      return 1.0 / options.headless.frameSeconds
    }
    if native := this.native {
      return native.fps()
    }
    return 0.0
  }

  // A texture of `width` x `height` points that render passes can draw into
  // with `RenderTarget.into(texture)`, that draw helpers can sample, and that
  // `snapshot` can read back. Defaults to the surface's pixels per point.
  createRenderTexture(width: double, height: double, scale: double = 0.0): Result<Texture, string> {
    pixelScale := if scale > 0.0 then scale else surface.scale()
    return createRenderTextureForSurface(surface, width, height, pixelScale)
  }

  // Reads back a render texture as premultiplied RGBA pixels, top row first.
  // Call it after the frame that drew the texture: outside onRender, or from
  // a later frame.
  snapshot(texture: Texture): Result<PixelBytes, string> {
    return texture.snapshot(surface)
  }

  // Draws a frame outside the display loop, for example to prepare a texture
  // at load time. Passes must target render textures (on a headless app the
  // surface works too). Returns once the GPU has finished, so the textures
  // can be snapshotted straight away.
  renderOffscreen(draw: (renderer: Renderer): none): none {
    nativeSurface := headlessOrNativeSurface()
    renderer := createOffscreenRenderer(surface, NativeRenderFrame.createOffscreen(nativeSurface))
    draw(renderer)
    renderer.finish()
  }

  // The last frame a headless app rendered, as premultiplied RGBA pixels.
  capture(): Result<PixelBytes, string> {
    host := headless else {
      return Failure { error: initializationError ?? "capture needs a headless app; draw into a render texture and snapshot it instead" }
    }
    return textureFromNative(host.nativeSurface.offscreenTexture()).snapshot(surface)
  }

  // Saves the last frame a headless app rendered as a PNG file.
  saveCapture(path: string): Result<none, string> {
    try pixels := capture()
    image := Image.fromPixelBytes(pixels) else error {
      return Failure { error: error.message }
    }
    image.saveFile(path, ImageFormat.Png) else error {
      return Failure { error: error.message }
    }
    return Success()
  }

  // ------------------------------------------------------ headless input
  //
  // Injected input is applied at the start of a later frame of `step`/`run`,
  // `afterFrames` frames from the next one. It updates `input` exactly as the
  // platform would and is then delivered to `onEvent`, input buttons, screen
  // pointers and gestures. Only headless apps accept injected input.

  inject(event: GameEvent, afterFrames: int = 0): none {
    schedule(afterFrames, (): none => {
      applyEventToInput(event)
      dispatchEvent(event)
    })
  }

  pressKey(key: Key, afterFrames: int = 0): none {
    inject(GameEvent.keyDown(key), afterFrames)
  }

  releaseKey(key: Key, afterFrames: int = 0): none {
    inject(GameEvent.keyUp(key), afterFrames)
  }

  // Presses `key`, holds it for `holdFrames` frames, then releases it.
  tapKey(key: Key, holdFrames: int = 1, afterFrames: int = 0): none {
    pressKey(key, afterFrames)
    releaseKey(key, afterFrames + max(holdFrames, 1))
  }

  // Moves the pointer to (`x`, `y`) in points, reporting the movement since
  // the last injected pointer position as the mouse delta.
  moveMouse(x: double, y: double, afterFrames: int = 0): none {
    schedule(afterFrames, (): none => {
      event := GameEvent.mouseMove(x, y, x - input.mouseX(), y - input.mouseY())
      applyEventToInput(event)
      dispatchEvent(event)
    })
  }

  pressMouse(x: double, y: double, button: MouseButton = MouseButton.Left, afterFrames: int = 0): none {
    inject(GameEvent.mouseDown(x, y, button), afterFrames)
  }

  releaseMouse(x: double, y: double, button: MouseButton = MouseButton.Left, afterFrames: int = 0): none {
    inject(GameEvent.mouseUp(x, y, button), afterFrames)
  }

  // Moves to (`x`, `y`), presses `button`, and releases it `holdFrames` later.
  click(x: double, y: double, button: MouseButton = MouseButton.Left, holdFrames: int = 1, afterFrames: int = 0): none {
    moveMouse(x, y, afterFrames)
    pressMouse(x, y, button, afterFrames)
    releaseMouse(x, y, button, afterFrames + max(holdFrames, 1))
  }

  // Presses at `from`, moves to `to` over `frames` frames, then releases.
  drag(from: Point, to: Point, frames: int = 10, button: MouseButton = MouseButton.Left, afterFrames: int = 0): none {
    steps := max(frames, 1)
    moveMouse(from.x, from.y, afterFrames)
    pressMouse(from.x, from.y, button, afterFrames)
    for i of 1..steps {
      t := double(i) / double(steps)
      moveMouse(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t, afterFrames + i)
    }
    releaseMouse(to.x, to.y, button, afterFrames + steps + 1)
  }

  scroll(x: double, y: double, deltaX: double, deltaY: double, afterFrames: int = 0): none {
    inject(GameEvent.scroll(x, y, deltaX, deltaY), afterFrames)
  }

  connectController(slot: ControllerSlot, name: string = "Virtual Controller", afterFrames: int = 0): none {
    inject(GameEvent.controllerConnected(slot, name), afterFrames)
  }

  disconnectController(slot: ControllerSlot, afterFrames: int = 0): none {
    inject(GameEvent.controllerDisconnected(slot), afterFrames)
  }

  // Controller buttons and axes are polled state, not events: these change
  // what `input` reports from that frame on.
  setControllerButton(slot: ControllerSlot, button: ControllerButton, down: bool, afterFrames: int = 0): none {
    schedule(afterFrames, (): none => {
      headlessInput().setControllerButtonDownCode(controllerSlotCode(slot), controllerButtonCode(button), down)
      updateInputButtons()
    })
  }

  setControllerAxis(slot: ControllerSlot, axis: ControllerAxis, value: double, afterFrames: int = 0): none {
    schedule(afterFrames, (): none => {
      headlessInput().setControllerAxisCode(controllerSlotCode(slot), controllerAxisCode(axis), value)
    })
  }

  // ------------------------------------------------------- headless frames

  // Runs `frames` frames of a headless app: each applies due injected input,
  // drains ready std/event work, advances the clock by
  // `headless.frameSeconds` and renders (every frame in continuous mode,
  // after requestRender in requested mode). Stops early after `stop()`.
  step(frames: int = 1): Result<none, string> {
    host := headless else {
      return Failure { error: initializationError ?? "step needs a headless app (GameWindowMode.Headless)" }
    }
    for _ of 0..<frames {
      if host.stopRequested {
        break
      }
      stepFrame(host)
    }
    return Success()
  }

  // Steps a headless app until `done` returns true, `stop()` is called, or
  // `maxFrames` frames have run. Returns whether `done` became true.
  stepUntil(done: (): bool, maxFrames: int = 600): Result<bool, string> {
    host := headless else {
      return Failure { error: initializationError ?? "stepUntil needs a headless app (GameWindowMode.Headless)" }
    }
    for _ of 0..<maxFrames {
      if done() {
        return Success { value: true }
      }
      if host.stopRequested {
        break
      }
      stepFrame(host)
    }
    return Success { value: done() }
  }

  loadTexture(path: string): Result<Texture, string> {
    return loadTextureForSurface(this.surface, path)
  }

  loadTextureResource(path: string): Result<Texture, string> {
    try resolvedPath := resourcePath(path)
    return loadTextureForSurface(this.surface, resolvedPath)
  }

  createTexture(image: Image): Result<Texture, string> {
    return createTextureForSurface(this.surface, image)
  }

  createTextureFromPixels(pixels: PixelBytes): Result<Texture, string> {
    return createTextureFromPixelsForSurface(this.surface, pixels)
  }

  loadBitmapFont(path: string): Result<BitmapFont, string> {
    return loadBitmapFontForSurface(this.surface, path)
  }

  loadBitmapFontResource(path: string): Result<BitmapFont, string> {
    try resolvedPath := resourcePath(path)
    return loadBitmapFontForSurface(this.surface, resolvedPath)
  }

  loadIntrinsicFont(): Result<BitmapFont, string> {
    return loadIntrinsicBitmapFontForSurface(this.surface)
  }

  loadSound(path: string): Result<Sound, string> {
    return loadSoundFile(path)
  }

  loadSoundResource(path: string): Result<Sound, string> {
    return loadSoundResourceFile(path)
  }

  stop(): none {
    if host := headless {
      host.stopRequested = true
      return
    }
    requestGameAppStop()
  }

  beginPanGesture(x: double, y: double): none {
    beginGameAppPanGesture(x, y)
  }

  updatePanGesture(x: double, y: double): none {
    updateGameAppPanGesture(x, y)
  }

  endPanGesture(): none {
    endGameAppPanGesture()
  }

  cancelPanGesture(): none {
    cancelGameAppPanGesture()
  }

  cancelPanInertia(): none {
    cancelGameAppPanInertia()
  }

  // Runs the app until it stops. A headless app steps frames until `stop()`
  // or `headless.maxFrames`, then saves `headless.capturePath` if set.
  run(): Result<none, string> {
    if error := initializationError {
      return Failure { error: error }
    }
    if host := headless {
      while !host.stopRequested && host.frame < options.headless.maxFrames {
        stepFrame(host)
      }
      if path := options.headless.capturePath {
        try saveCapture(path)
      }
      return Success()
    }

    native := this.native!
    setMainEventWakeHandler((): none => requestGameAppWake())

    result := native.run(
      this.renderMode == GameRenderMode.Continuous,
      (event: NativeGameEvent, input: NativeInputState): none => {
        this.input = InputState(input)
        dispatchEvent(GameEvent(event))
      },
      (surface: NativeGameSurface, input: NativeInputState): none => {
        this.input = InputState(input)
        renderFrame(surface)
      },
      (): int => drainMainEventLoop(),
    )

    clearMainEventWakeHandler()
    return result
  }

  private dispatchEvent(gameEvent: GameEvent): none {
    updateInputButtons()
    updateScreenPointers(gameEvent)
    updateScreenGestures(gameEvent)
    if !isBinaryInputEvent(gameEvent) {
      this.onEventHandler(gameEvent)
    }
  }

  private renderFrame(surface: NativeGameSurface): none {
    gameSurface := GameSurface(surface)
    this.surface = gameSurface
    frameClock.advance(seconds())
    renderer := createRenderer(gameSurface, NativeRenderFrame.create(surface))
    this.onRenderHandler(renderer)
    renderer.finish()
  }

  private stepFrame(host: HeadlessHost): none {
    due := host.actions.filter(=> it.frame <= host.frame)
    host.actions = host.actions.filter(=> it.frame > host.frame)
    for action of due {
      action.apply()
    }
    drainMainEventLoop()

    host.seconds += options.headless.frameSeconds
    if renderMode == GameRenderMode.Continuous || host.renderRequested {
      host.renderRequested = false
      renderFrame(host.nativeSurface)
    }
    host.nativeInput.resetFrameDeltas()
    host.frame += 1
  }

  private schedule(afterFrames: int, apply: (): none): none {
    host := headless else {
      panic("injected input needs a headless app (GameWindowMode.Headless)")
    }
    host.actions.push(HeadlessAction { frame: host.frame + max(afterFrames, 0), apply: apply })
  }

  private headlessInput(): NativeInputState {
    host := headless else {
      panic("injected input needs a headless app (GameWindowMode.Headless)")
    }
    return host.nativeInput
  }

  private headlessOrNativeSurface(): NativeGameSurface {
    if host := headless {
      return host.nativeSurface
    }
    return this.native!.surface()
  }

  // Mirrors how the platform hosts update input state before delivering an
  // event, so polled input agrees with injected events.
  private applyEventToInput(event: GameEvent): none {
    state := headlessInput()
    kind := event.kind()
    if kind == GameEventKind.KeyDown || kind == GameEventKind.KeyUp {
      state.setKeyDownCode(keyCode(event.key()), kind == GameEventKind.KeyDown)
    } else if kind == GameEventKind.MouseDown || kind == GameEventKind.MouseUp {
      state.setMousePosition(event.x(), event.y())
      state.setMouseButtonDownCode(mouseButtonCode(event.mouseButton()), kind == GameEventKind.MouseDown)
    } else if kind == GameEventKind.MouseMove {
      state.setMousePosition(event.x(), event.y())
      state.addMouseDelta(event.deltaX(), event.deltaY())
    } else if kind == GameEventKind.Scroll {
      state.setMousePosition(event.x(), event.y())
      state.addScrollDelta(event.scrollDeltaX(), event.scrollDeltaY())
    } else if kind == GameEventKind.Pan {
      state.setMousePosition(event.x(), event.y())
      state.addPanDelta(event.panDeltaX(), event.panDeltaY())
    } else if kind == GameEventKind.Magnify {
      state.setMousePosition(event.x(), event.y())
      state.addMagnificationDelta(event.magnificationDelta())
    } else if kind == GameEventKind.ControllerConnected || kind == GameEventKind.ControllerDisconnected {
      controller := event.controller()
      state.setControllerConnectedCode(controllerSlotCode(controller.slot()), controller.name(), controller.connected())
    }
  }

  private updateInputButtons(): none {
    for button of inputButtons {
      button.update()
    }
  }

  private updateScreenPointers(event: GameEvent): none {
    kind := event.kind()
    if kind != GameEventKind.MouseDown && kind != GameEventKind.MouseUp && kind != GameEventKind.MouseMove {
      return
    }

    point := Point(event.x(), event.y())
    for pointer of screenPointers {
      if kind == GameEventKind.MouseDown && isPrimaryPointerButton(event.mouseButton()) {
        pointer.pressAt(point)
      } else if kind == GameEventKind.MouseUp && isPrimaryPointerButton(event.mouseButton()) {
        pointer.releaseAt(point)
      } else if kind == GameEventKind.MouseMove {
        pointer.moveTo(point)
      }
    }
  }

  private updateScreenGestures(event: GameEvent): none {
    kind := event.kind()
    if kind != GameEventKind.Pan
      && kind != GameEventKind.Scroll
      && kind != GameEventKind.Magnify
      && kind != GameEventKind.DoubleTap {
      return
    }

    for gestures of screenGestures {
      if kind == GameEventKind.Pan {
        gestures.emitPan(ScreenGesture.pan(Point(event.x(), event.y()), event.panDeltaX(), event.panDeltaY()))
      } else if kind == GameEventKind.Scroll {
        gestures.emitScroll(ScreenGesture.scroll(Point(event.x(), event.y()), event.scrollDeltaX(), event.scrollDeltaY()))
      } else if kind == GameEventKind.Magnify {
        gestures.emitMagnify(
          ScreenGesture.magnify(Point(event.x(), event.y()), event.panDeltaX(), event.panDeltaY(), event.magnificationDelta()),
        )
      } else if kind == GameEventKind.DoubleTap {
        gestures.emitDoubleTap(ScreenGesture.doubleTap(Point(event.x(), event.y())))
      }
    }
  }
}

export enum GameWindowMode {
  FullScreen,
  Windowed,
  // No window: frames render into an offscreen texture of windowWidth x
  // windowHeight points, time is simulated, and input is injected. For
  // automated tests, screenshots and agents. macOS only for now.
  Headless,
}

export class HeadlessOptions {
  // Pixels per point of the offscreen frame.
  readonly scale: double = 1.0
  // Simulated seconds per frame.
  readonly frameSeconds: double = 1.0 / 60.0
  // run() stops after this many frames, even if the app never calls stop().
  readonly maxFrames: int = 600
  // When set, run() saves the last frame here as a PNG before returning.
  readonly capturePath: string | none = none
}

export class GameAppOptions {
  readonly windowMode: GameWindowMode = GameWindowMode.FullScreen
  readonly windowWidth: int = 1280
  readonly windowHeight: int = 720
  readonly headless: HeadlessOptions = HeadlessOptions {}
}

// Lets an unchanged game run headless from the command line:
//   DOOF_GAME_HEADLESS=1   use GameWindowMode.Headless
//   DOOF_GAME_FRAMES=n     headless.maxFrames
//   DOOF_GAME_CAPTURE=p    headless.capturePath (implies headless)
//   DOOF_GAME_SIZE=WxH     windowWidth and windowHeight (headless only)
//   DOOF_GAME_SCALE=n      headless.scale, a whole number (headless only)
function applyEnvironmentOverrides(options: GameAppOptions): GameAppOptions {
  headlessFlag := gameEnvironmentValue("DOOF_GAME_HEADLESS")
  capture := gameEnvironmentValue("DOOF_GAME_CAPTURE")
  isHeadless := options.windowMode == GameWindowMode.Headless
    || (headlessFlag != "" && headlessFlag != "0")
    || capture != ""
  if !isHeadless {
    return options
  }

  let width = options.windowWidth
  let height = options.windowHeight
  size := gameEnvironmentValue("DOOF_GAME_SIZE")
  if size != "" {
    parts := size.split("x")
    if parts.length == 2 {
      if w := environmentInt(parts[0]) {
        if h := environmentInt(parts[1]) {
          width = w
          height = h
        }
      }
    }
  }

  let scale = options.headless.scale
  if value := environmentInt(gameEnvironmentValue("DOOF_GAME_SCALE")) {
    scale = double(value)
  }
  let maxFrames = options.headless.maxFrames
  if value := environmentInt(gameEnvironmentValue("DOOF_GAME_FRAMES")) {
    maxFrames = value
  }
  let capturePath = options.headless.capturePath
  if capture != "" {
    capturePath = capture
  }

  return GameAppOptions {
    windowMode: GameWindowMode.Headless,
    windowWidth: width,
    windowHeight: height,
    headless: HeadlessOptions {
      scale: scale,
      frameSeconds: options.headless.frameSeconds,
      maxFrames: maxFrames,
      capturePath: capturePath,
    },
  }
}

function environmentInt(value: string): int | none {
  if value == "" {
    return none
  }
  parsed := parseInt(value) else {
    return none
  }
  if parsed <= 0 {
    return none
  }
  return parsed
}

export function initGameApp(
  title: string,
  renderMode: GameRenderMode = GameRenderMode.Continuous,
  options: GameAppOptions = GameAppOptions {},
): GameApp {
  return GameApp(title, renderMode, options)
}

function hostInput(headless: HeadlessHost | none, native: NativeGameApp | none): NativeInputState {
  if host := headless {
    return host.nativeInput
  }
  return native!.input()
}

function hostSurface(headless: HeadlessHost | none, native: NativeGameApp | none): NativeGameSurface {
  if host := headless {
    return host.nativeSurface
  }
  return native!.surface()
}

function isBinaryInputEvent(event: GameEvent): bool {
  kind := event.kind()
  return kind == GameEventKind.KeyDown
    || kind == GameEventKind.KeyUp
    || kind == GameEventKind.MouseDown
    || kind == GameEventKind.MouseUp
}

function isPrimaryPointerButton(button: MouseButton): bool {
  return button == MouseButton.Left || button == MouseButton.Other
}
