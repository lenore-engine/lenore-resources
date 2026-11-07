const std = @import("std");
const zm = @import("zmath");
const res = @import("lenore-resources");

const testing = std.testing;
const Template = res.SkeletonTemplate;
const Pose = res.SkeletonPose;
const no_parent = res.no_parent;

const tolerance = 1e-5;

// zmath composes for a row vector: a point is transformed as v * M, per its
// module header. Applying the matrices that way here is what makes these tests
// describe the convention the engine actually composes in, rather than the one a
// reader assumes.
fn apply(matrix: zm.Mat, point: [3]f32) [3]f32 {
    const result = zm.mul(zm.f32x4(point[0], point[1], point[2], 1.0), matrix);
    return .{ result[0], result[1], result[2] };
}

fn translationOf(matrix: zm.Mat) [3]f32 {
    return .{ matrix[3][0], matrix[3][1], matrix[3][2] };
}

fn expectPoint(expected: [3]f32, actual: [3]f32) !void {
    for (expected, actual) |want, got| try testing.expectApproxEqAbs(want, got, tolerance);
}

// A root and one child hanging off it, with a single joint bound to the child.
const two_slot = struct {
    const parents = [_]u16{ no_parent, 0 };
    const prefixes = [_]zm.Mat{ zm.identity(), zm.identity() };
    const translations = [_]zm.Vec{
        zm.f32x4(1, 0, 0, 0),
        zm.f32x4(0, 2, 0, 0),
    };
    const rotations = [_]zm.Quat{ zm.qidentity(), zm.qidentity() };
    const scales = [_]zm.Vec{
        zm.f32x4(1, 1, 1, 0),
        zm.f32x4(1, 1, 1, 0),
    };
    const joint_slots = [_]u16{1};

    fn init(inverse_bind: []const zm.Mat) Template.Init {
        return .{
            .slot_parent = &parents,
            .slot_prefix = &prefixes,
            .bind_translations = &translations,
            .bind_rotations = &rotations,
            .bind_scales = &scales,
            .inverse_bind = inverse_bind,
            .joint_slot = &joint_slots,
        };
    }
};

test "a hierarchy accumulates parent transforms in one forward pass" {
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(testing.allocator, two_slot.init(&inverse_bind));
    defer template.deinit(testing.allocator);

    var pose = try Pose.init(testing.allocator, &template);
    defer pose.deinit(testing.allocator);
    pose.evaluate();

    // The root moves by its own translation.
    try expectPoint(.{ 1, 0, 0 }, apply(pose.world_transforms[0], .{ 0, 0, 0 }));
    // The child carries its own translation and then its parent's.
    try expectPoint(.{ 1, 2, 0 }, apply(pose.world_transforms[1], .{ 0, 0, 0 }));
    // The joint reads the slot it is bound to, not its own index.
    try expectPoint(.{ 1, 2, 0 }, apply(pose.joint_transforms[0], .{ 0, 0, 0 }));
}

// The property the whole scheme rests on: with the true inverse bind matrices,
// an unposed skeleton leaves its vertices exactly where the asset put them.
test "the bind pose maps to identity through the inverse bind matrices" {
    var measuring = try Template.init(testing.allocator, two_slot.init(&.{zm.identity()}));
    var measuring_pose = try Pose.init(testing.allocator, &measuring);
    measuring_pose.evaluate();
    const bind_world = measuring_pose.world_transforms[1];
    measuring_pose.deinit(testing.allocator);
    measuring.deinit(testing.allocator);

    const inverse_bind = [_]zm.Mat{zm.inverse(bind_world)};
    var template = try Template.init(testing.allocator, two_slot.init(&inverse_bind));
    defer template.deinit(testing.allocator);

    var pose = try Pose.init(testing.allocator, &template);
    defer pose.deinit(testing.allocator);
    pose.evaluate();

    try expectPoint(.{ 0, 0, 0 }, apply(pose.joint_transforms[0], .{ 0, 0, 0 }));
    try expectPoint(.{ 3, -4, 5 }, apply(pose.joint_transforms[0], .{ 3, -4, 5 }));
}

test "a root is placed by its prefix" {
    const prefixes = [_]zm.Mat{ zm.translation(10, 0, 0), zm.identity() };
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var params = two_slot.init(&inverse_bind);
    params.slot_prefix = &prefixes;

    var template = try Template.init(testing.allocator, params);
    defer template.deinit(testing.allocator);

    var pose = try Pose.init(testing.allocator, &template);
    defer pose.deinit(testing.allocator);
    pose.evaluate();

    try expectPoint(.{ 11, 0, 0 }, apply(pose.world_transforms[0], .{ 0, 0, 0 }));
    // The child inherits the placed root rather than the prefix of its own slot.
    try expectPoint(.{ 11, 2, 0 }, apply(pose.world_transforms[1], .{ 0, 0, 0 }));
}

test "posing writes locals and resetting restores the bind pose" {
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(testing.allocator, two_slot.init(&inverse_bind));
    defer template.deinit(testing.allocator);

    var pose = try Pose.init(testing.allocator, &template);
    defer pose.deinit(testing.allocator);

    pose.local_translations[1] = zm.f32x4(0, 5, 0, 0);
    pose.evaluate();
    try expectPoint(.{ 1, 5, 0 }, apply(pose.joint_transforms[0], .{ 0, 0, 0 }));

    pose.resetToBindPose();
    pose.evaluate();
    try expectPoint(.{ 1, 2, 0 }, apply(pose.joint_transforms[0], .{ 0, 0, 0 }));
}

test "root motion displaces the first slot and its descendants" {
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(testing.allocator, two_slot.init(&inverse_bind));
    defer template.deinit(testing.allocator);

    var pose = try Pose.init(testing.allocator, &template);
    defer pose.deinit(testing.allocator);

    pose.applyRootMotion(zm.f32x4(0, 0, 7, 0));
    pose.evaluate();

    try expectPoint(.{ 1, 0, 7 }, apply(pose.world_transforms[0], .{ 0, 0, 0 }));
    try expectPoint(.{ 1, 2, 7 }, apply(pose.world_transforms[1], .{ 0, 0, 0 }));
}

test "a skeleton with no slots is inert" {
    var template = try Template.init(testing.allocator, .{
        .slot_parent = &.{},
        .slot_prefix = &.{},
        .bind_translations = &.{},
        .bind_rotations = &.{},
        .bind_scales = &.{},
        .inverse_bind = &.{},
        .joint_slot = &.{},
    });
    defer template.deinit(testing.allocator);

    var pose = try Pose.init(testing.allocator, &template);
    defer pose.deinit(testing.allocator);

    pose.applyRootMotion(zm.f32x4(1, 1, 1, 0));
    pose.evaluate();
    try testing.expectEqual(@as(usize, 0), pose.jointCount());
}

// These come from an asset, and the per-frame pass has no check of its own
// because construction rejected the shapes that would need one.
test "malformed topology is rejected at construction" {
    const inverse_bind = [_]zm.Mat{zm.identity()};

    {
        // A parent that is not before its child would read a world transform
        // this frame has not written.
        const parents = [_]u16{ 1, no_parent };
        var params = two_slot.init(&inverse_bind);
        params.slot_parent = &parents;
        try testing.expectError(
            error.ParentNotBeforeChild,
            Template.init(testing.allocator, params),
        );
    }
    {
        // A slot naming itself is the same failure.
        const parents = [_]u16{ no_parent, 1 };
        var params = two_slot.init(&inverse_bind);
        params.slot_parent = &parents;
        try testing.expectError(
            error.ParentNotBeforeChild,
            Template.init(testing.allocator, params),
        );
    }
    {
        // A joint pointing outside the hierarchy would read outside the array.
        const slots = [_]u16{2};
        var params = two_slot.init(&inverse_bind);
        params.joint_slot = &slots;
        try testing.expectError(
            error.JointSlotOutOfRange,
            Template.init(testing.allocator, params),
        );
    }
    {
        const scales = [_]zm.Vec{zm.f32x4(1, 1, 1, 0)};
        var params = two_slot.init(&inverse_bind);
        params.bind_scales = &scales;
        try testing.expectError(
            error.SlotCountMismatch,
            Template.init(testing.allocator, params),
        );
    }
    {
        const slots = [_]u16{ 1, 1 };
        var params = two_slot.init(&inverse_bind);
        params.joint_slot = &slots;
        try testing.expectError(
            error.SlotCountMismatch,
            Template.init(testing.allocator, params),
        );
    }
}

test "the slot index space is bounded by what a parent reference can address" {
    const too_many = try testing.allocator.alloc(u16, std.math.maxInt(u16) + 2);
    defer testing.allocator.free(too_many);
    @memset(too_many, no_parent);

    try testing.expectError(error.TooManySlots, Template.init(testing.allocator, .{
        .slot_parent = too_many,
        .slot_prefix = &.{},
        .bind_translations = &.{},
        .bind_rotations = &.{},
        .bind_scales = &.{},
        .inverse_bind = &.{},
        .joint_slot = &.{},
    }));
}

test "composition applies scale, then rotation, then translation" {
    const quarter_turn = zm.quatFromAxisAngle(zm.f32x4(0, 0, 1, 0), std.math.pi / 2.0);
    const matrix = res.composeTransform(
        zm.f32x4(10, 0, 0, 0),
        quarter_turn,
        zm.f32x4(2, 2, 2, 0),
    );

    // A unit x point scales to (2,0,0), turns about z to (0,2,0), then
    // translates to (10,2,0). Any other order gives a different point.
    try expectPoint(.{ 10, 2, 0 }, apply(matrix, .{ 1, 0, 0 }));
}

const Animator = res.SkeletonAnimator;

// One clip that slides `target_slot` from the origin to x = 10 over two
// seconds. The caller owns it and frees it with `freeClips`.
fn slideClip(allocator: std.mem.Allocator, target_slot: u32) ![]res.Animation {
    const keys = try allocator.alloc(res.Keyframe(zm.Vec), 2);
    keys[0] = .{ .time = 0.0, .value = zm.f32x4(0, 0, 0, 0) };
    keys[1] = .{ .time = 2.0, .value = zm.f32x4(10, 0, 0, 0) };

    const channels = try allocator.alloc(res.AnimationChannel, 1);
    channels[0] = .{
        .track = .{ .translation = .{ .keys = keys } },
        .target_slot = target_slot,
    };

    const clips = try allocator.alloc(res.Animation, 1);
    clips[0] = try res.Animation.init(allocator, channels, "slide");
    return clips;
}

fn freeClips(allocator: std.mem.Allocator, clips: []res.Animation) void {
    for (clips) |*clip| clip.deinit(allocator);
    allocator.free(clips);
}

test "an animator poses the bind skeleton before anything plays" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    var animator = try Animator.init(allocator, &template, &.{});
    defer animator.deinit(allocator);

    // The joint is bound to the child, one unit above a root standing at x = 1.
    try testing.expectEqual(@as(?u16, null), animator.active_clip);
    try expectPoint(.{ 1, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));

    // An idle animator does no work and moves nothing.
    animator.update(1.0);
    try expectPoint(.{ 1, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));
}

test "playing a clip advances the joint by the elapsed delta" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    const clips = try slideClip(allocator, 0);
    defer freeClips(allocator, clips);

    var animator = try Animator.init(allocator, &template, clips);
    defer animator.deinit(allocator);
    try animator.play(0, .loop);

    // Half a second of a two-second slide to x = 10 puts the root at 2.5, and
    // the child rides it. Three unequal steps rather than one, so an animator
    // that replaced its cursor instead of accumulating lands somewhere else.
    animator.update(0.2);
    animator.update(0.25);
    animator.update(0.05);
    try expectPoint(.{ 2.5, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));
}

test "the cursor wraps to the clip's span instead of growing" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    const clips = try slideClip(allocator, 0);
    defer freeClips(allocator, clips);

    var animator = try Animator.init(allocator, &template, clips);
    defer animator.deinit(allocator);
    try animator.play(0, .loop);

    // Five and a half spans. The pose is the half-span one, and the accumulator
    // is bounded rather than at 11 seconds.
    animator.update(11.0);
    try testing.expect(animator.elapsed < 2.0);
    try expectPoint(.{ 5, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));
}

test "a clip played once holds its last key and reports it finished" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    const clips = try slideClip(allocator, 0);
    defer freeClips(allocator, clips);

    var animator = try Animator.init(allocator, &template, clips);
    defer animator.deinit(allocator);
    try animator.play(0, .once);

    animator.update(1.5);
    try testing.expect(!animator.finished());
    try expectPoint(.{ 7.5, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));

    // Past the two-second span: the slide's end, where a looping clip would be
    // back at its start, and the accumulator stops at the span.
    animator.update(0.75);
    try testing.expect(animator.finished());
    try testing.expectEqual(@as(f32, 2), animator.elapsed);
    try expectPoint(.{ 10, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));

    animator.update(5.0);
    try expectPoint(.{ 10, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));

    // The same clip looping never finishes.
    try animator.play(0, .loop);
    animator.update(2.0);
    try testing.expect(!animator.finished());
}

test "replaying restarts from the bind pose rather than from where it stopped" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    const clips = try slideClip(allocator, 0);
    defer freeClips(allocator, clips);

    var animator = try Animator.init(allocator, &template, clips);
    defer animator.deinit(allocator);

    try animator.play(0, .loop);
    animator.update(1.0);
    try expectPoint(.{ 5, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));

    // Back to the bind pose, and the joint transforms say so before a single
    // frame is sampled. A restart that only reset the cursor would leave the
    // pose where the previous playback put it.
    try animator.play(0, .loop);
    try testing.expectEqual(@as(f32, 0), animator.elapsed);
    try expectPoint(.{ 1, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));
}

test "stopping freezes the pose where it stands" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    const clips = try slideClip(allocator, 0);
    defer freeClips(allocator, clips);

    var animator = try Animator.init(allocator, &template, clips);
    defer animator.deinit(allocator);

    try animator.play(0, .loop);
    animator.update(1.0);
    animator.stop();
    animator.update(0.5);
    try expectPoint(.{ 5, 2, 0 }, apply(animator.jointTransforms()[0], .{ 0, 0, 0 }));
}

test "a clip index the skin does not have is refused" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    const clips = try slideClip(allocator, 0);
    defer freeClips(allocator, clips);

    var animator = try Animator.init(allocator, &template, clips);
    defer animator.deinit(allocator);

    // One clip exists, so index 1 is the first that does not.
    try testing.expectError(error.NoSuchClip, animator.play(1, .loop));
    try testing.expectEqual(@as(?u16, null), animator.active_clip);
}

test "a clip targeting a slot the skeleton lacks is refused at construction" {
    const allocator = testing.allocator;
    const inverse_bind = [_]zm.Mat{zm.identity()};
    var template = try Template.init(allocator, two_slot.init(&inverse_bind));
    defer template.deinit(allocator);

    // The skeleton has two slots, so slot 2 is the first out of range. Left
    // unchecked, sampling this clip would fail on every frame it played.
    const clips = try slideClip(allocator, 2);
    defer freeClips(allocator, clips);

    try testing.expectError(
        error.ClipTargetOutOfRange,
        Animator.init(allocator, &template, clips),
    );

    // And the last slot the skeleton does have is accepted, so the check is not
    // refusing everything.
    const inside = try slideClip(allocator, 1);
    defer freeClips(allocator, inside);
    var animator = try Animator.init(allocator, &template, inside);
    animator.deinit(allocator);
}

test "a root prefix composes with the baked chain, in that order" {
    const allocator = testing.allocator;

    // One root slot, offset four along y by the chain the template baked.
    var template = try res.SkeletonTemplate.init(allocator, .{
        .slot_parent = &.{res.no_parent},
        .slot_prefix = &.{zm.translation(0, 4, 0)},
        .bind_translations = &.{zm.f32x4(0, 0, 0, 1)},
        .bind_rotations = &.{zm.qidentity()},
        .bind_scales = &.{zm.f32x4(1, 1, 1, 1)},
        .inverse_bind = &.{zm.identity()},
        .joint_slot = &.{0},
    });
    defer template.deinit(allocator);

    var pose = try res.SkeletonPose.init(allocator, &template);
    defer pose.deinit(allocator);

    // Until anybody drives it, the pose is the template's own chain.
    pose.evaluate();
    try expectPoint(.{ 0, 4, 0 }, translationOf(pose.world_transforms[0]));

    // The carrier moved ten along x. The baked part is below it, so the four
    // along y is carried by that translation rather than added after it: the
    // other order puts the joint in the same place here and in the wrong one
    // the moment the carrier rotates.
    pose.setRootPrefix(0, zm.translation(10, 0, 0));
    pose.evaluate();
    try expectPoint(.{ 10, 4, 0 }, translationOf(pose.world_transforms[0]));

    // And with a quarter turn about z, which is what tells the two orders
    // apart: the baked offset turns with the carrier.
    pose.setRootPrefix(0, zm.mul(zm.rotationZ(std.math.pi / 2.0), zm.translation(10, 0, 0)));
    pose.evaluate();
    // Four along y turns into four along -x before the carrier's ten along x
    // applies, so the joint lands at six. Composed the other way round it would
    // sit at (10, 4, 0), which is what makes this the test of the order.
    try expectPoint(.{ 6, 0, 0 }, translationOf(pose.world_transforms[0]));
}
