const std = @import("std");
const res = @import("lenore-resources");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Template = res.MorphTemplate;
const Animator = res.MorphAnimator;

const tolerance = 1e-5;

fn expectWeights(expected: []const f32, actual: []const f32) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |want, got| try testing.expectApproxEqAbs(want, got, tolerance);
}

// One weight clip. `values` is one row of `width` weights per time, the target
// index varying fastest, which is the layout WeightTrack documents.
fn weightClip(
    allocator: Allocator,
    name: []const u8,
    width: u32,
    times: []const f32,
    values: []const f32,
) !res.Animation {
    const channels = try allocator.alloc(res.AnimationChannel, 1);
    errdefer allocator.free(channels);

    const owned_times = try allocator.dupe(f32, times);
    errdefer allocator.free(owned_times);
    const owned_values = try allocator.dupe(f32, values);
    errdefer allocator.free(owned_values);

    channels[0] = .{
        .track = .{ .weights = .{
            .times = owned_times,
            .values = owned_values,
            .width = width,
        } },
        .target_slot = 0,
        .interpolation = .linear,
    };
    return res.Animation.init(allocator, channels, name);
}

// Two targets over two seconds: the first fades in as the second fades out.
fn buildTemplate(allocator: Allocator, defaults: []const f32) !Template {
    const clips = try allocator.alloc(res.Animation, 1);
    errdefer allocator.free(clips);
    clips[0] = try weightClip(
        allocator,
        "blend",
        2,
        &.{ 0.0, 2.0 },
        &.{ 0.0, 1.0, 1.0, 0.0 },
    );
    errdefer clips[0].deinit(allocator);

    const owned_defaults = try allocator.dupe(f32, defaults);
    errdefer allocator.free(owned_defaults);

    return Template.init(allocator, .{ .clips = clips, .defaults = owned_defaults });
}

test "morph animator: the defaults are the blend before anything plays" {
    var template = try buildTemplate(testing.allocator, &.{ 0.1, 0.9 });
    defer template.deinit(testing.allocator);

    var animator = try Animator.init(testing.allocator, &template);
    defer animator.deinit(testing.allocator);

    try expectWeights(&.{ 0.1, 0.9 }, animator.weights);

    // An animator with no active clip is not advanced by time passing.
    animator.update(1.0);
    try expectWeights(&.{ 0.1, 0.9 }, animator.weights);
}

test "morph animator: update blends between two keys" {
    var template = try buildTemplate(testing.allocator, &.{ 0.1, 0.9 });
    defer template.deinit(testing.allocator);

    var animator = try Animator.init(testing.allocator, &template);
    defer animator.deinit(testing.allocator);

    try animator.play(0);
    // Starting a clip resets to the defaults and samples nothing: the first
    // update is what places the blend on the clip's own timeline.
    try expectWeights(&.{ 0.1, 0.9 }, animator.weights);

    animator.update(0.5);
    try expectWeights(&.{ 0.25, 0.75 }, animator.weights);
    animator.update(0.5);
    try expectWeights(&.{ 0.5, 0.5 }, animator.weights);
    animator.update(0.5);
    try expectWeights(&.{ 0.75, 0.25 }, animator.weights);
}

test "morph animator: playback loops over the keyed window" {
    const clips = try testing.allocator.alloc(res.Animation, 1);
    // A clip whose first key sits at one second. Looping over [0, duration]
    // would hold that key for the first second of every iteration.
    clips[0] = try weightClip(
        testing.allocator,
        "offset",
        1,
        &.{ 1.0, 3.0 },
        &.{ 0.0, 1.0 },
    );
    const defaults = try testing.allocator.dupe(f32, &.{0.0});
    var template = try Template.init(testing.allocator, .{ .clips = clips, .defaults = defaults });
    defer template.deinit(testing.allocator);

    var animator = try Animator.init(testing.allocator, &template);
    defer animator.deinit(testing.allocator);

    try animator.play(0);
    animator.update(1.0);
    try expectWeights(&.{0.5}, animator.weights);
    // Two seconds is the whole window, so this lands where the previous call
    // did rather than at the clip's end.
    animator.update(2.0);
    try expectWeights(&.{0.5}, animator.weights);
}

test "morph animator: stop freezes the blend and play returns to the defaults" {
    var template = try buildTemplate(testing.allocator, &.{ 0.1, 0.9 });
    defer template.deinit(testing.allocator);

    var animator = try Animator.init(testing.allocator, &template);
    defer animator.deinit(testing.allocator);

    try animator.play(0);
    animator.update(1.0);
    try expectWeights(&.{ 0.5, 0.5 }, animator.weights);

    animator.stop();
    animator.update(1.0);
    try expectWeights(&.{ 0.5, 0.5 }, animator.weights);

    try animator.play(0);
    try expectWeights(&.{ 0.1, 0.9 }, animator.weights);
}

test "morph animator: play rejects a clip the template does not have" {
    var template = try buildTemplate(testing.allocator, &.{ 0.0, 0.0 });
    defer template.deinit(testing.allocator);

    var animator = try Animator.init(testing.allocator, &template);
    defer animator.deinit(testing.allocator);

    try testing.expectError(error.NoSuchClip, animator.play(1));
    try testing.expectEqual(@as(?u16, null), animator.active_clip);
}

// The four rejections below hand Template.init an allocation it has to destroy
// on the way out. testing.allocator is what proves it did.

test "morph template: a clip with no weight channel is rejected" {
    const keys = try testing.allocator.alloc(res.Keyframe(@import("zmath").Vec), 1);
    keys[0] = .{ .time = 0.0, .value = .{ 0, 0, 0, 0 } };
    const channels = try testing.allocator.alloc(res.AnimationChannel, 1);
    channels[0] = .{ .track = .{ .translation = keys }, .target_slot = 0, .interpolation = .linear };

    const clips = try testing.allocator.alloc(res.Animation, 1);
    clips[0] = try res.Animation.init(testing.allocator, channels, "slide");
    const defaults = try testing.allocator.dupe(f32, &.{0.0});

    try testing.expectError(
        error.ClipWithoutWeights,
        Template.init(testing.allocator, .{ .clips = clips, .defaults = defaults }),
    );
}

test "morph template: a track not as wide as the target count is rejected" {
    const clips = try testing.allocator.alloc(res.Animation, 1);
    clips[0] = try weightClip(testing.allocator, "narrow", 1, &.{0.0}, &.{0.0});
    const defaults = try testing.allocator.dupe(f32, &.{ 0.0, 0.0 });

    try testing.expectError(
        error.WeightWidthMismatch,
        Template.init(testing.allocator, .{ .clips = clips, .defaults = defaults }),
    );
}

test "morph template: a weight channel with no keys is rejected" {
    const clips = try testing.allocator.alloc(res.Animation, 1);
    clips[0] = try weightClip(testing.allocator, "empty", 1, &.{}, &.{});
    const defaults = try testing.allocator.dupe(f32, &.{0.0});

    try testing.expectError(
        error.EmptyWeightTrack,
        Template.init(testing.allocator, .{ .clips = clips, .defaults = defaults }),
    );
}

test "morph template: fewer values than the keys call for is rejected" {
    const clips = try testing.allocator.alloc(res.Animation, 1);
    // Two keys of two weights each want four values.
    clips[0] = try weightClip(testing.allocator, "short", 2, &.{ 0.0, 1.0 }, &.{ 0.0, 1.0, 1.0 });
    const defaults = try testing.allocator.dupe(f32, &.{ 0.0, 0.0 });

    try testing.expectError(
        error.WeightValuesTruncated,
        Template.init(testing.allocator, .{ .clips = clips, .defaults = defaults }),
    );
}
