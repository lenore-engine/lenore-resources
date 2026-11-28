const std = @import("std");

const Allocator = std.mem.Allocator;

// Room in an image for pictures placed one at a time and kept: glyphs in the
// glyph atlas, icons in an application's icon image. A picture takes a box
// on a shelf, a row as tall as the tallest picture on it, filled left to
// right. Nothing is evicted; `clear` gives the whole image back.
//
// Shelves rather than a general packer: pictures drawn at one size are
// within a texel or two of the same height, so a row filled left to right
// wastes little, and the alternative costs a search where this costs a
// comparison.

// A rectangle of texels.
pub const Box = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    // The smallest box holding both.
    pub fn cover(self: Box, other: Box) Box {
        const x = @min(self.x, other.x);
        const y = @min(self.y, other.y);
        return .{
            .x = x,
            .y = y,
            .width = @max(self.x + self.width, other.x + other.width) - x,
            .height = @max(self.y + self.height, other.y + other.height) - y,
        };
    }
};

// What of an image has been written since a caller last took it, as one box.
//
// A caller uploads the box it is given. Taking it clears it, so a caller
// that takes and then fails to upload has lost the record of what to upload;
// that is the same bargain every dirty-region interface makes, and the
// alternative is a second call to say the upload happened.
pub const Dirty = struct {
    // Null is an image nothing has changed, which is the steady state once
    // every picture an application draws has been placed once.
    box: ?Box = null,

    pub fn mark(self: *Dirty, written: Box) void {
        self.box = if (self.box) |held| held.cover(written) else written;
    }

    pub fn take(self: *Dirty) ?Box {
        defer self.box = null;
        return self.box;
    }
};

pub const Error = error{
    // No shelf has room and no new one fits below the last. Nothing is
    // evicted, so this is an image sized for less than is drawn into it.
    Full,
    // Larger than the image is, which no arrangement helps.
    TooLarge,
} || Allocator.Error;

// One row pictures are placed along.
const Shelf = struct {
    // The top of the shelf, and how tall the tallest picture on it may be.
    y: u32,
    height: u32,
    // How far along the shelf is filled.
    used: u32,
};

pub const Shelves = struct {
    width: u32,
    height: u32,
    // Unwritten texels after each box, to its right and below its shelf.
    // Sampling a picture at its exact edge reads the texel next to it when
    // the filter is anything but nearest, and the texel next to it is another
    // picture's.
    padding: u32,
    // In the order they were opened, so their tops never move.
    shelves: std.ArrayList(Shelf) = .empty,

    // `width` and `height` are the image's, each at most half of `u32`'s
    // range, so a sum of an extent, a box and the padding stays in a `u32`.
    pub fn init(width: u32, height: u32, padding: u32) Shelves {
        std.debug.assert(width != 0 and height != 0);
        std.debug.assert(width <= std.math.maxInt(u32) / 2 and height <= std.math.maxInt(u32) / 2 and padding <= width and padding <= height);
        return .{ .width = width, .height = height, .padding = padding };
    }

    pub fn deinit(self: *Shelves, allocator: Allocator) void {
        self.shelves.deinit(allocator);
        self.* = undefined;
    }

    // Every box given back. The list keeps its capacity, so placing again
    // allocates only past what the image held before.
    pub fn clear(self: *Shelves) void {
        self.shelves.clearRetainingCapacity();
    }

    // Room for a picture `width` by `height`, marked taken.
    //
    // The shelf whose height is closest to what is wanted, so a short picture
    // does not take a row built for a tall one. A new shelf opens below the
    // last when none fits. Allocates only when a shelf opens.
    pub fn reserve(self: *Shelves, allocator: Allocator, width: u32, height: u32) Error!Box {
        if (width + self.padding > self.width or height + self.padding > self.height) return error.TooLarge;

        var best: ?*Shelf = null;
        for (self.shelves.items) |*shelf| {
            if (shelf.height < height) continue;
            if (shelf.used + width + self.padding > self.width) continue;
            if (best) |current| if (shelf.height >= current.height) continue;
            best = shelf;
        }
        if (best) |shelf| {
            const box: Box = .{ .x = shelf.used, .y = shelf.y, .width = width, .height = height };
            shelf.used += width + self.padding;
            return box;
        }

        const top = if (self.shelves.getLastOrNull()) |last| last.y + last.height + self.padding else 0;
        if (top + height > self.height) return error.Full;
        try self.shelves.append(allocator, .{ .y = top, .height = height, .used = width + self.padding });
        return .{ .x = 0, .y = top, .width = width, .height = height };
    }
};
