import { Assert } from "std/assert"
import { approxEqual } from "std/math"

import {
  Color,
  Point,
  TextAlign,
  BitmapFontData,
  TextLayoutOptions,
  createTextMeshSpec,
  intrinsicBitmapFontData,
  measureText,
  parseBitmapFontData,
} from "std/game"

readonly FONT_TEXT =
  "info face=\"Tiny Font\" size=16 bold=0 italic=0 charset=\"\" unicode=1 stretchH=100 smooth=1 aa=1 padding=0,0,0,0 spacing=1,1\n" +
  "common lineHeight=10 base=8 scaleW=64 scaleH=32 pages=1 packed=0\n" +
  "page id=0 file=\"tiny font.png\"\n" +
  "chars count=8\n" +
  "char id=32 x=0 y=0 width=0 height=0 xoffset=0 yoffset=0 xadvance=3 page=0 chnl=15\n" +
  "char id=63 x=48 y=0 width=4 height=7 xoffset=0 yoffset=1 xadvance=5 page=0 chnl=15\n" +
  "char id=65 x=0 y=0 width=5 height=7 xoffset=1 yoffset=2 xadvance=6 page=0 chnl=15\n" +
  "char id=66 x=8 y=0 width=4 height=7 xoffset=0 yoffset=2 xadvance=5 page=0 chnl=15\n" +
  "char id=67 x=16 y=0 width=5 height=7 xoffset=0 yoffset=2 xadvance=6 page=0 chnl=15\n" +
  "char id=233 x=24 y=0 width=5 height=7 xoffset=0 yoffset=2 xadvance=7 page=0 chnl=15\n" +
  "char id=8364 x=32 y=0 width=6 height=7 xoffset=0 yoffset=2 xadvance=8 page=0 chnl=15\n" +
  "char id=128512 x=40 y=0 width=7 height=7 xoffset=0 yoffset=2 xadvance=9 page=0 chnl=15\n" +
  "kernings count=1\n" +
  "kerning first=65 second=66 amount=-1\n"

function requireFont(): BitmapFontData {
  parsed := parseBitmapFontData(FONT_TEXT, "tiny.fnt")
  return parsed!
}

function assertApprox(actual: double, expected: double): none {
  Assert.isTrue(approxEqual(actual, expected), "expected ${actual} to approximately equal ${expected}")
}

export function testParseBitmapFontReadsMetricsGlyphsKerningAndTextureFile(): none {
  font := requireFont()
  glyphA := font.glyph(65) else {
    Assert.fail("expected A glyph")
    return
  }

  Assert.equal(font.lineHeight, 10)
  Assert.equal(font.base, 8)
  Assert.equal(font.scaleWidth, 64)
  Assert.equal(font.scaleHeight, 32)
  Assert.equal(font.textureFile, "tiny font.png")
  Assert.equal(glyphA.xOffset, 1)
  Assert.equal(glyphA.xAdvance, 6)
  Assert.equal(font.kerning(65, 66), -1)
  Assert.equal(font.kerning(66, 65), 0)
  Assert.equal(font.spacingX, 1)
  Assert.equal(font.spacingY, 1)
}

export function testParseBitmapFontRejectsMalformedSpacing(): none {
  malformed := parseBitmapFontData(FONT_TEXT.replaceAll("spacing=1,1", "spacing=1"))
  Assert.isTrue(malformed.isFailure())
}

export function testCreateTextMeshSpecKeepsQuadsOnGlyphRectsWithoutSpacing(): none {
  font := parseBitmapFontData(FONT_TEXT.replaceAll("spacing=1,1", "spacing=0,0"))!
  spec := createTextMeshSpec(font, "B")

  assertApprox(spec.positions[0].x, 0.0)
  assertApprox(spec.positions[0].y, 2.0)
  assertApprox(spec.positions[2].x, 4.0)
  assertApprox(spec.positions[2].y, 9.0)
  assertApprox(spec.uvs[0].x, 8.0 / 64.0)
  assertApprox(spec.uvs[2].x, 12.0 / 64.0)
  assertApprox(spec.uvs[2].y, 7.0 / 32.0)
}

export function testCreateTextMeshSpecExtendsIntrinsicGlyphsIntoGutter(): none {
  font := intrinsicBitmapFontData()!
  glyph := font.glyph(68) else {
    Assert.fail("expected D glyph")
    return
  }
  spec := createTextMeshSpec(font, "D")

  assertApprox(spec.positions[0].x, double(glyph.xOffset) - 1.0)
  assertApprox(spec.positions[2].x, double(glyph.xOffset + glyph.width) + 1.0)
  assertApprox(spec.uvs[0].x, double(glyph.x - 1) / 256.0)
  assertApprox(spec.uvs[2].y, double(glyph.y + glyph.height + 1) / 256.0)
}

export function testIntrinsicBitmapFontDataIsUseful(): none {
  font := intrinsicBitmapFontData()!

  Assert.equal(font.lineHeight, 19)
  Assert.equal(font.base, 15)
  Assert.equal(font.scaleWidth, 256)
  Assert.equal(font.scaleHeight, 256)
  Assert.equal(font.spacingX, 2)
  Assert.equal(font.spacingY, 2)
  Assert.isTrue(font.glyph(32) != none, "expected a space glyph")
  Assert.isTrue(font.glyph(63) != none, "expected a fallback glyph")
  Assert.isTrue(font.glyph(65) != none, "expected a Latin glyph")
  Assert.isTrue(font.glyph(8364) != none, "expected a euro glyph")
}

export function testParseBitmapFontRejectsMalformedInput(): none {
  missingCommon := parseBitmapFontData("char id=65 x=0 y=0 width=1 height=1 xoffset=0 yoffset=0 xadvance=1\n")
  badNumber := parseBitmapFontData(
    "common lineHeight=nope base=8 scaleW=64 scaleH=32 pages=1\n" +
    "char id=65 x=0 y=0 width=1 height=1 xoffset=0 yoffset=0 xadvance=1\n",
  )
  multiPage := parseBitmapFontData(
    "common lineHeight=10 base=8 scaleW=64 scaleH=32 pages=2\n" +
    "char id=65 x=0 y=0 width=1 height=1 xoffset=0 yoffset=0 xadvance=1 page=0\n",
  )

  Assert.isTrue(missingCommon.isFailure())
  Assert.isTrue(badNumber.isFailure())
  Assert.isTrue(multiPage.isFailure())
}

export function testParseBitmapFontRejectsMissingAndNonzeroPages(): none {
  missingPage := parseBitmapFontData(
    "common lineHeight=10 base=8 scaleW=64 scaleH=32 pages=1\n" +
    "char id=65 x=0 y=0 width=1 height=1 xoffset=0 yoffset=0 xadvance=1 page=0\n",
  )
  nonzeroPage := parseBitmapFontData(
    "common lineHeight=10 base=8 scaleW=64 scaleH=32 pages=1\n" +
    "page id=1 file=\"tiny.png\"\n" +
    "char id=65 x=0 y=0 width=1 height=1 xoffset=0 yoffset=0 xadvance=1 page=0\n",
  )

  Assert.isTrue(missingPage.isFailure())
  Assert.isTrue(nonzeroPage.isFailure())
}

export function testMeasureTextHandlesKerningLinesAndWrap(): none {
  font := requireFont()

  kerned := measureText(font, "AB")
  multiline := measureText(font, "A\nBC")
  wrapped := measureText(font, "A BC", TextLayoutOptions { maxWidth: 8.0 })

  assertApprox(kerned.width, 10.0)
  assertApprox(kerned.height, 10.0)
  Assert.equal(kerned.lineCount, 1)
  assertApprox(multiline.width, 11.0)
  assertApprox(multiline.height, 20.0)
  Assert.equal(multiline.lineCount, 2)
  assertApprox(wrapped.width, 6.0)
  assertApprox(wrapped.height, 30.0)
  Assert.equal(wrapped.lineCount, 3)
}

export function testMeasureTextDecodesUtf8Codepoints(): none {
  font := requireFont()

  measured := measureText(font, "Aé€😀")

  assertApprox(measured.width, 30.0)
  Assert.equal(measured.lineCount, 1)
}

export function testCreateTextMeshSpecEmitsOneQuadPerUtf8Codepoint(): none {
  font := requireFont()

  spec := createTextMeshSpec(font, "é€😀")

  Assert.equal(spec.vertexCount(), 12)
  Assert.equal(spec.indexCount(), 18)
}

export function testCreateTextMeshSpecAllowsTextWithNoDrawableGlyphs(): none {
  font := requireFont()

  empty := createTextMeshSpec(font, "")
  spaces := createTextMeshSpec(font, "   ")

  Assert.equal(empty.vertexCount(), 0)
  Assert.equal(empty.indexCount(), 0)
  Assert.equal(spaces.vertexCount(), 0)
  Assert.equal(spaces.indexCount(), 0)
}

export function testCreateTextMeshSpecBuildsGlyphQuadsAndUvs(): none {
  font := requireFont()
  spec := createTextMeshSpec(
    font,
    "AB",
    TextLayoutOptions {
      position: Point(10.0, 20.0),
      z: 2.0,
      color: Color(0.25, 0.5, 0.75, 0.9),
    },
  )

  Assert.equal(spec.vertexCount(), 8)
  Assert.equal(spec.indexCount(), 12)
  assertApprox(spec.positions[0].x, 11.0)
  assertApprox(spec.positions[0].y, 22.0)
  assertApprox(spec.positions[0].z, 2.0)
  // spacing=1,1 lets quads extend half a texel past each glyph rect, except
  // where the rect touches the atlas edge (A sits at 0,0).
  assertApprox(spec.positions[2].x, 16.5)
  assertApprox(spec.positions[2].y, 29.5)
  assertApprox(spec.positions[4].x, 14.5)
  assertApprox(spec.positions[4].y, 22.0)
  assertApprox(spec.uvs[0].x, 0.0)
  assertApprox(spec.uvs[0].y, 0.0)
  assertApprox(spec.uvs[2].x, 5.5 / 64.0)
  assertApprox(spec.uvs[2].y, 7.5 / 32.0)
  assertApprox(spec.uvs[4].x, 7.5 / 64.0)
  Assert.equal(spec.colors[0].r, 0.25)
  Assert.equal(spec.colors[0].a, 0.9)
  Assert.equal(spec.indices[0], 0)
  Assert.equal(spec.indices[5], 3)
}

export function testCreateTextMeshSpecAlignsWithinMaxWidth(): none {
  font := requireFont()
  centered := createTextMeshSpec(
    font,
    "A",
    TextLayoutOptions {
      maxWidth: 20.0,
      align: TextAlign.Center,
    },
  )
  right := createTextMeshSpec(
    font,
    "A",
    TextLayoutOptions {
      maxWidth: 20.0,
      align: TextAlign.Right,
    },
  )

  assertApprox(centered.positions[0].x, 8.0)
  assertApprox(right.positions[0].x, 15.0)
}
