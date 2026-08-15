// The vocabulary of shaped text: what a shaper produces and what a UI draws,
// with neither naming the other.
//
// It is here for the reason the draw list is. A shaped run is neutral CPU data
// with a producer on one side and a consumer on the other, and the producer has
// two C libraries behind it that nothing consuming these values should have to
// link against.
//
// Everything here is in pixels at the size the face was opened with. A face is
// a face at one size, so there is no scale to carry alongside and no unit to
// convert out of.
//
// **Y is positive upward from the baseline**, which is the opposite of the draw
// list's orientation. That is the convention every font carries its metrics in,
// and converting here would put a flip inside a value that reads like a
// measurement. Whoever places a glyph flips it, once, where the pen is turned
// into a rectangle.

const std = @import("std");

// What a line of one face measures.
//
// `descent` is negative for every ordinary face: it is the distance from the
// baseline to the lowest point, measured upward.
pub const FontMetrics = struct {
    ascent: f32,
    descent: f32,
    line_gap: f32,

    pub const zero: FontMetrics = .{ .ascent = 0, .descent = 0, .line_gap = 0 };

    // The distance from one baseline to the next. It is what a layout gives a
    // line of text as its height, which is more than the ink of any one run:
    // two lines set at the ink height of what they happen to contain would sit
    // at uneven distances.
    pub fn lineHeight(self: FontMetrics) f32 {
        return self.ascent - self.descent + self.line_gap;
    }
};

// One glyph of a shaped run.
//
// The positions are relative and they are not interchangeable: the advance
// moves the pen after this glyph, and the two offsets move this glyph without
// moving the pen. Almost every Latin glyph has offsets of zero, and a mark set
// over a letter does not.
pub const ShapedGlyph = struct {
    // The index in the face, which is what rasterises. Not a character: one
    // character can become several of these and several can become one, which
    // is the whole reason a shaper exists.
    index: u32,
    // The byte offset in the source text this glyph came from. Several glyphs
    // carrying one offset is what says they are a single indivisible piece of
    // text to a cursor or a selection.
    cluster: u32,
    x_advance: f32,
    y_advance: f32,
    x_offset: f32,
    y_offset: f32,
};

// Where one glyph is: its box relative to the pen, and the part of the atlas
// that fills it.
//
// `left` and `top` are the corner of the box measured from the pen, so a glyph
// is drawn without knowing anything about the run around it. The coordinates
// are normalised, so nothing built from one depends on how large the atlas is.
//
// A glyph with no ink has a box of no size, and it is a placement like any
// other rather than an absence: that a space draws nothing is worth recording
// once instead of being rediscovered on every frame it appears in.
pub const GlyphPlacement = struct {
    left: f32,
    top: f32,
    width: f32,
    height: f32,

    u_min: f32,
    v_min: f32,
    u_max: f32,
    v_max: f32,

    pub const blank: GlyphPlacement = .{
        .left = 0,
        .top = 0,
        .width = 0,
        .height = 0,
        .u_min = 0,
        .v_min = 0,
        .u_max = 0,
        .v_max = 0,
    };

    pub fn isBlank(self: GlyphPlacement) bool {
        return self.width == 0 or self.height == 0;
    }
};

// How many horizontal rasterisations of one glyph exist.
//
// A shaped advance is fractional, so a glyph lands between pixels. Drawing it
// there filters a shape that has no information between its texels, and
// rounding it to the nearest pixel moves it by up to half a pixel, which turns
// an even rhythm into gaps a whole pixel apart. Neither is what the face was
// designed to look like.
//
// The way out is to rasterise the glyph at the offset it will be drawn at, and
// then to draw that at a whole pixel. This is how many offsets exist to choose
// from: one for a face large enough not to care, two or four below that.
//
// The value is the count, and `count` is how to read it: the tag is a `u8`
// because there will never be many, while what it is multiplied by is a length.
pub const SubpixelBuckets = enum(u8) {
    whole = 1,
    half = 2,
    quarter = 4,

    pub fn count(self: SubpixelBuckets) usize {
        return @intFromEnum(self);
    }

    // The largest count there is.
    //
    // What a caller sizes a destination by: how many placements a run needs is
    // decided by a face at run time, and an array length is decided at compile
    // time, so a caller that cannot ask yet reserves the most any face will
    // want. Pinned below rather than stated, because a member added above it
    // would otherwise leave every such destination one bucket short.
    pub const most: SubpixelBuckets = .quarter;

    comptime {
        for (@typeInfo(SubpixelBuckets).@"enum".fields) |field| {
            std.debug.assert(field.value <= @intFromEnum(most));
        }
    }
};

// Where a glyph is drawn, and which of its rasterisations belongs there.
pub const SubpixelSplit = struct {
    // The whole pixel the glyph's box is placed at.
    base: f32,
    // Which rasterisation, from zero to one less than the count.
    bucket: u8,
};

// Splits a fractional position into the two.
//
// One function because the two answers have to agree: a glyph drawn at the
// pixel one of them names, filled with the rasterisation the other names, is
// only in the right place if both came from the same reading of the same
// position. Whoever draws calls this, and whoever rasterised has produced every
// bucket it may ask for.
//
// The bias of half a bucket is what makes it round rather than truncate, and it
// is the same expression at every count. At a count of one it is `x + 0.5`
// floored, which is the nearest whole pixel: a face with no subpixel
// rasterisations gets the obvious answer out of the general formula rather than
// out of a branch.
//
// **`x` must be finite.** Whoever draws checks its pen once, and what is added
// to it are advances from a shaper, each an exact multiple of a sixty-fourth.
// The bucket is clamped regardless, so a position that got past that produces a
// rectangle in the wrong place rather than an index out of range.
pub fn subpixelSplit(x: f32, buckets: SubpixelBuckets) SubpixelSplit {
    const count = @intFromEnum(buckets);
    const n: f32 = @floatFromInt(count);
    const biased = x + 0.5 / n;
    const base = @floor(biased);
    const bucket: u8 = @intFromFloat(n * (biased - base));
    return .{ .base = base, .bucket = @min(bucket, count - 1) };
}

// A run of text, shaped and placed.
//
// Two arrays indexed together rather than one array of pairs, because they are
// produced by different things and at different times: a caller that only
// measures shapes and never places, and a placement is resolved against an
// atlas the shaper knows nothing about. Bundling them here is what makes their
// one shared invariant a property of a single value instead of a rule every
// call site restates.
//
// **`placements` holds every bucket of every glyph**, `buckets` of them per
// glyph in bucket order. Which one a glyph wants is not known until the pen is,
// and the pen is decided by whoever aligns the run inside a rectangle, which is
// past the point a font was last in reach. Carrying all of them costs a hash
// lookup per bucket at placing time, against handing the drawing side a font it
// is built not to have.
pub const GlyphRun = struct {
    glyphs: []const ShapedGlyph,
    placements: []const GlyphPlacement,
    buckets: SubpixelBuckets,

    pub const empty: GlyphRun = .{ .glyphs = &.{}, .placements = &.{}, .buckets = .whole };

    // Checked by whoever draws, once per run rather than once per glyph. A run
    // whose halves disagree would otherwise be read past the end of the shorter
    // one, and in a build without safety checks that is not a failure that
    // announces itself.
    pub fn isValid(self: GlyphRun) bool {
        return self.placements.len == self.glyphs.len * self.buckets.count();
    }

    // The placement of one glyph at one bucket. Valid for a run `isValid` has
    // answered for and a bucket `subpixelSplit` produced, which is every caller
    // in the tree.
    pub fn placement(self: GlyphRun, glyph: usize, bucket: u8) GlyphPlacement {
        return self.placements[glyph * self.buckets.count() + bucket];
    }
};
