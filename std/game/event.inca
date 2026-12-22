import { NativeGameEvent } from "./native"
import { controllerSlotCode, controllerSlotFromCode } from "./controller"
import { keyCode, keyFromCode } from "./keys"
import { mouseButtonCode, mouseButtonFromCode } from "./mouse"
import { ControllerSlot, GameEventKind, Key, MouseButton } from "./types"

readonly KIND_CLOSE_REQUESTED = 0
readonly KIND_RESIZED = 1
readonly KIND_KEY_DOWN = 2
readonly KIND_KEY_UP = 3
readonly KIND_MOUSE_DOWN = 4
readonly KIND_MOUSE_UP = 5
readonly KIND_MOUSE_MOVE = 6
readonly KIND_SCROLL = 7
readonly KIND_DOUBLE_TAP = 8
readonly KIND_MAGNIFY = 9
readonly KIND_PAN = 10
readonly KIND_CONTROLLER_CONNECTED = 11
readonly KIND_CONTROLLER_DISCONNECTED = 12

export class ControllerEvent {
  private native: NativeGameEvent

  slot(): ControllerSlot => controllerSlotFromCode(this.native.controllerSlotCode())
  connected(): bool => this.native.kindCode() == KIND_CONTROLLER_CONNECTED
  name(): string => this.native.controllerName()
}

export class GameEvent {
  private native: NativeGameEvent

  static constructor(native: NativeGameEvent): GameEvent => GameEvent { native }

  // Synthetic events, for driving a headless app with `GameApp.inject`.
  static closeRequested(): GameEvent => synthetic(KIND_CLOSE_REQUESTED)
  static resized(pixelWidth: int, pixelHeight: int): GameEvent {
    return synthetic{ kindCode: KIND_RESIZED, pixelWidth: pixelWidth, pixelHeight: pixelHeight }
  }
  static keyDown(key: Key): GameEvent => synthetic{ kindCode: KIND_KEY_DOWN, keyCode: keyCode(key) }
  static keyUp(key: Key): GameEvent => synthetic{ kindCode: KIND_KEY_UP, keyCode: keyCode(key) }
  static mouseDown(x: double, y: double, button: MouseButton = MouseButton.Left): GameEvent {
    return synthetic{ kindCode: KIND_MOUSE_DOWN, mouseButtonCode: mouseButtonCode(button), x: x, y: y }
  }
  static mouseUp(x: double, y: double, button: MouseButton = MouseButton.Left): GameEvent {
    return synthetic{ kindCode: KIND_MOUSE_UP, mouseButtonCode: mouseButtonCode(button), x: x, y: y }
  }
  static mouseMove(x: double, y: double, deltaX: double = 0.0, deltaY: double = 0.0): GameEvent {
    return synthetic{ kindCode: KIND_MOUSE_MOVE, x: x, y: y, deltaX: deltaX, deltaY: deltaY }
  }
  static scroll(x: double, y: double, deltaX: double, deltaY: double): GameEvent {
    return synthetic{ kindCode: KIND_SCROLL, x: x, y: y, scrollDeltaX: deltaX, scrollDeltaY: deltaY }
  }
  static pan(x: double, y: double, deltaX: double, deltaY: double): GameEvent {
    return synthetic{ kindCode: KIND_PAN, x: x, y: y, panDeltaX: deltaX, panDeltaY: deltaY }
  }
  static magnify(x: double, y: double, magnificationDelta: double): GameEvent {
    return synthetic{ kindCode: KIND_MAGNIFY, x: x, y: y, magnificationDelta: magnificationDelta }
  }
  static doubleTap(x: double, y: double): GameEvent => synthetic{ kindCode: KIND_DOUBLE_TAP, x: x, y: y }
  static controllerConnected(slot: ControllerSlot, name: string = "Virtual Controller"): GameEvent {
    return synthetic{ kindCode: KIND_CONTROLLER_CONNECTED, controllerSlotCode: controllerSlotCode(slot), controllerName: name }
  }
  static controllerDisconnected(slot: ControllerSlot): GameEvent {
    return synthetic{ kindCode: KIND_CONTROLLER_DISCONNECTED, controllerSlotCode: controllerSlotCode(slot) }
  }

  kind(): GameEventKind => gameEventKindFromCode(this.native.kindCode())
  controller(): ControllerEvent => ControllerEvent(this.native)
  key(): Key => keyFromCode(this.native.keyCode())
  mouseButton(): MouseButton => mouseButtonFromCode(this.native.mouseButtonCode())
  x(): double => this.native.x()
  y(): double => this.native.y()
  deltaX(): double => this.native.deltaX()
  deltaY(): double => this.native.deltaY()
  panDeltaX(): double => this.native.panDeltaX()
  panDeltaY(): double => this.native.panDeltaY()
  scrollDeltaX(): double => this.native.scrollDeltaX()
  scrollDeltaY(): double => this.native.scrollDeltaY()
  pixelWidth(): int => this.native.pixelWidth()
  pixelHeight(): int => this.native.pixelHeight()
  magnificationDelta(): double => this.native.magnificationDelta()
}

export function gameEventKindFromCode(code: int): GameEventKind {
  return case code {
    KIND_CLOSE_REQUESTED -> GameEventKind.CloseRequested,
    KIND_RESIZED -> GameEventKind.Resized,
    KIND_KEY_DOWN -> GameEventKind.KeyDown,
    KIND_KEY_UP -> GameEventKind.KeyUp,
    KIND_MOUSE_DOWN -> GameEventKind.MouseDown,
    KIND_MOUSE_UP -> GameEventKind.MouseUp,
    KIND_MOUSE_MOVE -> GameEventKind.MouseMove,
    KIND_SCROLL -> GameEventKind.Scroll,
    KIND_DOUBLE_TAP -> GameEventKind.DoubleTap,
    KIND_MAGNIFY -> GameEventKind.Magnify,
    KIND_PAN -> GameEventKind.Pan,
    KIND_CONTROLLER_CONNECTED -> GameEventKind.ControllerConnected,
    KIND_CONTROLLER_DISCONNECTED -> GameEventKind.ControllerDisconnected,
    _ -> GameEventKind.CloseRequested,
  }
}

function synthetic(
  kindCode: int,
  keyCode: int = 0,
  mouseButtonCode: int = 0,
  x: double = 0.0,
  y: double = 0.0,
  deltaX: double = 0.0,
  deltaY: double = 0.0,
  panDeltaX: double = 0.0,
  panDeltaY: double = 0.0,
  scrollDeltaX: double = 0.0,
  scrollDeltaY: double = 0.0,
  pixelWidth: int = 0,
  pixelHeight: int = 0,
  magnificationDelta: double = 0.0,
  controllerSlotCode: int = 0,
  controllerName: string = "",
): GameEvent {
  return GameEvent(NativeGameEvent.create(
    kindCode,
    keyCode,
    mouseButtonCode,
    x,
    y,
    deltaX,
    deltaY,
    panDeltaX,
    panDeltaY,
    scrollDeltaX,
    scrollDeltaY,
    pixelWidth,
    pixelHeight,
    magnificationDelta,
    controllerSlotCode,
    controllerName,
  ))
}
