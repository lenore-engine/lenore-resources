const std = @import("std");
const zm = @import("zmath");
const res = @import("lenore-resources");

const testing = std.testing;
const Animation = res.Animation;
const Channel = res.AnimationChannel;

const tolerance = 1e-5;

fn vectorKeys(times: []const f32, values: []const [3]f32) ![]res.Keyframe(zm.Vec) {
    const keys = try testing.allocator.alloc(res.Keyframe(zm.Vec), times.len);
    for (keys, times, values) |*key, time, value| {
        key.* = .{ .time = time, .value = zm.f32x4(value[0], value[1], value[2], 0) };
    }
    return keys;
}

fn oneChannel(channel: Channel) ![]Channel {
    const channels = try testing.allocator.alloc(Channel, 1);
    channels[0] = channel;
    return channels;
}

fn expectVector(expected: [3]f32, actual: zm.Vec) !void {
    // Indexing a @Vector needs a comptime-known index, so the lanes are copied
    // into an array and iterated there.
    const lanes: [4]f32 = actual;
    for (expected, lanes[0..3]) |want, got|
        try testing.expectApproxEqAbs(want, got, tolerance);
}

test "a translation track interpolates between its keys" {
    const keys = try vectorKeys(
        &.{ 0.0, 2.0 },
        &.{ .{ 0, 0, 0 }, .{ 10, 0, 0 } },
    );
    var animation = try Animation.init(
        testing.allocator,
        try oneChannel(.{ .track = .{ .translation = .{ .keys = keys } }, .target_slot = 0 }),
        "slide",
    );
    defer animation.deinit(testing.allocator);

    var translations: [1]zm.Vec = .{zm.f32x4(0, 0, 0, 0)};
    var rotations: [1]zm.Quat = .{zm.qidentity()};
    var scales: [1]zm.Vec = .{zm.f32x4(1, 1, 1, 0)};

    try animation.sample(animation.cursorAt(0.0), &translations, &rotations, &scales);
    try expectVector(.{ 0, 0, 0 }, translations[0]);

    try animation.sample(animation.cursorAt(1.0), &translations, &rotations, &scales);
    try expectVector(.{ 5, 0, 0 }, translations[0]);

    // Looping is the caller's, so the end of the window is the start again only
    // because the cursor is asked for.
    try animation.sample(animation.cursorAt(2.0), &translations, &rotations, &scales);
    try expectVector(.{ 0, 0, 0 }, translations[0]);

    // Sampling past the end without a cursor clamps instead of wrapping, which
    // is what an absolute timeline needs.
    try animation.sample(9.0, &translations, &rotations, &scales);
    try expectVector(.{ 10, 0, 0 }, translations[0]);
}

test "step interpolation holds the left key" {
    const keys = try vectorKeys(
        &.{ 0.0, 2.0 },
        &.{ .{ 0, 0, 0 }, .{ 10, 0, 0 } },
    );
    var animation = try Animation.init(
        testing.allocator,
        try oneChannel(.{
            .track = .{ .translation = .{ .keys = keys, .blend = .step } },
            .target_slot = 0,
        }),
        "snap",
    );
    defer animation.deinit(testing.allocator);

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;

    try animation.sample(1.9, &translations, &rotations, &scales);
    try expectVector(.{ 0, 0, 0 }, translations[0]);
}

// A clip whose keys start late must play its keyed window on every iteration,
// not hold the first key for the offset each time round.
test "an offset timeline loops over its keyed window" {
    const keys = try vectorKeys(
        &.{ 10.0, 12.0 },
        &.{ .{ 0, 0, 0 }, .{ 20, 0, 0 } },
    );
    var animation = try Animation.init(
        testing.allocator,
        try oneChannel(.{ .track = .{ .translation = .{ .keys = keys } }, .target_slot = 0 }),
        "offset",
    );
    defer animation.deinit(testing.allocator);

    try testing.expectEqual(@as(f32, 10.0), animation.start_time);
    try testing.expectEqual(@as(f32, 12.0), animation.duration);
    try testing.expectEqual(@as(f32, 2.0), animation.loopSpan());

    // Elapsed zero maps onto the first key, not onto ten seconds of hold.
    try testing.expectApproxEqAbs(@as(f32, 10.0), animation.cursorAt(0.0), tolerance);
    try testing.expectApproxEqAbs(@as(f32, 11.0), animation.cursorAt(1.0), tolerance);
    // The transform is idempotent for a cursor already inside one span, which
    // is what lets a caller advance by loopSpan without wrapping twice.
    try testing.expectApproxEqAbs(
        animation.cursorAt(1.0),
        animation.cursorAt(animation.cursorAt(1.0) - animation.start_time),
        tolerance,
    );

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;
    try animation.sample(animation.cursorAt(1.0), &translations, &rotations, &scales);
    try expectVector(.{ 10, 0, 0 }, translations[0]);
}

test "a clip that holds one pose has no loop span to divide by" {
    const keys = try vectorKeys(&.{5.0}, &.{.{ 1, 2, 3 }});
    var animation = try Animation.init(
        testing.allocator,
        try oneChannel(.{ .track = .{ .translation = .{ .keys = keys } }, .target_slot = 0 }),
        "hold",
    );
    defer animation.deinit(testing.allocator);

    try testing.expectEqual(@as(f32, 0.0), animation.loopSpan());
    try testing.expectEqual(@as(f32, 5.0), animation.cursorAt(1000.0));

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;
    try animation.sample(animation.cursorAt(1000.0), &translations, &rotations, &scales);
    try expectVector(.{ 1, 2, 3 }, translations[0]);
}

test "a rotation travels the arc between its keys" {
    const keys = try testing.allocator.alloc(res.Keyframe(zm.Quat), 2);
    const axis = zm.f32x4(0, 0, 1, 0);
    keys[0] = .{ .time = 0.0, .value = zm.qidentity() };
    keys[1] = .{ .time = 2.0, .value = zm.quatFromAxisAngle(axis, std.math.pi / 2.0) };

    var animation = try Animation.init(
        testing.allocator,
        try oneChannel(.{ .track = .{ .rotation = .{ .keys = keys } }, .target_slot = 0 }),
        "turn",
    );
    defer animation.deinit(testing.allocator);

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;

    // Halfway is an eighth of a turn, and the result stays a unit quaternion,
    // which linear blending of quaternions would not preserve.
    try animation.sample(1.0, &translations, &rotations, &scales);
    const expected: [4]f32 = zm.quatFromAxisAngle(axis, std.math.pi / 4.0);
    const sampled: [4]f32 = rotations[0];
    for (expected, sampled) |want, got|
        try testing.expectApproxEqAbs(want, got, tolerance);

    const length = @sqrt(@reduce(.Add, rotations[0] * rotations[0]));
    try testing.expectApproxEqAbs(@as(f32, 1.0), length, tolerance);
}

// Target slots come from an asset, and the shipping build has no bounds check
// behind this one.
test "a target slot outside the caller's arrays is refused" {
    const keys = try vectorKeys(&.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 } });
    var animation = try Animation.init(
        testing.allocator,
        try oneChannel(.{ .track = .{ .translation = .{ .keys = keys } }, .target_slot = 4 }),
        "distant",
    );
    defer animation.deinit(testing.allocator);

    try testing.expectEqual(@as(u64, 5), animation.slot_count);

    var translations: [2]zm.Vec = undefined;
    var rotations: [2]zm.Quat = undefined;
    var scales: [2]zm.Vec = undefined;
    try testing.expectError(
        error.TargetArrayTooSmall,
        animation.sample(0.0, &translations, &rotations, &scales),
    );

    // A channel naming the largest slot there is must not wrap the count to
    // zero, which would turn the bounds check below into a permission.
    const extreme_keys = try vectorKeys(&.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 } });
    var extreme = try Animation.init(
        testing.allocator,
        try oneChannel(.{
            .track = .{ .translation = .{ .keys = extreme_keys } },
            .target_slot = std.math.maxInt(u32),
        }),
        "extreme",
    );
    defer extreme.deinit(testing.allocator);
    try testing.expectEqual(@as(u64, std.math.maxInt(u32)) + 1, extreme.slot_count);
    try testing.expectError(
        error.TargetArrayTooSmall,
        extreme.sample(0.0, &translations, &rotations, &scales),
    );
}

test "morph weights blend across their keys" {
    const times = try testing.allocator.alloc(f32, 2);
    times[0] = 0.0;
    times[1] = 2.0;
    const values = try testing.allocator.alloc(f32, 4);
    // Two targets: the first rises, the second falls.
    values[0] = 0.0;
    values[1] = 1.0;
    values[2] = 1.0;
    values[3] = 0.0;

    var animation = try Animation.init(testing.allocator, try oneChannel(.{
        .track = .{ .weights = .{ .times = times, .values = values, .width = 2 } },
        .target_slot = 0,
    }), "blend");
    defer animation.deinit(testing.allocator);

    var weights: [2]f32 = undefined;
    animation.sampleWeights(animation.cursorAt(0.0), &weights);
    try testing.expectApproxEqAbs(@as(f32, 0.0), weights[0], tolerance);
    try testing.expectApproxEqAbs(@as(f32, 1.0), weights[1], tolerance);

    animation.sampleWeights(animation.cursorAt(1.0), &weights);
    try testing.expectApproxEqAbs(@as(f32, 0.5), weights[0], tolerance);
    try testing.expectApproxEqAbs(@as(f32, 0.5), weights[1], tolerance);

    // A transform channel does not answer for weights.
    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;
    try animation.sample(1.0, &translations, &rotations, &scales);
}

test "a clip without a weight track leaves the weights neutral" {
    const keys = try vectorKeys(&.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 } });
    var animation = try Animation.init(
        testing.allocator,
        try oneChannel(.{ .track = .{ .translation = .{ .keys = keys } }, .target_slot = 0 }),
        "no weights",
    );
    defer animation.deinit(testing.allocator);

    var weights: [3]f32 = .{ 9, 9, 9 };
    animation.sampleWeights(animation.cursorAt(0.5), &weights);
    try testing.expectEqual([3]f32{ 0, 0, 0 }, weights);
}

fn vectorTangents(pairs: []const [2][3]f32) ![]res.Tangents(zm.Vec) {
    const tangents = try testing.allocator.alloc(res.Tangents(zm.Vec), pairs.len);
    for (tangents, pairs) |*tangent, pair| {
        tangent.* = .{
            .in = zm.f32x4(pair[0][0], pair[0][1], pair[0][2], 0),
            .out = zm.f32x4(pair[1][0], pair[1][1], pair[1][2], 0),
        };
    }
    return tangents;
}

// glTF 2.0 section C.5 with both tangents at zero reduces to the Hermite basis'
// value terms alone, 3t^2 - 2t^3, which is 0.15625 a quarter of the way across
// and not the 0.25 a straight line would give. That difference is the whole
// reason the mode exists, and a spline that fell back to a lerp would pass every
// test written before this one.
test "a cubic spline with flat tangents follows the smoothstep basis" {
    const keys = try vectorKeys(&.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 } });
    const tangents = try vectorTangents(&.{
        .{ .{ 0, 0, 0 }, .{ 0, 0, 0 } },
        .{ .{ 0, 0, 0 }, .{ 0, 0, 0 } },
    });
    var animation = try Animation.init(testing.allocator, try oneChannel(.{
        .track = .{ .translation = .{ .keys = keys, .blend = .{ .cubicspline = tangents } } },
        .target_slot = 0,
    }), "spline");
    defer animation.deinit(testing.allocator);

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;

    try animation.sample(0.25, &translations, &rotations, &scales);
    try expectVector(.{ 0.15625, 0, 0 }, translations[0]);

    // Both ends are the keys themselves: the basis puts the whole weight on one
    // value at each, whatever the tangents are.
    try animation.sample(0.0, &translations, &rotations, &scales);
    try expectVector(.{ 0, 0, 0 }, translations[0]);
    try animation.sample(1.0, &translations, &rotations, &scales);
    try expectVector(.{ 1, 0, 0 }, translations[0]);
}

// Two keys of the same value and a curve between them, which only the tangent
// terms can produce: t_d(t^3 - 2t^2 + t)b_k + t_d(t^3 - t^2)a_{k+1}, which is
// t^3 - 2t^2 + t over a unit segment when only b_k is set.
//
// The four tangents are deliberately all different. A segment reads the left
// key's out-tangent and the right key's in-tangent and neither of the other two,
// and tangents that were equal would let the two be swapped with nothing to say
// so.
test "the tangents move a spline whose keys do not" {
    const keys = try vectorKeys(&.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 0, 0, 0 } });
    const tangents = try vectorTangents(&.{
        .{ .{ 9, 0, 0 }, .{ 1, 0, 0 } },
        .{ .{ 0, 0, 0 }, .{ 9, 0, 0 } },
    });
    var animation = try Animation.init(testing.allocator, try oneChannel(.{
        .track = .{ .translation = .{ .keys = keys, .blend = .{ .cubicspline = tangents } } },
        .target_slot = 0,
    }), "arc");
    defer animation.deinit(testing.allocator);

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;

    try animation.sample(0.25, &translations, &rotations, &scales);
    try expectVector(.{ 0.140625, 0, 0 }, translations[0]);
}

// The same tangents over a segment twice as long. Section C.1 states them per
// second of the sampler's timeline, so the formula scales them by t_d and the
// displacement doubles. Dropping that factor is invisible on the one-second
// segments a test is most likely to be written with.
test "a spline scales its tangents by the segment's duration" {
    const keys = try vectorKeys(&.{ 0.0, 2.0 }, &.{ .{ 0, 0, 0 }, .{ 0, 0, 0 } });
    const tangents = try vectorTangents(&.{
        .{ .{ 1, 0, 0 }, .{ 1, 0, 0 } },
        .{ .{ 1, 0, 0 }, .{ 1, 0, 0 } },
    });
    var animation = try Animation.init(testing.allocator, try oneChannel(.{
        .track = .{ .translation = .{ .keys = keys, .blend = .{ .cubicspline = tangents } } },
        .target_slot = 0,
    }), "long arc");
    defer animation.deinit(testing.allocator);

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;

    // A quarter of the way across, which is 0.5 s here.
    try animation.sample(0.5, &translations, &rotations, &scales);
    try expectVector(.{ 0.1875, 0, 0 }, translations[0]);
}

// Section C.5 requires the interpolated quaternion to be normalized before use.
// The spline leaves the unit sphere between keys, which the linear path's slerp
// never does, so nothing before this exercised the requirement.
test "a rotation spline is normalized before it is handed back" {
    const keys = try testing.allocator.alloc(res.Keyframe(zm.Quat), 2);
    keys[0] = .{ .time = 0.0, .value = zm.qidentity() };
    keys[1] = .{ .time = 1.0, .value = zm.qidentity() };
    const tangents = try testing.allocator.alloc(res.Tangents(zm.Quat), 2);
    const along_x = zm.f32x4(1, 0, 0, 0);
    tangents[0] = .{ .in = along_x, .out = along_x };
    tangents[1] = .{ .in = along_x, .out = along_x };

    var animation = try Animation.init(testing.allocator, try oneChannel(.{
        .track = .{ .rotation = .{ .keys = keys, .blend = .{ .cubicspline = tangents } } },
        .target_slot = 0,
    }), "turn");
    defer animation.deinit(testing.allocator);

    var translations: [1]zm.Vec = undefined;
    var rotations: [1]zm.Quat = undefined;
    var scales: [1]zm.Vec = undefined;

    try animation.sample(0.25, &translations, &rotations, &scales);
    const lanes: [4]f32 = rotations[0];
    const length = @sqrt(lanes[0] * lanes[0] + lanes[1] * lanes[1] +
        lanes[2] * lanes[2] + lanes[3] * lanes[3]);
    try testing.expectApproxEqAbs(@as(f32, 1.0), length, tolerance);
    // The unnormalized x is the previous test's 0.09375 beside a w of one, so
    // normalizing has to shrink it. Asserting the length alone would pass on a
    // spline that never left the sphere in the first place.
    try testing.expect(lanes[0] < 0.09375);
    try testing.expect(lanes[0] > 0.0);
}

// The same basis per weight, over the flat layout a weight track stores.
test "morph weights follow the spline their tangents describe" {
    const times = try testing.allocator.alloc(f32, 2);
    times[0] = 0.0;
    times[1] = 1.0;
    // Two targets, both held at zero by their keys.
    const values = try testing.allocator.alloc(f32, 4);
    @memset(values, 0.0);
    // Four runs of two: key 0's in and out, then key 1's in and out. Only the
    // first target is given anything, so the second must not move.
    //
    // The segment reads key 0's out and key 1's in, and the two other runs hold
    // a value that would be obvious in the result. Equal tangents would let the
    // two runs that are read be swapped for each other, or for a neighbour, with
    // nothing to say so.
    const tangents = try testing.allocator.alloc(f32, 8);
    @memset(tangents, 0.0);
    tangents[0 * 2 + 0] = 9.0; // key 0, in-tangent, target 0: never read
    tangents[1 * 2 + 0] = 1.0; // key 0, out-tangent, target 0
    tangents[2 * 2 + 0] = 0.0; // key 1, in-tangent, target 0
    tangents[3 * 2 + 0] = 9.0; // key 1, out-tangent, target 0: never read

    var animation = try Animation.init(testing.allocator, try oneChannel(.{
        .track = .{ .weights = .{
            .times = times,
            .values = values,
            .width = 2,
            .blend = .{ .cubicspline = tangents },
        } },
        .target_slot = 0,
    }), "morph spline");
    defer animation.deinit(testing.allocator);

    var weights: [2]f32 = undefined;
    // Only b_k is set, so the segment is t^3 - 2t^2 + t, the same number the
    // transform track's asymmetric test lands on.
    animation.sampleWeights(0.25, &weights);
    try testing.expectApproxEqAbs(@as(f32, 0.140625), weights[0], tolerance);
    try testing.expectApproxEqAbs(@as(f32, 0.0), weights[1], tolerance);
}

// The weight path owes the same duration scaling the transform path does, and
// on its own numbers: both were written against one-second segments, where the
// factor is invisible.
test "a weight spline scales its tangents by the segment's duration" {
    const times = try testing.allocator.alloc(f32, 2);
    times[0] = 0.0;
    times[1] = 2.0;
    const values = try testing.allocator.alloc(f32, 2);
    @memset(values, 0.0);
    const tangents = try testing.allocator.alloc(f32, 4);
    @memset(tangents, 0.0);
    // One target, so a key's in and out tangents are one value each: key 0's
    // out-tangent at index 1, key 1's in-tangent at index 2. Both are set, so
    // the scaling is checked on each of the two terms that carries it; which
    // index is which is what the asymmetric test above answers.
    tangents[1] = 1.0;
    tangents[2] = 1.0;

    var animation = try Animation.init(testing.allocator, try oneChannel(.{
        .track = .{ .weights = .{
            .times = times,
            .values = values,
            .width = 1,
            .blend = .{ .cubicspline = tangents },
        } },
        .target_slot = 0,
    }), "long morph spline");
    defer animation.deinit(testing.allocator);

    var weights: [1]f32 = undefined;
    // A quarter across, which is 0.5 s. Over a unit segment the two tangent
    // terms come to 2t^3 - 3t^2 + t, or 0.09375, and t_d doubles it.
    animation.sampleWeights(0.5, &weights);
    try testing.expectApproxEqAbs(@as(f32, 0.1875), weights[0], tolerance);
}

// The count is what sampling relies on instead of a bounds check, so it is
// answered where the clip is built. An asset can state any of these.
test "a spline whose tangents do not match its keys is refused" {
    const keys = try vectorKeys(&.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 } });
    const tangents = try vectorTangents(&.{.{ .{ 0, 0, 0 }, .{ 0, 0, 0 } }});
    const channels = try oneChannel(.{
        .track = .{ .translation = .{ .keys = keys, .blend = .{ .cubicspline = tangents } } },
        .target_slot = 0,
    });
    defer {
        testing.allocator.free(keys);
        testing.allocator.free(tangents);
        testing.allocator.free(channels);
    }
    try testing.expectError(
        error.SplineTangentCountMismatch,
        Animation.init(testing.allocator, channels, "short"),
    );
}

test "a weight spline is measured against its targets as well as its keys" {
    const times = try testing.allocator.alloc(f32, 2);
    times[0] = 0.0;
    times[1] = 1.0;
    const values = try testing.allocator.alloc(f32, 4);
    @memset(values, 0.0);
    // Two keys and two targets need eight, which is what a track counting only
    // its keys would get wrong.
    const tangents = try testing.allocator.alloc(f32, 4);
    @memset(tangents, 0.0);
    const channels = try oneChannel(.{
        .track = .{ .weights = .{
            .times = times,
            .values = values,
            .width = 2,
            .blend = .{ .cubicspline = tangents },
        } },
        .target_slot = 0,
    });
    defer {
        testing.allocator.free(times);
        testing.allocator.free(values);
        testing.allocator.free(tangents);
        testing.allocator.free(channels);
    }
    try testing.expectError(
        error.SplineTangentCountMismatch,
        Animation.init(testing.allocator, channels, "short weights"),
    );
}
