const std = @import("std");
const res = @import("lenore-resources");

const testing = std.testing;

const Rect = res.Rect;
const Vertex2D = res.Vertex2D;

test "the two-dimensional vertex layout is the one a shader declares" {
    // Reading the layout is what analyses the comptime block inside `Vertex2D`.
    // Without a consumer that resolves the struct, those asserts never run.
    try testing.expectEqual(24, @sizeOf(Vertex2D));
    try testing.expectEqual(0, @offsetOf(Vertex2D, "position"));
    try testing.expectEqual(8, @offsetOf(Vertex2D, "uv"));
    try testing.expectEqual(16, @offsetOf(Vertex2D, "colour"));
}

// An index reaches every vertex a frame can hold, which is what lets a draw's
// indices be absolute and a draw carry no base to add to them. A width that
// stopped short would put a ceiling on one frame's list, and the producer would
// have to cut a longer one into pieces addressed separately.
//
// The width is pinned rather than the ceiling: `VkIndexType` admits two widths
// in core, so this is a choice between them and not a number that can drift.
test "an index reaches every vertex a frame can hold" {
    try testing.expectEqual(u32, res.DrawIndex);
    try testing.expectEqual(4294967295, std.math.maxInt(res.DrawIndex));

    // No draw carries a vertex base, which is the field the narrow width would
    // have needed. Reading the type is what says it is gone.
    try testing.expect(!@hasField(res.DrawCommand, "vertex_offset"));
}

test "a zero-initialised draw command names no live image" {
    const blank: res.DrawCommand = std.mem.zeroes(res.DrawCommand);
    try testing.expect(!blank.image.isValid());
    try testing.expectEqual(res.ImageHandle.invalid, blank.image);
}

test "intersection nests and disjoint rectangles come back empty" {
    const parent: Rect = .{ .x = 0, .y = 0, .width = 100, .height = 100 };
    const child: Rect = .{ .x = 50, .y = 50, .width = 100, .height = 100 };
    const nested = Rect.intersection(parent, child);
    try testing.expectEqual(50, nested.x);
    try testing.expectEqual(50, nested.width);
    try testing.expect(!nested.isEmpty());

    const elsewhere: Rect = .{ .x = 200, .y = 200, .width = 10, .height = 10 };
    const disjoint = Rect.intersection(parent, elsewhere);
    try testing.expect(disjoint.isEmpty());
    // An empty result never carries a negative extent, which a scissor would
    // have to reject rather than interpret.
    try testing.expect(disjoint.width >= 0 and disjoint.height >= 0);
}

test "a rectangle is invalid unless every component is finite and not negative" {
    const nan = std.math.nan(f32);
    try testing.expect(!(Rect{ .x = nan, .y = 0, .width = 1, .height = 1 }).isValid());
    try testing.expect(!(Rect{ .x = 0, .y = 0, .width = -1, .height = 1 }).isValid());
    try testing.expect((Rect{ .x = 0, .y = 0, .width = 0, .height = 0 }).isValid());

    // The trap the validity rule exists for: a NaN extent is not reported as
    // empty, so nothing downstream would notice one that got through.
    try testing.expect(!(Rect{ .x = 0, .y = 0, .width = nan, .height = 1 }).isEmpty());
}

test "the premultiplied constants are the identity tint and nothing at all" {
    try testing.expectEqual([4]f16{ 1, 1, 1, 1 }, res.PremultipliedColor.white.rgba);
    try testing.expectEqual([4]f16{ 0, 0, 0, 0 }, res.PremultipliedColor.transparent.rgba);
}
