# SVG export compatibility

The exporter serializes EditorCore geometry. It does not read the Metal drawable
or rasterize the design. Unsupported features fail explicitly instead of being
silently dropped. This table describes the current implementation, not a claim
of full Sketch or SVG interoperability.

| Feature | Current behavior |
| --- | --- |
| Resolved vector fill regions, translation, rotation, scale | Exported as tessellated paths; source winding and holes retained |
| Pure color fills and centered solid strokes | Exported |
| Layer and ancestor opacity | SVG group compositing |
| Linear gradient fills | User-space endpoints and affine gradient transform |
| Radial gradient fills | Unit circle mapped to serialized major/minor axes |
| Stop color, alpha, opacity and position | Preserved; stable order at coincident positions |
| Angular gradients, gradient strokes | Explicit unsupported error |
| PNG/JPEG bitmap nodes | Original bytes embedded; fit/fill/crop, flips and one solid alpha tint |
| Embedded PNG/JPEG image fills | Tile/fill/stretch, source tile scale and paint coverage |
| Ordinary text | Core Text shaped glyph outlines; wrapping, alignment, runs and embedded fonts |
| Color glyphs, text gradient/multiple fills/strokes | Explicit unsupported error |
| Symbols | Explicit unsupported error |
| Adjusted, EXIF-oriented, multiframe or other image encodings | Explicit unsupported error |
| Missing images, unknown image-fill modes, rotated/flipped image fills | Explicit unsupported error |
| Closed painted Sketch shape groups | Resolved parent paint once; Boolean operands are not painted separately |
| Painted shape groups containing open paths | Explicit unsupported error |
| Masks, enabled effects, blend modes | Explicit unsupported error; disabled effects do not block export |
| Inside/outside strokes, dashes, arrowheads | Explicit unsupported error |
| Nonuniformly scaled centered strokes | Butt cap / miter join supported; other cap/join combinations rejected |
| Stack first-on-top order | Children serialized in reverse paint order |
| Empty, nonfinite, zero-axis or nonpositive-ratio gradients | Explicit error; no guessed replacement |

## Geometry and specification

For a node rectangle `(x,y,w,h)`, normalized `from` and `to` map to
`(x + fromX*w, y + fromY*h)` and `(x + toX*w, y + toY*h)`.
Linear gradients retain those local coordinates and apply the complete layer
and ancestor affine matrix through `gradientTransform`.
Radial gradients map the unit circle to basis vectors `(dx,dy)` and
`(-dy*aspectRatio, dx*aspectRatio)`, centered at `from`, then apply that matrix.
This preserves the serialized ellipse axes and their orientation.

Specification: [SVG paint servers](https://www.w3.org/TR/SVG/latest/pservers.html).
The conversion is confined to SVG output; no importer fields or Metal uniforms,
shaders, attachments, passes, or render ordering were changed.

## Verification on 2026-12-14

- Five targeted Swift tests passed, covering solid output, unsupported angular
  paint, layer opacity, linear geometry/transforms/stop alpha, radial axis
  ratio, and invalid gradient data.
- EditorCore was independently compiled from the current source tree and used
  to export actual linear and radial SVG files. librsvg successfully decoded
  both. A 100×100 ellipse with red→blue stops and a 0.5 radial axis ratio gave
  major-half `(125,0,130)` and minor-half `(127,0,128)` samples; linear half-axis
  was `(125,0,130)`. The slight difference is pixel-center sampling. These are
  external exported-artifact checks, not CPU canvas rendering.
- Application Archive validation is recorded in the release plan.

Still required: application UI export validation with representative documents,
compound contour coverage, remaining feature implementation, and broader
interoperability checks. Passing these samples does not prove full parity.


## Image export verification — 2026-12-14

The exporter reads ImageIO source metadata but does not decode source pixels or
rasterize canvas content. Original encoded data is embedded in a data URI.
Bitmap nodes use SVG images and clip paths. Image fills use a user-space pattern
with a local viewBox so nonzero document coordinates do not displace content
outside its tile. Tile dimensions come from source pixel dimensions and the
serialized scale. Fill mode preserves aspect and crops; stretch mode maps to the
complete tile. Image-fill opacity includes the existing Metal path's average
stop-opacity coverage. Bitmap solid tint is expressed as an alpha-preserving SVG
color matrix; it does not modify source image bytes.

Nine SVG tests pass, covering the prior vector/gradient cases plus embedded
bytes, fit/crop, flip matrix, image tint opacity, tile size, nonzero tile origin,
coverage and unsupported image conditions. A current-source fixture was exported
and decoded by librsvg in seven variants: fit, crop, horizontal flip, tile,
aspect fill, stretch and tint. Red/blue channel checks verified direction and
repeated tile placement; fit retained transparent padding and tint retained
approximately 0.5 alpha.

The sandbox `larkdraw-svg-images.xcarchive` builds and passes strict signature
verification. In the application UI, a test document containing a bitmap and a
linear gradient was opened, its group selected, and File > Export used to save
a temporary SVG file. XML inspection found the exact
source bytes and a linear paint server. librsvg decoded it to 180×80; source
red/blue halves, transparent padding and gradient midpoint were checked.
The test application was quit and the final inventory showed no larkdraw
instance. This is representative Archive UI coverage, not full interoperability.

Still required: text, symbols, masks/effects, compound geometry, other stroke
modes and image adjustments, plus broader documents and external readers.


## Outlined text verification — 2026-12-14

Text exports as vector glyph outlines, rather than editable SVG text. The SVG
therefore does not require the destination machine to install the document's
fonts. Core Text performs shaping and line layout; its glyph paths are written
as line/quadratic/cubic commands, preserving holes with nonzero winding. This
prepares immutable geometry only: no text bitmap, CGContext or canvas pixel
readback is used by the exporter.

The export layout follows the existing text placement at 1×: fixed-width word
wrapping, auto-width alignment anchors, explicit line breaks, line spacing and
height, vertical alignment and serialized glyph-frame placement. Layer affine
transforms and clipping are retained. Run color/alpha replace the base text
paint on their ranges, matching current text semantics. Upper/lowercase and
font-feature attributes are passed through the same shaping inputs. Embedded
font descriptors come from the document bytes and are supplied by the canvas
controller's SVG entry point; no font is registered or bundled into the SVG.
Missing installed fonts follow the same system-font fallback as the current
editor. Color fonts and unsupported text paints fail explicitly.

Fifteen SVG regressions pass. Text coverage includes wrapping and bottom
alignment, run alpha, uppercase equivalence, mixed Chinese/Latin glyph
positions, embedded descriptor use, curve serialization and color-glyph
rejection. System font bytes used in one local test are not committed assets.
Independent librsvg decoding produced the expected multiline red/blue artwork;
a sample inside the letter O's counter was fully transparent.

The `larkdraw-svg-text.xcarchive` builds and passes strict signature checks. Its
application UI opened a temporary document containing an embedded Times font
and red Latin / blue Chinese lines, selected the text layer and exported through
File > Export. The resulting temporary SVG file
contains fourteen painted glyph paths, both run colors, and no text/image
nodes. librsvg decodes it to 220×100 with both lines visible. The test instance
was quit and absent from the final running-app inventory.

This is not complete text interoperability proof: complex scripts, all font
features, very large paragraphs, arbitrary imported glyph metrics and all
supported system versions still need broader comparison. Future editor layout
changes must update export placement and its fixtures together. Symbols,
masks/effects, compound geometry and remaining stroke modes are still pending.


## Compound geometry and stroke verification — 2026-12-14

Fill output now serializes the complete resolved GeometryMesh triangle region as
one consistently wound SVG path per paint. This retains even-odd holes, nonzero
winding and Boolean subtraction, and applies paint opacity once. Closed painted
Sketch shape groups use their resolved parent geometry and suppress operand
paints. These are tessellated vector regions, not editable source Bézier control
points. No importer or Metal rendering code changes are involved.

Centered stroke width follows the existing Metal polyline operation: transform
the centerline, then apply the style width in world coordinates. Nonuniform scale
is accepted for butt caps and miter joins. Vector stroke bounds include diagonal
square caps and acute miters rather than merely expanding a centerline rectangle.
Exact transformed round/square cap and join parity still needs broader checks.

Twenty SVG tests pass, including source winding, parent paint suppression, Boolean
subtraction, transformed stroke width, cap/miter bounds and stack paint order.
A current-source fixture decoded by librsvg has green shell alpha 0.501961 and
a fully transparent hole; a nonuniformly scaled stroke decodes to 40×4 pixels.
The local adhoc `larkdraw-svg-compound.xcarchive` passes the full archive verifier.

Application-menu export of this compound fixture remains unverified: native
window automation lost the window after opening the document and a single retry
also failed. A process sample showed the AppKit event loop waiting, which does
not establish successful UI export. Both sequential test instances were cleaned;
the final app inventory contained no running larkdraw instance.

Remaining work includes symbols, masks/enabled effects, additional stroke modes,
image adjustments, representative UI compound export and wider interoperability
and supported-system validation. Earlier sections describe their dated stages.


## Compound application export acceptance — 2026-12-14

The latest sandbox Archive reopened the original compound fixture from Recent,
selected SVG Compound Acceptance (parent group, not an operand), and used the
File Export command via Command-E. NSSavePanel wrote
a temporary SVG file. XML assertions confirm a
100×100 viewBox and exactly one green path at fill-opacity 0.5; operand blue
paints are absent. Independent librsvg decoding produced shell pixel (10,10)
`srgba(0,255,0,0.501961)` and hole pixel (50,50) `srgba(0,0,0,0)`.
This closes the earlier unverified application-menu export case for this fixture.

The application was quit and absent from the final native inventory. Recovery
catalog cleanup and absence of session.lock were checked afterward. This does
not establish arbitrary Boolean/source documents or remaining unsupported SVG
styles; the feature table and wider interoperability gates still apply.
