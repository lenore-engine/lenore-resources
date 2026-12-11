# lenore-resources

When two modules need the same type, one of them usually defines it and the other imports it, and from then on the second cannot be built, tested or replaced without the first. A UI that produces a draw list ends up depending on the renderer, or the renderer on the UI. A glTF importer ends up depending on the uploader. `lenore-resources` breaks that coupling. It holds the declarations both sides share, and since both sides depend only on these declarations, neither needs to import the other.

It is part of [Lenore](https://github.com/lenore-engine/lenore), and it has no graphics API, no device, no sibling dependency and no I/O. Its one dependency is zmath.

---

## A producer and a consumer that never meet

```text
lenore-imui ──writes──▶  DrawListStorage            ◀──reads──── lenore-gpu
lenore-gltf ──builds──▶  Vertex3D, MaterialInfo     ◀──uploads── lenore-gpu
lenore-gltf ──builds──▶  SkeletonTemplate, Animation ◀──plays─── the engine
lenore-text ──shapes──▶  ShapedGlyph, FontMetrics   ◀──draws──── lenore-imui
```

Each arrow points at this module and nowhere else. The UI can be tested without a device and the importer without an uploader. A second renderer would read the same draw list the first one does.

The types are written for the hand-over, not for either side's convenience:

- **`Vertex3D`** is the vertex at full precision, as an asset produces it. Merging, transform baking and bounds lose nothing. It is packed into GPU layouts once, at upload, and never uploaded as it stands.
- **`MaterialInfo`** names content, not handles. Resolving names to images and samplers is the upload path's work. Defaults follow the glTF 2.0 specification, so a material that omits a property behaves as the format says, rather than as a zeroed struct would.
- **The draw list** is in framebuffer pixels, origin top left, Y down. That is the raster's own orientation and the one a scissor is expressed in, so a clip reaches the device without a flip.

---

## Built once, read every frame

Animation is split into a *template* and an *animator*. `SkeletonTemplate`, `NodeTemplate` and `MorphTemplate` are built once, at load. They may allocate and validate as much as they need: the skeleton template, for example, checks once that every parent slot precedes its children, so the per-frame pose pass is a single forward walk with no check in it. The animators read from a template every frame and are meant to allocate nothing.

A test checks part of that. `tests/frame_allocation.zig` asserts that four per-frame types (`SkeletonPose`, `NodeAnimator`, `Animation`, `AnimationChannel`) have no field that is directly a host allocator. It does not see an allocator nested in another field or used inside a method, and it does not cover the other animators. The rest rests on review, and the test says so.

`Shelves` follows the same pattern for images. A picture, such as a glyph or an icon, takes a box on a shelf filled left to right, and nothing is evicted until `clear`. Pictures drawn at one size differ in height by a texel or two, so a shelf wastes little, and placing a picture costs a comparison instead of a search. `DirtyBox` is the one box of the image written since the last upload.

---

## What is in it

| Area | Declarations |
| --- | --- |
| Meshes | `Vertex3D`, `VertexStreams`, `Bounds`, `Aabb`, `Sphere` |
| Materials | `MaterialInfo`, `SamplerConfig` and its filter, mipmap and address modes |
| Animation | `Animation`, tracks and keyframes, `Interpolation`; skeleton, node and morph templates and animators |
| 2D drawing | `Vertex2D`, `DrawCommand`, `DrawListStorage`, `Rect`, `PremultipliedColor`, `ImageHandle` |
| Text | `GlyphRun`, `ShapedGlyph`, `FontMetrics`, subpixel buckets |
| Image space | `Shelves`, `Box`, `DirtyBox` |

---

## Building

Zig 0.17.1. The module builds and tests from its own directory:

```sh
zig build test
```

As a dependency:

```sh
zig fetch --save git+https://github.com/lenore-engine/lenore-resources
```

```zig
const resources = b.dependency("lenore_resources", .{ .target = target, .optimize = optimize });
module.addImport("lenore-resources", resources.module("lenore-resources"));
```

## Licence

BSD-3-Clause; see [`LICENSE`](LICENSE).
