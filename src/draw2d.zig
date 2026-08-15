const std = @import("std");

// The vocabulary of a two-dimensional draw list: what a UI produces and what a
// renderer consumes, with neither naming the other.
//
// It is here for the reason the mesh vertex is. A draw list is neutral CPU data
// with a producer on one side and a device on the other, and putting the shared
// declarations in the module both already name is what keeps the producer out of
// the renderer's dependencies and the renderer out of the producer's. The same
// arrangement carries meshes from a glTF importer to an uploader.
//
// Coordinates are framebuffer pixels, origin at the top left, Y increasing
// downward. That is the raster's own orientation and the one a scissor
// rectangle is expressed in, so a clip reaches the device without a flip. A
// resolution-independent coordinate is the producer's own concern and does not
// appear here.

// A rectangle in framebuffer pixels.
//
// Validity is established where a rectangle enters from outside and is not
// re-checked afterwards. That matters more than the predicate suggests:
// `isEmpty` is a `<=` comparison, so a NaN extent reports itself as non-empty,
// and `intersection` is built from `@min` and `@max`, which return the operand
// that is not NaN. A NaN therefore neither propagates nor announces itself. It
// is stopped where it enters or not at all.
pub const Rect = struct {
    x: f32,
    y: f32,
    width: f32,
    height: f32,

    pub const zero: Rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 };

    pub fn isValid(self: Rect) bool {
        return std.math.isFinite(self.x) and std.math.isFinite(self.y) and
            std.math.isFinite(self.width) and std.math.isFinite(self.height) and
            self.width >= 0 and self.height >= 0;
    }

    pub fn isEmpty(self: Rect) bool {
        return self.width <= 0 or self.height <= 0;
    }

    // Clipping is intersection only, so a child can never draw outside its
    // parent. A disjoint pair yields an empty rectangle at the near corner
    // rather than a negative extent, which a scissor would have to reject.
    pub fn intersection(a: Rect, b: Rect) Rect {
        const left = @max(a.x, b.x);
        const top = @max(a.y, b.y);
        const right = @min(a.x + a.width, b.x + b.width);
        const bottom = @min(a.y + a.height, b.y + b.height);
        return .{
            .x = left,
            .y = top,
            .width = @max(right - left, 0),
            .height = @max(bottom - top, 0),
        };
    }
};

// A sampled image, resolved only by whoever registered it.
//
// The width is the renderer's generational handle: an index and a generation
// packed into one word, with zero reserved. A zero-initialised draw command
// therefore names nothing live rather than aliasing the first slot.
pub const ImageHandle = enum(u64) {
    invalid = 0,
    _,

    pub fn isValid(self: ImageHandle) bool {
        return self != .invalid;
    }
};

// Colour as a vertex carries it: sRGB encoded, premultiplied by alpha.
//
// Premultiplied because it is the only encoding under which compositing is
// associative. A glyph over a translucent fill over a panel over the scene
// reduces to the same result whatever order the pairs are taken in, and the
// place straight alpha breaks that is exactly where a UI spends its time.
//
// Encoded rather than linear because a draw list is composited onto a picture
// that has already been mapped for display, and because coverage is a fraction
// of a pixel rather than a quantity of light: a glyph edge at half coverage
// belongs half way up the scale a reader sees. Blending it in linear light is
// what a graphics API does by itself, and it is the thing the consumer of this
// list has to arrange not to happen.
//
// f16 rather than `unorm8`, and the reason is headroom rather than arithmetic.
//
// The arithmetic is the same either way: a vertex fetch expands `unorm8` to
// float before anything reads it, so the multiply by coverage and the
// interpolation across a quad are as free of rounding with one as with the
// other. What differs is only how finely an authored colour is stored, and
// against a destination of eight bits per channel that difference cannot be
// seen: half a step of `unorm8` is half the destination's own least significant
// bit, and coverage scales it down further.
//
// It is kept because the destination will not always be eight bits. A display
// output deeper than that makes the destination's step finer than the source's,
// which is where a flat fill would band and where the four bytes a vertex would
// have to be paid back. Four bytes on a 24-byte vertex is 32 KiB per frame in
// flight at the shipped capacity, and a frame writes only the vertices it has,
// so what is bought is resident memory rather than bandwidth.
//
// Whoever authors a colour converts into this, and the conversion is the
// premultiply alone.
pub const PremultipliedColor = extern struct {
    rgba: [4]f16,

    pub const transparent: PremultipliedColor = .{ .rgba = .{ 0, 0, 0, 0 } };
    pub const white: PremultipliedColor = .{ .rgba = .{ 1, 1, 1, 1 } };
};

// One indexed vertex of a two-dimensional draw list, in the layout a vertex
// stage declares its attributes at.
//
// Position and UV stay f32 so that neither depends on the framebuffer extent
// nor on the size of the image being sampled. Narrowing them would save eight
// bytes a vertex, which on a dense frame is a fraction of one frame's colour
// traffic and does not pay for a decode in the vertex stage.
//
// `extern` so the field order is the declaration order, which is what the
// attribute offsets are read from.
pub const Vertex2D = extern struct {
    position: [2]f32,
    uv: [2]f32,
    colour: PremultipliedColor,

    // Inside the struct rather than at file scope, so it is analysed whenever
    // something resolves this layout, which is every consumer that matters.
    comptime {
        std.debug.assert(@sizeOf(Vertex2D) == 24);
        std.debug.assert(@offsetOf(Vertex2D, "position") == 0);
        std.debug.assert(@offsetOf(Vertex2D, "uv") == 8);
        std.debug.assert(@offsetOf(Vertex2D, "colour") == 16);
    }
};

// The index type a draw list addresses its vertices with.
//
// It is here rather than with the producer because the renderer binds the index
// buffer with a matching width, and two declarations of one number is how they
// come to disagree.
//
// **Wide enough that a list is never cut**, decided 2026-08-15. An index
// addresses every vertex of the frame, so a draw's indices are absolute and no
// draw carries a base to add to them.
//
// The narrow alternative was measured before it was dropped. Sixteen bits costs
// 24 KiB less per frame in flight at the shipped capacity, which is 11% of the
// draw list and 0.4% of what the glyph atlas and its staging already move; what
// it buys back is a ceiling of 16 384 quads per frame, and a dense text view
// reaches that order — a full screen of a code editor at interface size is
// around ten thousand glyphs. Paying 0.4% to remove a ceiling that text can hit
// is the trade, and the arithmetic that would otherwise cut a list into
// segments was the most intricate the producer had, exercised by nothing but a
// test that allocated three megabytes to reach the boundary.
//
// Not every width is available whatever the language admits. `VkIndexType`
// carries `UINT16` and `UINT32` in core and `UINT8` behind a feature
// (`vk.xml`), the fetch being fixed-function, and Zig rounds a `u24` up to four
// bytes in an array anyway, so a narrower spelling would save nothing on either
// side.
pub const DrawIndex = u32;

// One order-preserving indexed draw.
//
// `first_index` and `index_count` address the index array, and the indices
// found there address the vertex array directly.
pub const DrawCommand = struct {
    image: ImageHandle,
    clip: Rect,
    first_index: u32,
    index_count: u32,
};

// Where one frame's draw list is written.
//
// Four slices rather than four arguments, and declared here rather than with
// either side, because the producer writes through it and the renderer supplies
// it: it is the shape of the handover and belongs with the rest of the
// vocabulary.
//
// The two halves are not the same kind of memory, and a consumer has to know
// which is which. `vertices` and `indices` are expected to be memory the device
// reads, which is written and never read back. `commands` and `clips` are
// ordinary host memory, which the producer does re-read: a merge looks at the
// last command and a rollback rewrites it.
pub const DrawListStorage = struct {
    vertices: []Vertex2D,
    indices: []DrawIndex,
    commands: []DrawCommand,
    // The clip stack. Its length is the deepest nesting a frame may reach, not
    // a number of rectangles drawn.
    clips: []Rect,
};
