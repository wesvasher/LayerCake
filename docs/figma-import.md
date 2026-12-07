# Importing Figma files

A design for File → Import… taking a Figma `.fig` file, based on decoding
"Design Project Wes 1.fig" (155 MB, 2 pages plus Figma's internal page,
10,505 layers, 368 images). Comments, prototyping, variables and plugin data
are left out.

## What's inside a .fig file

- **A zip archive** (entries stored, not compressed) holding `canvas.fig`,
  `images/<sha1>` (PNG and JPEG, named by hash), `thumbnail.png` and
  `meta.json` (file name, canvas color).
- **`canvas.fig`**: the header `fig-kiwi`, a version number (110 here), then
  two length-prefixed chunks:
  1. the **schema**, raw-deflate compressed: 675 type definitions in Evan
     Wallace's Kiwi format. The file describes itself, so the decoder reads
     the schema first and never hard-codes field numbers.
  2. the **document**, zstd compressed (older files use deflate): one
     `Message` whose `nodeChanges` is a flat list of every node, each with a
     `guid` and a `parentIndex` (parent guid plus a fractional-index
     `position` string that orders siblings), and `blobs`, binary data that
     nodes refer to by index (path geometry, vector networks).
- **Path geometry** blobs are a byte stream of commands, each followed by
  little-endian float32s: 0 close, 1 move (x y), 2 line (x y),
  3 quad (x1 y1 x y), 4 cubic (x1 y1 x2 y2 x y). Coordinates are in the
  node's own box.
- **Images**: an `IMAGE` paint names its file by `image.hash` (hex SHA-1),
  which is the file name under `images/`.

Decoding needs zstd, which macOS doesn't provide. LayerCake would add
Facebook's zstd as a Swift package (BSD license, decompressor only).

## What this file uses

| Figma | Count | Notes |
|---|---:|---|
| Pages | 2 (+1 internal) | "OLD", "Website"; "Internal Only Canvas" is Figma's |
| Top-level frames | 333 | become artboards |
| Nested frames | ~980 | frames inside frames, inside components too |
| Frames that clip their contents | 1,400 | nearly every frame |
| Vectors | 5,346 | mostly icons inside components |
| Text | 1,738 | |
| Rectangles | 1,565 | |
| Component instances | 314 (100 components) | 223 with overrides |
| Auto layout frames | 243 | positions are already laid out in the file |
| Ellipses, lines, stars | 80, 32, 2 | |
| Boolean operations | 12 | result geometry is stored |
| Fills | 8,491 solid, 216 image, 18 gradient | 261 fills with their own opacity, 9 layers with 2+ fills |
| Strokes | 508 layers | 288 inside, 27 center, 20 outside on shapes; 131 centered on vectors; 5 dashed; 7 gradient |
| Effects | 210 drop shadows, 20 inner shadows, 19 layer blurs, 12 background blurs | |
| Corners | 643 rounded, 412 smoothed, 22 per-corner | |
| Masks | 56 | |
| Rotated / flipped | 66 / 67 | |
| Hidden / locked | 377 / some | |
| Blend modes | 18 multiply | |
| Text details | line height in % 981, px 269, auto 488; letter spacing in % 241 | 1,499 auto width, 222 auto height |
| | 89 vertically centered, 60 upper or title case, 49 lists, 33 paragraph spacing, 13 mixed styles, 12 links | |
| Fonts | 39 families | Inter, Open Sans, Rubik, Roboto, SF Pro… only 2 are installed on this Mac |

Figma stores each text layer's laid-out glyph outlines (1,881 of 1,885) and
each instance's resolved contents (398 of 410), so the importer can match
Figma's look without redoing Figma's text layout or auto layout.

## How it maps to LayerCake

**Direct**
- Page → canvas (page name, canvas color). The internal page is skipped.
- Top-level frame → artboard (name, position, size, solid background).
- Items loose on a page → loose on that canvas.
- Rectangle → rectangle (corner radii, per-corner, smoothing, opacity,
  rotation, flip, hidden, locked).
- Ellipse → ellipse. Line → line.
- Vector, star, boolean operation, polygon → vector layer from its geometry.
- Text → text layer (string, font, size, weight, italic, alignment, line
  height, letter spacing, auto width / auto height / fixed). Percent line
  height and letter spacing are turned into points.
- Image fill on a rectangle → image layer with the same corners.
- Group → group.

**Approximated**
- Nested frame → group. Its background becomes a rectangle at the bottom
  of the group. Its clipping is lost (see gaps).
- Component instance → group of its resolved contents; the link to the
  component is not kept.
- Auto layout → the positions Figma computed; nothing re-flows.
- A fill's own opacity → folded into the fill color's alpha.
- Font not installed → system font for now (see gaps).
- Several fills → the topmost visible solid fill.

**Dropped, and counted in an import summary**
- Strokes on shapes and text, shadows, blurs, masks, gradients, blend
  modes, mixed text styles, lists, text case, links.

## What LayerCake is missing, most needed first

Ranked by how often this file uses it and how different designs look without it.

1. **Clipping, and frames inside frames.** Most Figma frames clip their
   contents and many have their own fill and corners. Without clipping,
   cards, image crops and scrolling lists spill out. Suggest: groups can
   have a fill, corner radius and "Clip content", which also gives
   LayerCake nested frames.
2. **Strokes on shapes.** 508 layers have borders, mostly inside-aligned on
   rectangles. Suggest: Stroke section with color, weight, inside / center /
   outside, and dashes.
3. **Missing fonts.** 37 of 39 families aren't installed. Suggest: keep the
   Figma font name on the layer, draw with Figma's stored glyph outlines
   until the font is installed, and list missing fonts after import.
4. **Image fill modes.** All 216 image fills use Figma's "Fill" (scale to
   cover, cropped); LayerCake stretches images. Suggest: Fill / Fit /
   Stretch on image layers.
5. **Shadows and blurs.** 210 drop shadows, plus inner shadows and blurs.
   Suggest: an Effects section with drop shadow, inner shadow, layer blur
   and background blur.
6. **Text details.** Vertical alignment, upper / title case, paragraph
   spacing, then mixed styles in one text layer and lists.
7. **Masks.** 56 masks, mostly cropping images and icons to a shape.
   Clipping groups (1) cover many of the same uses.
8. **Gradients.** 18 gradient fills and 7 gradient strokes.
9. **Several fills per layer, and blend modes.** Rare here.

Components, auto layout and variables are deliberately not on this list:
importing their results is enough until LayerCake wants those features of
its own.

## Importer plan

1. **Reading the file**: a small zip reader (stored and deflated entries),
   the Kiwi decoder (schema-driven, about 250 lines of Swift), zstd through
   the Swift package, and the path-command decoder.
2. **Building the document**: walk nodes from each page in sibling order,
   turn Figma's 2×3 transforms into position, rotation and flip, expand
   instances from their components plus overrides and resolved data, and
   map each node as above. Images go into the document once each, by hash.
3. **Import summary**: after importing, a sheet lists what was approximated
   or dropped, with counts, and any missing fonts.
4. **Tests**: a small `.fig` saved from Figma, checked into the test bundle,
   covering each node type.

Large files: this one has 10,505 layers. LayerCake should be checked at that
size (drawing, the Layers panel, saving) as part of the importer work.
