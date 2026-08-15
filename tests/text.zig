const std = @import("std");
const res = @import("lenore-resources");

const testing = std.testing;

const FontMetrics = res.FontMetrics;
const GlyphPlacement = res.GlyphPlacement;
const GlyphRun = res.GlyphRun;
const ShapedGlyph = res.ShapedGlyph;

// A face designed on a 1000-unit em with an ascent of 800 and a descent of
// -200, at sixteen pixels. The proportions are what make the line height come
// out as the em exactly, so every number below is derived rather than sampled
// from a particular font: this module has no font and cannot open one.
const ascent: f32 = 12.8;
const descent: f32 = -3.2;

test "a line spans the ascent, the descent and the gap between lines" {
    const metrics: FontMetrics = .{ .ascent = ascent, .descent = descent, .line_gap = 0 };
    try testing.expectEqual(@as(f32, 16), metrics.lineHeight());

    // The descent is subtracted because it is measured upward and is negative,
    // so a face reporting one adds to the line rather than taking from it.
    const spaced: FontMetrics = .{ .ascent = ascent, .descent = descent, .line_gap = 4 };
    try testing.expectEqual(@as(f32, 20), spaced.lineHeight());

    try testing.expectEqual(@as(f32, 0), FontMetrics.zero.lineHeight());
}

test "a placement with no ink is blank on either axis" {
    try testing.expect(GlyphPlacement.blank.isBlank());

    // What a space comes back as: it moves the pen and covers nothing. Either
    // extent alone is enough, because a box with one zero side has no texels
    // whatever the other one says.
    const flat: GlyphPlacement = .{
        .left = 0,
        .top = 0,
        .width = 16,
        .height = 0,
        .u_min = 0,
        .v_min = 0,
        .u_max = 0.5,
        .v_max = 0,
    };
    try testing.expect(flat.isBlank());

    const inked: GlyphPlacement = .{
        .left = 0,
        .top = ascent,
        .width = 16,
        .height = 17,
        .u_min = 0,
        .v_min = 0,
        .u_max = 0.25,
        .v_max = 0.25,
    };
    try testing.expect(!inked.isBlank());
}

test "a run is valid only while its two halves describe the same glyphs" {
    const glyphs = [_]ShapedGlyph{
        .{ .index = 1, .cluster = 0, .x_advance = 16, .y_advance = 0, .x_offset = 0, .y_offset = 0 },
        .{ .index = 2, .cluster = 1, .x_advance = 16, .y_advance = 0, .x_offset = 0, .y_offset = 0 },
    };
    const placements = [_]GlyphPlacement{ GlyphPlacement.blank, GlyphPlacement.blank };

    const whole: GlyphRun = .{ .glyphs = &glyphs, .placements = &placements, .buckets = .whole };
    try testing.expect(whole.isValid());
    try testing.expect(!(GlyphRun{
        .glyphs = &glyphs,
        .placements = placements[0..1],
        .buckets = .whole,
    }).isValid());
    try testing.expect(GlyphRun.empty.isValid());

    // At four buckets the same two glyphs need eight placements, so the run
    // that was valid above is not: the length that says "one each" and the
    // length that says "four each" are different numbers.
    try testing.expect(!(GlyphRun{
        .glyphs = &glyphs,
        .placements = &placements,
        .buckets = .quarter,
    }).isValid());
}

test "a placement is found by glyph and bucket in that order" {
    const glyphs = [_]ShapedGlyph{
        .{ .index = 1, .cluster = 0, .x_advance = 16, .y_advance = 0, .x_offset = 0, .y_offset = 0 },
        .{ .index = 2, .cluster = 1, .x_advance = 16, .y_advance = 0, .x_offset = 0, .y_offset = 0 },
    };
    // `left` stands in for the whole placement: the buckets of one glyph differ
    // from each other, which is the point of there being more than one.
    var placements: [4]GlyphPlacement = @splat(GlyphPlacement.blank);
    for (&placements, 0..) |*placement, i| placement.left = @floatFromInt(i);

    const run: GlyphRun = .{ .glyphs = &glyphs, .placements = &placements, .buckets = .half };
    try testing.expect(run.isValid());
    try testing.expectEqual(@as(f32, 0), run.placement(0, 0).left);
    try testing.expectEqual(@as(f32, 1), run.placement(0, 1).left);
    try testing.expectEqual(@as(f32, 2), run.placement(1, 0).left);
    try testing.expectEqual(@as(f32, 3), run.placement(1, 1).left);
}

// The count of one is the case every other value has to agree with, because it
// is what a face too large for subpixel rasterisation gets and what the tree
// did before there were buckets at all.
test "one bucket is the nearest whole pixel and nothing else" {
    for ([_]f32{ 0, 0.25, 0.49, 0.5, 0.51, 1.0, 7.5, -0.4, -0.6, -3.2 }) |x| {
        const split = res.subpixelSplit(x, .whole);
        try testing.expectEqual(@as(u8, 0), split.bucket);
        try testing.expectEqual(@round(x), split.base);
    }
}

// Half a pixel of resolution: the first half of a pixel takes bucket zero and
// the second takes bucket one, and the base only moves once the position is
// within a quarter of the next pixel, which is where bucket one of that pixel
// ends.
test "two buckets divide a pixel at its half" {
    const cases = [_]struct { x: f32, base: f32, bucket: u8 }{
        .{ .x = 0.0, .base = 0, .bucket = 0 },
        .{ .x = 0.2, .base = 0, .bucket = 0 },
        .{ .x = 0.25, .base = 0, .bucket = 1 },
        .{ .x = 0.5, .base = 0, .bucket = 1 },
        .{ .x = 0.74, .base = 0, .bucket = 1 },
        .{ .x = 0.75, .base = 1, .bucket = 0 },
        .{ .x = 1.0, .base = 1, .bucket = 0 },
    };
    for (cases) |case| {
        const split = res.subpixelSplit(case.x, .half);
        try testing.expectEqual(case.base, split.base);
        try testing.expectEqual(case.bucket, split.bucket);
    }
}

test "four buckets divide a pixel at its quarters" {
    const cases = [_]struct { x: f32, base: f32, bucket: u8 }{
        .{ .x = 0.0, .base = 0, .bucket = 0 },
        .{ .x = 0.124, .base = 0, .bucket = 0 },
        .{ .x = 0.125, .base = 0, .bucket = 1 },
        .{ .x = 0.375, .base = 0, .bucket = 2 },
        .{ .x = 0.625, .base = 0, .bucket = 3 },
        .{ .x = 0.874, .base = 0, .bucket = 3 },
        .{ .x = 0.875, .base = 1, .bucket = 0 },
    };
    for (cases) |case| {
        const split = res.subpixelSplit(case.x, .quarter);
        try testing.expectEqual(case.base, split.base);
        try testing.expectEqual(case.bucket, split.bucket);
    }
}

// The property the whole arrangement rests on: the pixel a glyph is drawn at
// plus the offset its bucket was rasterised at is the position asked for, to
// within half a bucket. Anything larger is the displacement subpixel
// rasterisation exists to remove.
test "the base and the bucket together reconstruct the position" {
    for ([_]res.SubpixelBuckets{ .whole, .half, .quarter }) |buckets| {
        const count: f32 = @floatFromInt(@intFromEnum(buckets));
        var step: f32 = 0;
        while (step < 400) : (step += 1) {
            const x = step * 0.317 - 60;
            const split = res.subpixelSplit(x, buckets);
            const offset = @as(f32, @floatFromInt(split.bucket)) / count;
            try testing.expect(@abs(split.base + offset - x) <= 0.5 / count + 1e-5);
        }
    }
}

// A bucket is an index into an array, so it is the one output that may never
// leave its range whatever arrives. In a build without safety checks an index
// of the count would read the next glyph's placements.
test "a bucket stays in range for positions no run would produce" {
    for ([_]res.SubpixelBuckets{ .whole, .half, .quarter }) |buckets| {
        const count = @intFromEnum(buckets);
        for ([_]f32{
            0,
            -0.0,
            1e30,
            -1e30,
            std.math.floatMax(f32),
            -std.math.floatMax(f32),
            std.math.floatEps(f32),
            -std.math.floatEps(f32),
        }) |x| {
            try testing.expect(res.subpixelSplit(x, buckets).bucket < count);
        }
    }
}
