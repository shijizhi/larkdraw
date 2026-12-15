# First Light

Open `First Light.vdesign` using File > Open in larkdraw. Use Save As to make
your own copy before editing. The two 640×760 artboards contain original vector
artwork, editable text, rounded shapes, a gradient and a palette/button study.
All 31 nodes are editable; no image or font binaries are embedded. Font names
refer to macOS system fonts. The sample is covered by the root MIT licence.

Each artboard has PNG, SVG and PDF export settings. Select its artboard layer,
choose the desired setting and export. The canvas supports Shift-1 to fit the
page and Shift-2 to fit the selection when the canvas has keyboard focus.

To regenerate the original from the authoring source:

```sh
bash scripts/prepare-review-example.sh
```

The generator compiles current EditorCore/DocumentIO sources, saves and reloads
the package, validates the hierarchy and writes two SVG artifact checks under
`.build/review-example-previews/`. IDs and dates are fixed for reproducibility.
These SVGs and any independent raster previews are document checks. Actual App
Store screenshots must be captured separately from the final application build.
The command also prepares `.build/store-materials/review/First-Light.zip` and a
checksum file for a possible review attachment. No upload is performed.
