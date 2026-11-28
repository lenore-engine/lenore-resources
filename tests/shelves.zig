const std = @import("std");
const res = @import("lenore-resources");

const testing = std.testing;

test "a box goes on the shelf closest to its height" {
    var room: res.Shelves = .init(64, 64, 1);
    defer room.deinit(testing.allocator);

    const tall = try room.reserve(testing.allocator, 10, 20);
    try testing.expectEqual(res.Box{ .x = 0, .y = 0, .width = 10, .height = 20 }, tall);
    const short = try room.reserve(testing.allocator, 10, 8);
    // The only shelf is taller than it needs and has room: it is taken.
    try testing.expectEqual(res.Box{ .x = 11, .y = 0, .width = 10, .height = 8 }, short);
    // A box taller than every shelf opens one below the last, past the
    // padding.
    const taller = try room.reserve(testing.allocator, 5, 30);
    try testing.expectEqual(res.Box{ .x = 0, .y = 21, .width = 5, .height = 30 }, taller);
    // Of the two shelves that fit, the shorter one.
    const next = try room.reserve(testing.allocator, 4, 15);
    try testing.expectEqual(@as(u32, 0), next.y);
}

test "a full image and a box larger than it are told apart" {
    var room: res.Shelves = .init(16, 16, 1);
    defer room.deinit(testing.allocator);

    try testing.expectError(error.TooLarge, room.reserve(testing.allocator, 16, 4));
    _ = try room.reserve(testing.allocator, 15, 10);
    try testing.expectError(error.Full, room.reserve(testing.allocator, 15, 10));

    // Cleared, the whole image is room again.
    room.clear();
    try testing.expectEqual(res.Box{ .x = 0, .y = 0, .width = 15, .height = 10 }, try room.reserve(testing.allocator, 15, 10));
}

test "what was written is one box until it is taken" {
    var dirty: res.DirtyBox = .{};
    try testing.expectEqual(null, dirty.take());
    dirty.mark(.{ .x = 4, .y = 2, .width = 3, .height = 3 });
    dirty.mark(.{ .x = 0, .y = 10, .width = 2, .height = 1 });
    try testing.expectEqual(res.Box{ .x = 0, .y = 2, .width = 7, .height = 9 }, dirty.take().?);
    try testing.expectEqual(null, dirty.take());
}
