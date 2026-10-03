const std = @import("std");
const res = @import("lenore-resources");

const testing = std.testing;

// A regression check, not a proof. It asserts one property: none of these types
// has a field that is directly a host allocator.
//
// That is narrower than "per-frame code allocates nothing". It does not see an
// allocator nested inside another field, reached through a pointer, or imported
// as a global, and it cannot see one used inside a method body. Allocation
// freedom rests on review of those methods; this only catches the cheapest way
// to lose it.
const frame_types = [_]type{
    res.SkeletonPose,
    res.NodeAnimator,
    res.Animation,
    res.AnimationChannel,
};

fn holdsHostAllocator(comptime T: type) bool {
    inline for (@typeInfo(T).@"struct".field_types) |field_type| {
        if (field_type == std.mem.Allocator) return true;
    }
    return false;
}

test "no per-frame type has a direct allocator field" {
    inline for (frame_types) |T| {
        if (comptime holdsHostAllocator(T)) {
            std.debug.print("{s} gained an allocator field\n", .{@typeName(T)});
            return error.PerFrameTypeAllocates;
        }
    }
}

// The templates a frame reads from are built once and may hold whatever they
// need, so they are deliberately not in the list above. Naming them here says
// the omission is a decision.
test "the load-time types are outside that rule" {
    try testing.expect(!holdsHostAllocator(res.SkeletonTemplate));
    try testing.expect(!holdsHostAllocator(res.NodeTemplate));
}
