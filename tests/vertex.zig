const std = @import("std");
const res = @import("lenore-resources");

const testing = std.testing;

test "a stream set packs to its bit index" {
    try testing.expectEqual(@as(u3, 0), (res.VertexStreams{}).index());
    try testing.expectEqual(@as(u3, 1), (res.VertexStreams{ .skinned = true }).index());
    try testing.expectEqual(@as(u3, 2), (res.VertexStreams{ .colour = true }).index());
    try testing.expectEqual(@as(u3, 4), (res.VertexStreams{ .uv1 = true }).index());
    try testing.expectEqual(
        @as(u3, 7),
        (res.VertexStreams{ .skinned = true, .colour = true, .uv1 = true }).index(),
    );
}

// A vertex that declared neither optional attribute still carries usable
// values, which is what lets the uploader omit those streams entirely.
test "the unset optional attributes carry their identities" {
    const vertex: res.Vertex3D = .{
        .position = .{ 0, 0, 0 },
        .normal = .{ 0, 1, 0 },
        .uv = .{ 0, 0 },
        .tangent = .{ 1, 0, 0, 1 },
    };

    try testing.expectEqual([4]u8{ 255, 255, 255, 255 }, vertex.colour);
    try testing.expectEqual([2]f32{ 0, 0 }, [2]f32{ vertex.uv1[0], vertex.uv1[1] });
    try testing.expectEqual(@as(u16, 0), vertex.joints[0]);
    try testing.expectEqual(@as(f32, 0), vertex.weights[0]);
}
