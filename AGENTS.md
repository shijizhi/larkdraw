# Rendering Rules

Read this file before proposing or implementing any canvas-rendering change.

## Non-negotiable architecture

- Canvas rendering and glass effects must be implemented exclusively in the
  existing Metal GPU raster pipeline.
- Scene content must be represented by Metal geometry, render targets, shader
  resources, fragment functions, blend state, and command-buffer ordering.
- CPU code may prepare immutable scene data and encode Metal commands, but it
  must not rasterize, snapshot, sample, blur, or composite canvas pixels.
- Do not use a screenshot of the final drawable, CPU image processing,
  coordinate sampling, Core Image, or any other non-Metal substitute for a
  backdrop.
- Do not reintroduce the retired CPU snapshot, first-frame capture, global
  screenshot sampling, or visible-leaf/tree-culling algorithms.
- Do not add a fallback that silently changes the rendering algorithm. If a
  Metal pass cannot be validated, stop at the failing pass and fix it in the
  Metal render graph.
- During canvas movement, keep the work GPU-side: update uniforms and reuse
  compiled geometry/resources or GPU command data. Do not synchronously wait
  for GPU scheduling on the main thread.
- Pan/zoom fast path contract: when the scene revision and render resources
  are unchanged, do not traverse the scene, rebuild vertex arrays, or encode
  per-node draw commands on the CPU. Execute the cached Metal command data and
  update only camera uniforms. Rebuild the GPU command cache only after a
  scene, style, resource, or viewport-dependent render-target change.

## Validation gate

Before changing the rendering plan:

1. Read this file.
2. Identify the exact Metal pass, attachment, resource binding, or command
   ordering involved.
3. Verify the change does not reintroduce a retired path.
4. Build and inspect Metal validation output before adjusting visual constants.

## Import Semantics Rules

- Sketch import must be driven by the source file's serialized data and the
  documented meaning of that field. Never infer an import rule from a
  screenshot or add a visual constant merely to match a reference image.
- For every imported property, trace and verify the complete path:
  Sketch JSON field -> EditorCore value -> Metal resource/uniform/shader
  input -> rendered operation. Preserve unknown values rather than silently
  replacing them with a guessed default.
- When a result differs from Sketch, compare the raw layer hierarchy, draw
  order, fill and stop data, opacity, blend mode, gradient geometry, color
  space, effects, and curve semantics before changing code.
- A compatibility conversion is allowed only when it is supported by the
  Sketch file-format specification, official API documentation, or a focused
  fixture that proves the serialized representation. It must have a
  regression test describing the source field and the normalized value.
- Do not add renderer-side patches that alter imported colors, geometry,
  opacity, gradients, or layer order solely to make one screenshot look
  closer. Fix the importer or the corresponding Metal semantic instead.
- Keep a rejected approach out of the active implementation. If an approach
  is disproven, remove it and record the reason in the change or regression
  test rather than reintroducing it as a fallback.
