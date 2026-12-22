import { NativeGameSurface } from "./native"

export class GameSurface {
  private native: NativeGameSurface
  // Set on the surface a render pass into a texture hands its draw helpers:
  // sizes then describe the texture, not the window. -1 means "use native".
  private let targetPixelWidth: int = -1
  private let targetPixelHeight: int = -1
  private let targetScale: double = -1.0

  static constructor(native: NativeGameSurface): GameSurface => GameSurface { native }

  width(): double => double(pixelWidth()) / effectiveScale()
  height(): double => double(pixelHeight()) / effectiveScale()
  pixelWidth(): int => if targetPixelWidth >= 0 then targetPixelWidth else this.native.pixelWidth()
  pixelHeight(): int => if targetPixelHeight >= 0 then targetPixelHeight else this.native.pixelHeight()
  scale(): double => if targetScale > 0.0 then targetScale else this.native.scale()

  // True for a headless app's surface, which renders into a texture instead
  // of a window.
  isOffscreen(): bool => this.native.isOffscreen()

  nativeDeviceHandle(): long => this.native.metalDeviceHandle()
  metalDeviceHandle(): long => this.native.metalDeviceHandle()
  nativeCommandQueueHandle(): long => this.native.metalCommandQueueHandle()
  metalCommandQueueHandle(): long => this.native.metalCommandQueueHandle()
  metalLayerHandle(): long => this.native.metalLayerHandle()

  // The same device, sized as a render target of `pixelWidth` x `pixelHeight`
  // at `scale` pixels per point. Cameras and draw helpers use these sizes.
  sizedAs(pixelWidth: int, pixelHeight: int, scale: double): GameSurface {
    sized := GameSurface(this.native)
    sized.targetPixelWidth = pixelWidth
    sized.targetPixelHeight = pixelHeight
    sized.targetScale = scale
    return sized
  }

  private effectiveScale(): double {
    value := scale()
    if value <= 0.0 {
      return 1.0
    }
    return value
  }
}
