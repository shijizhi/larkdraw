# Sketch Format Compatibility

## Package Model

Sketch documents are ZIP packages rather than a single JSON document. The
importer treats these parts independently:

- `meta.json`: document format/version metadata and the page/artboard index.
- `document.json`: document-level assets, font references, symbols, and shared
  styles.
- `pages/*.json`: the page layer trees. Layer frames are relative to their
  parent; the importer resolves them to the editor's document-space bounds.
- `images/`: bitmap payloads referenced by bitmap layers.
- `fonts/`: embedded font files. Font names are read from the font itself, not
  invented from the file name.
- `user.json` and `previews/`: Sketch UI state and previews. They are not part
  of the editable layer model and are intentionally not used as render input.

The package can contain additional files and JSON keys. Unknown keys must be
ignored unless they represent a feature that is explicitly mapped to the
editor model.

## Import Rules

1. `meta.json`, `document.json`, and `pages/` are required package components.
2. Page and layer JSON errors must not be swallowed with `try?`. A malformed
   page is an import error, not an empty page, because silently dropping it
   corrupts the layer tree from the user's perspective.
3. Document-level local styles (`layerStyles` and `textStyles`) and foreign
   styles are registered before page traversal. A layer's `sharedStyleID` is
   resolved against both forms.
4. Symbol masters are collected from both `document.json` and every page before
   instances are expanded. Expanded children receive fresh IDs so repeated
   instances remain independent editor nodes.
5. Embedded font resources retain the PostScript names discovered from the
   font file. Import must not register or rename fonts as a compatibility
   shortcut.
6. Bitmap references are resolved from the package's `images/` directory while
   preserving the layer's content mode, flips, and image adjustments.

## Internal Document Compatibility

The editable `.vdesign` package has an explicit manifest version and migration
path. New persisted fields must follow these rules:

- Add a default in the model initializer.
- Decode with `decodeIfPresent` and the same default.
- Keep migrations for semantic changes in `DocumentMigrationManager`.
- Do not make a newly added field mandatory for older packages.
- Unknown JSON keys remain forward-compatible through Codable's keyed
  containers.

This separates format evolution from Sketch parsing: Sketch-specific fields are
normalized in `SketchDocumentImporter`, while `.vdesign` evolution is handled
by the document model and migration manager.

## Verification

The importer tests cover hierarchy, local shared styles, symbol expansion,
bitmap symbols, text attributes, polygons, arrows, rounded rectangles, and
legacy decoration fields. A real Sketch archive should additionally be used as
an integration smoke test after changes to the importer.

References:

- [Sketch File Format](https://developer.sketch.com/file-format/)
- [Sketch File Format Specification](https://developer.sketch.com/file-format/spec)
- [Sketch File Format Versioning](https://developer.sketch.com/file-format/versioning)
- [Sketch Coordinate Systems](https://developer.sketch.com/file-format/coordinate-systems)
