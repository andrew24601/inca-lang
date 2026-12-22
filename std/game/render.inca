import {
  NativeDepthTexture,
  NativeRenderFrame,
  NativeRenderPass,
  NativeTexture,
} from "./native"
import { GameSurface } from "./surface"
import { Mat3, Rotation, Transform, Vec3 } from "./transform"
import { Image, PixelAlphaMode, PixelBytes } from "std/image"
import { abs, ceil, cos, sin, tan } from "std/math"

export enum CameraKind {
  Screen,
  Identity,
  Orthographic,
  Perspective,
}

export enum ClearKind {
  None,
  Color,
  Depth,
  ColorDepth,
}

export enum DepthMode {
  Disabled,
  ReadOnly,
  ReadWrite,
}

export enum BlendMode {
  Opaque,
  Alpha,
}

export enum WindingMode {
  Clockwise,
  CounterClockwise,
}

export enum CullMode {
  None,
  Front,
  Back,
}

readonly CLEAR_NONE = 0
readonly CLEAR_COLOR = 1
readonly CLEAR_DEPTH = 2
readonly CLEAR_COLOR_DEPTH = 3

readonly DEPTH_DISABLED = 0
readonly DEPTH_READ_ONLY = 1
readonly DEPTH_READ_WRITE = 2

readonly BLEND_OPAQUE = 0
readonly BLEND_ALPHA = 1

readonly WINDING_CLOCKWISE = 0
readonly WINDING_COUNTER_CLOCKWISE = 1

readonly CULL_NONE = 0
readonly CULL_FRONT = 1
readonly CULL_BACK = 2

function clearKindCode(kind: ClearKind): int {
  return case kind {
    ClearKind.None -> CLEAR_NONE,
    ClearKind.Color -> CLEAR_COLOR,
    ClearKind.Depth -> CLEAR_DEPTH,
    ClearKind.ColorDepth -> CLEAR_COLOR_DEPTH,
  }
}

function depthModeCode(mode: DepthMode): int {
  return case mode {
    DepthMode.Disabled -> DEPTH_DISABLED,
    DepthMode.ReadOnly -> DEPTH_READ_ONLY,
    DepthMode.ReadWrite -> DEPTH_READ_WRITE,
  }
}

function blendModeCode(mode: BlendMode): int {
  return case mode {
    BlendMode.Opaque -> BLEND_OPAQUE,
    BlendMode.Alpha -> BLEND_ALPHA,
  }
}

function windingModeCode(mode: WindingMode): int {
  return case mode {
    WindingMode.Clockwise -> WINDING_CLOCKWISE,
    WindingMode.CounterClockwise -> WINDING_COUNTER_CLOCKWISE,
  }
}

function cullModeCode(mode: CullMode): int {
  return case mode {
    CullMode.None -> CULL_NONE,
    CullMode.Front -> CULL_FRONT,
    CullMode.Back -> CULL_BACK,
  }
}

export struct Color {
  readonly r: double
  readonly g: double
  readonly b: double
  readonly a: double = 1.0

  static readonly black = Color(0.0, 0.0, 0.0)
  static readonly white = Color(1.0, 1.0, 1.0)
  static readonly red = Color(1.0, 0.0, 0.0)
  static readonly blue = Color(0.0, 0.0, 1.0)
  static readonly green = Color(0.0, 1.0, 0.0)
  static readonly transparent = Color(0.0, 0.0, 0.0, 0.0)

  // This color with its alpha multiplied by `amount`.
  fade(amount: double): Color => Color(r, g, b, a * amount)

  // Linear blend toward `other`: 0 is this color, 1 is `other`.
  mix(other: Color, t: double): Color {
    return Color(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t, a + (other.a - a) * t)
  }
}

export struct Point {
  readonly x: double
  readonly y: double
}

export struct Point3 {
  readonly x: double
  readonly y: double
  readonly z: double
}

export struct ClipPoint {
  readonly x: double
  readonly y: double
  readonly z: double
  readonly w: double
}

export struct Mat4 {
  readonly m00: double
  readonly m01: double
  readonly m02: double
  readonly m03: double
  readonly m10: double
  readonly m11: double
  readonly m12: double
  readonly m13: double
  readonly m20: double
  readonly m21: double
  readonly m22: double
  readonly m23: double
  readonly m30: double
  readonly m31: double
  readonly m32: double
  readonly m33: double

  static readonly identity = Mat4 {
      m00: 1.0, m01: 0.0, m02: 0.0, m03: 0.0,
      m10: 0.0, m11: 1.0, m12: 0.0, m13: 0.0,
      m20: 0.0, m21: 0.0, m22: 1.0, m23: 0.0,
      m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
  }

  static translation(x: double, y: double, z: double): Mat4 {
    return Mat4 {
      m00: 1.0, m01: 0.0, m02: 0.0, m03: x,
      m10: 0.0, m11: 1.0, m12: 0.0, m13: y,
      m20: 0.0, m21: 0.0, m22: 1.0, m23: z,
      m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
    }
  }

  static scale(x: double, y: double, z: double): Mat4 {
    return Mat4 {
      m00: x, m01: 0.0, m02: 0.0, m03: 0.0,
      m10: 0.0, m11: y, m12: 0.0, m13: 0.0,
      m20: 0.0, m21: 0.0, m22: z, m23: 0.0,
      m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
    }
  }

  static rotationX(radians: double): Mat4 {
    c := cos(radians)
    s := sin(radians)
    return Mat4 {
      m00: 1.0, m01: 0.0, m02: 0.0, m03: 0.0,
      m10: 0.0, m11: c, m12: -s, m13: 0.0,
      m20: 0.0, m21: s, m22: c, m23: 0.0,
      m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
    }
  }

  static rotationY(radians: double): Mat4 {
    c := cos(radians)
    s := sin(radians)
    return Mat4 {
      m00: c, m01: 0.0, m02: s, m03: 0.0,
      m10: 0.0, m11: 1.0, m12: 0.0, m13: 0.0,
      m20: -s, m21: 0.0, m22: c, m23: 0.0,
      m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
    }
  }

  static rotationZ(radians: double): Mat4 {
    c := cos(radians)
    s := sin(radians)
    return Mat4 {
      m00: c, m01: -s, m02: 0.0, m03: 0.0,
      m10: s, m11: c, m12: 0.0, m13: 0.0,
      m20: 0.0, m21: 0.0, m22: 1.0, m23: 0.0,
      m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
    }
  }

  static orthographic(
    left: double,
    right: double,
    bottom: double,
    top: double,
    nearPlane: double = -1.0,
    farPlane: double = 1.0,
  ): Mat4 {
    return Mat4 {
      m00: 2.0 / (right - left),
      m01: 0.0,
      m02: 0.0,
      m03: -(right + left) / (right - left),
      m10: 0.0,
      m11: 2.0 / (top - bottom),
      m12: 0.0,
      m13: -(top + bottom) / (top - bottom),
      m20: 0.0,
      m21: 0.0,
      m22: 1.0 / (nearPlane - farPlane),
      m23: nearPlane / (nearPlane - farPlane),
      m30: 0.0,
      m31: 0.0,
      m32: 0.0,
      m33: 1.0,
    }
  }

  static perspective(fovYRadians: double, aspect: double, nearPlane: double, farPlane: double): Mat4 {
    f := 1.0 / tan(fovYRadians * 0.5)
    return Mat4 {
      m00: f / aspect,
      m01: 0.0,
      m02: 0.0,
      m03: 0.0,
      m10: 0.0,
      m11: f,
      m12: 0.0,
      m13: 0.0,
      m20: 0.0,
      m21: 0.0,
      m22: farPlane / (nearPlane - farPlane),
      m23: (farPlane * nearPlane) / (nearPlane - farPlane),
      m30: 0.0,
      m31: 0.0,
      m32: -1.0,
      m33: 0.0,
    }
  }

  multiply(other: Mat4): Mat4 {
    return Mat4 {
      m00: m00 * other.m00 + m01 * other.m10 + m02 * other.m20 + m03 * other.m30,
      m01: m00 * other.m01 + m01 * other.m11 + m02 * other.m21 + m03 * other.m31,
      m02: m00 * other.m02 + m01 * other.m12 + m02 * other.m22 + m03 * other.m32,
      m03: m00 * other.m03 + m01 * other.m13 + m02 * other.m23 + m03 * other.m33,
      m10: m10 * other.m00 + m11 * other.m10 + m12 * other.m20 + m13 * other.m30,
      m11: m10 * other.m01 + m11 * other.m11 + m12 * other.m21 + m13 * other.m31,
      m12: m10 * other.m02 + m11 * other.m12 + m12 * other.m22 + m13 * other.m32,
      m13: m10 * other.m03 + m11 * other.m13 + m12 * other.m23 + m13 * other.m33,
      m20: m20 * other.m00 + m21 * other.m10 + m22 * other.m20 + m23 * other.m30,
      m21: m20 * other.m01 + m21 * other.m11 + m22 * other.m21 + m23 * other.m31,
      m22: m20 * other.m02 + m21 * other.m12 + m22 * other.m22 + m23 * other.m32,
      m23: m20 * other.m03 + m21 * other.m13 + m22 * other.m23 + m23 * other.m33,
      m30: m30 * other.m00 + m31 * other.m10 + m32 * other.m20 + m33 * other.m30,
      m31: m30 * other.m01 + m31 * other.m11 + m32 * other.m21 + m33 * other.m31,
      m32: m30 * other.m02 + m31 * other.m12 + m32 * other.m22 + m33 * other.m32,
      m33: m30 * other.m03 + m31 * other.m13 + m32 * other.m23 + m33 * other.m33,
    }
  }

  inverse(): Mat4 {
    b00 := m00 * m11 - m01 * m10
    b01 := m00 * m12 - m02 * m10
    b02 := m00 * m13 - m03 * m10
    b03 := m01 * m12 - m02 * m11
    b04 := m01 * m13 - m03 * m11
    b05 := m02 * m13 - m03 * m12
    b06 := m20 * m31 - m21 * m30
    b07 := m20 * m32 - m22 * m30
    b08 := m20 * m33 - m23 * m30
    b09 := m21 * m32 - m22 * m31
    b10 := m21 * m33 - m23 * m31
    b11 := m22 * m33 - m23 * m32

    det := b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06
    if abs(det) < 0.000001 {
      return Mat4.identity
    }
    invDet := 1.0 / det

    return Mat4 {
      m00: (m11 * b11 - m12 * b10 + m13 * b09) * invDet,
      m01: (-m01 * b11 + m02 * b10 - m03 * b09) * invDet,
      m02: (m31 * b05 - m32 * b04 + m33 * b03) * invDet,
      m03: (-m21 * b05 + m22 * b04 - m23 * b03) * invDet,
      m10: (-m10 * b11 + m12 * b08 - m13 * b07) * invDet,
      m11: (m00 * b11 - m02 * b08 + m03 * b07) * invDet,
      m12: (-m30 * b05 + m32 * b02 - m33 * b01) * invDet,
      m13: (m20 * b05 - m22 * b02 + m23 * b01) * invDet,
      m20: (m10 * b10 - m11 * b08 + m13 * b06) * invDet,
      m21: (-m00 * b10 + m01 * b08 - m03 * b06) * invDet,
      m22: (m30 * b04 - m31 * b02 + m33 * b00) * invDet,
      m23: (-m20 * b04 + m21 * b02 - m23 * b00) * invDet,
      m30: (-m10 * b09 + m11 * b07 - m12 * b06) * invDet,
      m31: (m00 * b09 - m01 * b07 + m02 * b06) * invDet,
      m32: (-m30 * b03 + m31 * b01 - m32 * b00) * invDet,
      m33: (m20 * b03 - m21 * b01 + m22 * b00) * invDet,
    }
  }

  toNormalMat3(): Mat3 {
    a := m00
    b := m01
    c := m02
    d := m10
    e := m11
    f := m12
    g := m20
    h := m21
    i := m22

    det := a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
    if abs(det) < 0.000001 {
      return Mat3.identity()
    }

    invDet := 1.0 / det
    return Mat3 {
      m00: (e * i - f * h) * invDet,
      m01: (f * g - d * i) * invDet,
      m02: (d * h - e * g) * invDet,
      m10: (c * h - b * i) * invDet,
      m11: (a * i - c * g) * invDet,
      m12: (b * g - a * h) * invDet,
      m20: (b * f - c * e) * invDet,
      m21: (c * d - a * f) * invDet,
      m22: (a * e - b * d) * invDet,
    }
  }

  transformPoint(point: Point3): ClipPoint {
    return ClipPoint {
      x: m00 * point.x + m01 * point.y + m02 * point.z + m03,
      y: m10 * point.x + m11 * point.y + m12 * point.z + m13,
      z: m20 * point.x + m21 * point.y + m22 * point.z + m23,
      w: m30 * point.x + m31 * point.y + m32 * point.z + m33,
    }
  }

  projectPoint(point: Point3): Point3 {
    clip := transformPoint(point)
    if abs(clip.w) < 0.000001 {
      return Point3(clip.x, clip.y, clip.z)
    }
    return Point3(clip.x / clip.w, clip.y / clip.w, clip.z / clip.w)
  }
}

export struct Rect {
  readonly x: double
  readonly y: double
  readonly width: double
  readonly height: double

  right(): double => x + width
  bottom(): double => y + height
  center(): Point => Point(x + width / 2.0, y + height / 2.0)

  // Shrunk by `by` on every side (grown when negative).
  inset(by: double): Rect => Rect(x + by, y + by, width - by * 2.0, height - by * 2.0)

  // True when `p` is inside or on an edge (the same rule as `rectContains`).
  contains(p: Point): bool => p.x >= x && p.y >= y && p.x <= x + width && p.y <= y + height
}

export class Texture {
  private native: NativeTexture
  // Pixels per point when the texture is drawn into as a render target.
  private renderScale: double = 1.0

  pixelWidth(): int => native.pixelWidth()
  pixelHeight(): int => native.pixelHeight()
  // Size in points as a render target: Camera.screen() spans this.
  width(): double => double(native.pixelWidth()) / renderScale
  height(): double => double(native.pixelHeight()) / renderScale
  scale(): double => renderScale
  // True for textures made with createRenderTexture, which render passes can
  // draw into and snapshot can read.
  isRenderTarget(): bool => native.isRenderTarget()
  nativeTextureHandle(): long => native.metalTextureHandle()
  metalTextureHandle(): long => nativeTextureHandle()

  // Reads the texture back as premultiplied RGBA pixels, top row first. Only
  // work from frames that have finished is included: read a texture after the
  // onRender (or renderOffscreen) callback that drew it has returned.
  snapshot(surface: GameSurface): Result<PixelBytes, string> {
    try bytes := native.readRgba(surface.nativeCommandQueueHandle())
    return Success { value: PixelBytes(native.pixelWidth(), native.pixelHeight(), bytes, PixelAlphaMode.Premultiplied) }
  }
}

export enum RenderTargetKind {
  Surface,
  Texture,
}

// Where a render pass draws: the app's surface (the window, or the frame
// texture of a headless app) or a render texture.
export class RenderTarget {
  kind: RenderTargetKind = RenderTargetKind.Surface
  texture: Texture | none = none

  static surface(): RenderTarget => RenderTarget {}

  // Draw into `texture`, which must come from createRenderTexture. A depth
  // buffer the size of the texture is attached when the pass uses depth.
  static into(texture: Texture): RenderTarget {
    return RenderTarget { kind: RenderTargetKind.Texture, texture: texture }
  }
}

export class DepthTexture {
  private native: NativeDepthTexture

  pixelWidth(): int => native.pixelWidth()
  pixelHeight(): int => native.pixelHeight()
  nativeTextureHandle(): long => native.metalTextureHandle()
  metalTextureHandle(): long => nativeTextureHandle()
}

export class Atlas {
  texture: Texture
  readonly columns: int
  readonly rows: int

  cellRect(column: int, row: int): Rect {
    cellWidth := double(texture.pixelWidth()) / double(columns)
    cellHeight := double(texture.pixelHeight()) / double(rows)
    return Rect(cellWidth * double(column), cellHeight * double(row), cellWidth, cellHeight)
  }
}

export class Camera {
  readonly kind: CameraKind
  readonly viewProjection: Mat4
  readonly perspectiveFovYRadians: double = 0.0
  readonly perspectiveNear: double = 0.0
  readonly perspectiveFar: double = 0.0
  let transform: Transform = Transform.identity()

  static screen(): Camera {
    return Camera { kind: CameraKind.Screen, viewProjection: Mat4.identity }
  }

  static identity(): Camera {
    return Camera { kind: CameraKind.Identity, viewProjection: Mat4.identity }
  }

  static orthographic(
    left: double,
    right: double,
    bottom: double,
    top: double,
    nearPlane: double = -1.0,
    farPlane: double = 1.0,
  ): Camera {
    return Camera {
      kind: CameraKind.Orthographic,
      viewProjection: Mat4.orthographic(left, right, bottom, top, nearPlane, farPlane),
    }
  }

  static perspective(fovYRadians: double, nearPlane: double, farPlane: double): Camera {
    return Camera {
      kind: CameraKind.Perspective,
      viewProjection: Mat4.identity,
      perspectiveFovYRadians: fovYRadians,
      perspectiveNear: nearPlane,
      perspectiveFar: farPlane,
    }
  }

  withView(view: Mat4): Camera {
    return Camera {
      kind: kind,
      viewProjection: viewProjection.multiply(view),
      perspectiveFovYRadians: perspectiveFovYRadians,
      perspectiveNear: perspectiveNear,
      perspectiveFar: perspectiveFar,
      transform: transform,
    }
  }

  withTransform(transform: Transform): Camera {
    this.transform = transform
    return this
  }

  withPosition(position: Point3): Camera {
    transform = transform.withPosition(position)
    return this
  }

  withRotation(rotation: Rotation): Camera {
    transform = transform.withRotation(rotation)
    return this
  }

  lookAt(target: Point3, up: Vec3 | none = none): Camera {
    direction := Vec3.fromPoint(target).minus(Vec3.fromPoint(transform.position))
    resolvedUp := up ?? Vec3.up
    transform = transform.withRotation(Rotation.lookAt{ direction: direction, up: resolvedUp })
    return this
  }

  withScale(scale: Vec3): Camera {
    transform = transform.withScale(scale)
    return this
  }

  moveBy(delta: Vec3): Camera {
    return moveWorldBy(delta)
  }

  moveWorldBy(delta: Vec3): Camera {
    transform = transform.movedWorldBy(delta)
    return this
  }

  moveLocalBy(delta: Vec3): Camera {
    return withTransform(transform.movedLocalBy(delta))
  }

  rotateLocalBy(delta: Rotation): Camera {
    return withTransform(transform.rotatedLocalBy(delta))
  }

  rotateLocalX(degrees: double): Camera {
    transform = transform.rotatedLocalX(degrees)
    return this
  }

  rotateLocalY(degrees: double): Camera {
    transform = transform.rotatedLocalY(degrees)
    return this
  }

  rotateLocalZ(degrees: double): Camera {
    transform = transform.rotatedLocalZ(degrees)
    return this
  }

  rotateWorldX(degrees: double): Camera {
    transform = transform.rotatedWorldX(degrees)
    return this
  }

  rotateWorldY(degrees: double): Camera {
    transform = transform.rotatedWorldY(degrees)
    return this
  }

  rotateWorldZ(degrees: double): Camera {
    transform = transform.rotatedWorldZ(degrees)
    return this
  }

  scaleBy(factor: double): Camera {
    transform = transform.scaledBy(factor)
    return this
  }

  scaleByVec(factor: Vec3): Camera {
    transform = transform.scaledByVec(factor)
    return this
  }

  matrix(surface: GameSurface): Mat4 {
    cameraView := transform.toInverseMat4()
    if kind == CameraKind.Screen {
      width := surface.width()
      height := surface.height()
      projection := Mat4 {
        m00: 2.0 / width, m01: 0.0, m02: 0.0, m03: -1.0,
        m10: 0.0, m11: -2.0 / height, m12: 0.0, m13: 1.0,
        m20: 0.0, m21: 0.0, m22: 1.0, m23: 0.0,
        m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
      }
      return projection.multiply(cameraView)
    }
    if kind == CameraKind.Perspective {
      aspect := surface.width() / surface.height()
      projection := Mat4.perspective(perspectiveFovYRadians, aspect, perspectiveNear, perspectiveFar)
      return projection.multiply(viewProjection).multiply(cameraView)
    }
    return viewProjection.multiply(cameraView)
  }

  project(surface: GameSurface, point: Point3): ClipPoint {
    return matrix(surface).transformPoint(point)
  }
}

export class Clear {
  readonly kind: ClearKind
  readonly colorValue: Color
  readonly depthValue: double

  static disabled(): Clear {
    return Clear {
      kind: ClearKind.None,
      colorValue: Color.transparent,
      depthValue: 1.0,
    }
  }

  static color(colorValue: Color): Clear {
    return Clear {
      kind: ClearKind.Color,
      colorValue: colorValue,
      depthValue: 1.0,
    }
  }

  static depth(depthValue: double): Clear {
    return Clear {
      kind: ClearKind.Depth,
      colorValue: Color.transparent,
      depthValue: depthValue,
    }
  }

  static colorDepth(colorValue: Color, depthValue: double): Clear {
    return Clear {
      kind: ClearKind.ColorDepth,
      colorValue: colorValue,
      depthValue: depthValue,
    }
  }
}

export struct Depth {
  readonly mode: DepthMode

  static disabled(): Depth {
    return Depth { mode: DepthMode.Disabled }
  }

  static readOnly(): Depth {
    return Depth { mode: DepthMode.ReadOnly }
  }

  static readWrite(): Depth {
    return Depth { mode: DepthMode.ReadWrite }
  }
}

export struct Blend {
  readonly mode: BlendMode

  static opaque(): Blend {
    return Blend { mode: BlendMode.Opaque }
  }

  static alpha(): Blend {
    return Blend { mode: BlendMode.Alpha }
  }
}

export class RenderPassDescriptor {
  camera: Camera = Camera {
    kind: CameraKind.Screen,
    viewProjection: Mat4 {
      m00: 1.0, m01: 0.0, m02: 0.0, m03: 0.0,
      m10: 0.0, m11: 1.0, m12: 0.0, m13: 0.0,
      m20: 0.0, m21: 0.0, m22: 1.0, m23: 0.0,
      m30: 0.0, m31: 0.0, m32: 0.0, m33: 1.0,
    },
  }
  clear: Clear = Clear {
    kind: ClearKind.None,
    colorValue: Color { r: 0.0, g: 0.0, b: 0.0, a: 0.0 },
    depthValue: 1.0,
  }
  depth: Depth = Depth { mode: DepthMode.Disabled }
  blend: Blend = Blend { mode: BlendMode.Opaque }
  winding: WindingMode = .CounterClockwise
  cull: CullMode = .None
  target: RenderTarget = RenderTarget {}
}

export class RenderPass {
  private gameSurface: GameSurface
  private passCamera: Camera
  private readonly passBlendModeCode: int
  private native: NativeRenderPass

  surface(): GameSurface => gameSurface
  camera(): Camera => passCamera
  nativeCommandEncoderHandle(): long => native.metalRenderCommandEncoderHandle()
  metalRenderCommandEncoderHandle(): long => nativeCommandEncoderHandle()
  metalCommandBufferHandle(): long => native.metalCommandBufferHandle()
  metalDeviceHandle(): long => native.metalDeviceHandle()
  nativeBlendModeCode(): int => passBlendModeCode
  hasColorAttachment(): bool => native.hasColorAttachment()
  hasDepthAttachment(): bool => native.hasDepthAttachment()
}

export class Renderer {
  private gameSurface: GameSurface
  private nativeFrame: NativeRenderFrame
  // A renderOffscreen frame: it has no window drawable to draw into.
  private offscreen: bool = false
  private let isFinished: bool = false

  surface(): GameSurface => gameSurface

  loadTexture(path: string): Result<Texture, string> {
    return loadTextureForSurface(gameSurface, path)
  }

  createTexture(image: Image): Result<Texture, string> {
    return createTextureForSurface(gameSurface, image)
  }

  createTextureFromPixels(pixels: PixelBytes): Result<Texture, string> {
    return createTextureFromPixelsForSurface(gameSurface, pixels)
  }

  createDepthTexture(pixelWidth: int, pixelHeight: int): Result<DepthTexture, string> {
    return createDepthTextureForSurface(gameSurface, pixelWidth, pixelHeight)
  }

  createRenderTexture(width: double, height: double, scale: double = 1.0): Result<Texture, string> {
    return createRenderTextureForSurface(gameSurface, width, height, scale)
  }

  pass(desc: RenderPassDescriptor, draw: (pass: RenderPass): none): none {
    let passSurface = gameSurface
    let nativePass: NativeRenderPass | none = none
    if desc.target.kind == RenderTargetKind.Texture {
      texture := desc.target.texture else {
        panic("RenderTarget.into needs a texture")
      }
      if !texture.isRenderTarget() {
        panic("render passes can only draw into textures made with createRenderTexture")
      }
      passSurface = gameSurface.sizedAs(texture.pixelWidth(), texture.pixelHeight(), texture.scale())
      nativePass = nativeFrame.beginTexturePass(
        texture.native,
        clearKindCode(desc.clear.kind),
        desc.clear.colorValue.r,
        desc.clear.colorValue.g,
        desc.clear.colorValue.b,
        desc.clear.colorValue.a,
        desc.clear.depthValue,
        depthModeCode(desc.depth.mode),
        blendModeCode(desc.blend.mode),
        windingModeCode(desc.winding),
        cullModeCode(desc.cull),
      )
    } else {
      if offscreen && !gameSurface.isOffscreen() {
        panic("renderOffscreen can only draw into render textures")
      }
      nativePass = nativeFrame.beginPass(
        clearKindCode(desc.clear.kind),
        desc.clear.colorValue.r,
        desc.clear.colorValue.g,
        desc.clear.colorValue.b,
        desc.clear.colorValue.a,
        desc.clear.depthValue,
        depthModeCode(desc.depth.mode),
        blendModeCode(desc.blend.mode),
        windingModeCode(desc.winding),
        cullModeCode(desc.cull),
      )
    }
    started := nativePass!

    renderPass := RenderPass {
      gameSurface: passSurface,
      passCamera: desc.camera,
      passBlendModeCode: blendModeCode(desc.blend.mode),
      native: started,
    }
    draw(renderPass)
    started.end()
  }

  depthPass(texture: DepthTexture, desc: RenderPassDescriptor, draw: (pass: RenderPass): none): none {
    nativePass := nativeFrame.beginDepthPass(
      texture.native,
      desc.clear.depthValue,
      depthModeCode(desc.depth.mode),
      blendModeCode(desc.blend.mode),
      windingModeCode(desc.winding),
      cullModeCode(desc.cull),
    )

    renderPass := RenderPass {
      gameSurface: gameSurface.sizedAs(texture.pixelWidth(), texture.pixelHeight(), 1.0),
      passCamera: desc.camera,
      passBlendModeCode: blendModeCode(desc.blend.mode),
      native: nativePass,
    }
    draw(renderPass)
    nativePass.end()
  }

  finish(): none {
    if isFinished {
      return
    }
    isFinished = true
    nativeFrame.commit()
  }
}

export function createRenderer(surface: GameSurface, nativeFrame: NativeRenderFrame): Renderer {
  return Renderer {
    gameSurface: surface,
    nativeFrame: nativeFrame,
  }
}

// A renderer for a frame drawn outside the display loop. Only passes into
// render textures draw anything (or the surface of a headless app), and
// finishing it waits for the GPU.
export function createOffscreenRenderer(surface: GameSurface, nativeFrame: NativeRenderFrame): Renderer {
  return Renderer {
    gameSurface: surface,
    nativeFrame: nativeFrame,
    offscreen: true,
  }
}

// A texture of `width` x `height` points at `scale` pixels per point that
// render passes can draw into (RenderTarget.into), that draw helpers can
// sample like any texture, and that snapshot can read back.
export function createRenderTextureForSurface(
  surface: GameSurface,
  width: double,
  height: double,
  scale: double = 1.0,
): Result<Texture, string> {
  pixelScale := if scale > 0.0 then scale else 1.0
  pixelWidth := int(ceil(width * pixelScale))
  pixelHeight := int(ceil(height * pixelScale))
  return case NativeTexture.createRenderTarget(pixelWidth, pixelHeight, surface.nativeDeviceHandle()) {
    success: Success -> Success { value: Texture { native: success.value, renderScale: pixelScale } },
    failure: Failure -> Failure { error: failure.error },
  }
}

export function createTexture(native: NativeTexture): Texture {
  return Texture { native: native }
}

export function createDepthTexture(native: NativeDepthTexture): DepthTexture {
  return DepthTexture { native: native }
}

export function createDepthTextureForSurface(surface: GameSurface, pixelWidth: int, pixelHeight: int): Result<DepthTexture, string> {
  return case NativeDepthTexture.create(pixelWidth, pixelHeight, surface.metalDeviceHandle()) {
    success: Success -> Success { value: createDepthTexture(success.value) },
    failure: Failure -> Failure { error: failure.error },
  }
}

export function loadTextureForSurface(surface: GameSurface, path: string): Result<Texture, string> {
  return case NativeTexture.load(path, surface.metalDeviceHandle()) {
    s: Success -> Success {
      value: createTexture(s.value)
    },
    f: Failure -> Failure {
      error: f.error
    }
  }
}

export function createTextureForSurface(surface: GameSurface, image: Image): Result<Texture, string> {
  pixels := image.pixelBytes(PixelAlphaMode.Straight) else error {
    return Failure { error: error.message }
  }
  return createTextureFromPixelsForSurface(surface, pixels)
}

export function createTextureFromPixelsForSurface(surface: GameSurface, pixels: PixelBytes): Result<Texture, string> {
  return case NativeTexture.createRgba(
    pixels.bytes,
    pixels.width,
    pixels.height,
    pixels.alphaMode.value,
    surface.metalDeviceHandle(),
  ) {
    success: Success -> Success { value: createTexture(success.value) },
    failure: Failure -> Failure { error: failure.error },
  }
}
