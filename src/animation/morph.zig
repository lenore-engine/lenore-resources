const std = @import("std");
const clip_module = @import("clip.zig");

const Allocator = std.mem.Allocator;
const Animation = clip_module.Animation;
const WeightTrack = clip_module.WeightTrack;

// Morph target weights: how much of each shape target a mesh blends in.
//
// The split is the one the skeleton and the node hierarchy make. A template
// holds what every instance of one morphed object shares and is never written
// after load; an animator holds one instance's weights and where it is in its
// clip. Two copies of an asset share the parsed clips and differ only in that.
//
// A weight belongs to a whole object rather than to a slot of a hierarchy, so
// there is no parent array here and nothing to propagate. What takes the place
// of the topology check is the width check below.
pub const Template = struct {
    // Every clip in the document whose weight channel drives this object. All of
    // them and not the first: which one plays is playback's choice, as it is for
    // a skin.
    clips: []Animation,
    // The pose before any clip plays, and what starting one returns to. glTF 2.0
    // specification, 3.7.4: an instantiated mesh takes its weights from
    // node.weights, from mesh.weights when that is undefined, and is
    // non-morphed when both are.
    //
    // Its length is the target count. Holding the count here rather than beside
    // it is what lets one check cover both.
    defaults: []f32,

    pub const InitError = error{
        // A clip with no weight channel. Sampling it would leave every weight at
        // zero rather than at the defaults, which is a pose the asset never
        // asked for.
        ClipWithoutWeights,
        // A track that is not exactly as wide as the target count. Too narrow
        // and sampling leaves the tail as the previous frame wrote it; too wide
        // and the keys address targets the mesh does not have.
        WeightWidthMismatch,
        // A weight channel with no keys. Sampling one yields zeros for the same
        // reason a missing channel does.
        EmptyWeightTrack,
        // Fewer values than the keys and the width call for. Sampling reads
        // key k at values[k * width ..][0..width], and in the shipping build a
        // short array is read past its end rather than caught.
        WeightValuesTruncated,
    };

    // Takes ownership of everything passed in, from this call and including on
    // failure: a rejected document is destroyed here rather than handed back for
    // a caller to take apart field by field. That is the discipline
    // node.Template.init follows.
    //
    // The checks are what let update below sample without one.
    pub fn init(allocator: Allocator, owned: Template) InitError!Template {
        var taken = owned;
        errdefer taken.deinit(allocator);

        for (owned.clips) |*clip| {
            const track = weightTrack(clip) orelse return error.ClipWithoutWeights;
            if (track.width != owned.defaults.len) return error.WeightWidthMismatch;
            if (track.times.len == 0) return error.EmptyWeightTrack;

            const needed = std.math.mul(usize, track.times.len, track.width) catch
                return error.WeightValuesTruncated;
            if (track.values.len < needed) return error.WeightValuesTruncated;
        }
        return taken;
    }

    pub fn deinit(self: *Template, allocator: Allocator) void {
        for (self.clips) |*clip| clip.deinit(allocator);
        allocator.free(self.clips);
        allocator.free(self.defaults);
        self.* = undefined;
    }

    pub fn targetCount(self: *const Template) usize {
        return self.defaults.len;
    }
};

pub const PlayError = error{NoSuchClip};

// One instance's playback. The weight array is allocated in init and never
// resizes, so update allocates nothing.
pub const Animator = struct {
    template: *const Template,
    // Elapsed since the active clip started, not a position inside it.
    elapsed: f32,
    // Null means nothing is playing: update returns immediately and an idle
    // instance costs nothing per frame.
    active_clip: ?u16,
    // What this instance blends now, one entry per target in the order the asset
    // declared them. This is the array an uploader reads.
    weights: []f32,

    pub fn init(allocator: Allocator, template: *const Template) Allocator.Error!Animator {
        var animator: Animator = .{
            .template = template,
            .elapsed = 0.0,
            .active_clip = null,
            .weights = try allocator.alloc(f32, template.targetCount()),
        };
        // The weights have to be valid to read even if no clip is ever played,
        // which is why the node animator propagates its bind pose here too.
        animator.resetToDefaults();
        return animator;
    }

    pub fn deinit(self: *Animator, allocator: Allocator) void {
        allocator.free(self.weights);
        self.* = undefined;
    }

    // Restarts a clip from its beginning. The reset is what keeps a switch
    // between clips deterministic: a clip is free to hold its first key past
    // zero, and the weights would otherwise show the previous clip until it does.
    pub fn play(self: *Animator, clip_index: u16) PlayError!void {
        if (clip_index >= self.template.clips.len) return error.NoSuchClip;
        self.resetToDefaults();
        self.active_clip = clip_index;
        self.elapsed = 0.0;
    }

    // Freezes the current blend. The weights stay where the last update left
    // them.
    pub fn stop(self: *Animator) void {
        self.active_clip = null;
    }

    // Advances time and samples the active clip. Host work only: nothing here
    // talks to a device.
    //
    // No reset precedes the sample. Template.init required every clip's track to
    // be exactly as wide as the target count, so the sample writes every weight
    // and none survives from the previous frame.
    pub fn update(self: *Animator, delta_time: f32) void {
        const clip_index = self.active_clip orelse return;
        const clip = &self.template.clips[clip_index];

        self.elapsed += delta_time;
        // Wrapping here bounds the accumulator rather than deciding playback:
        // cursorAt maps whatever it receives onto the clip's window, and an f32
        // that grows without bound loses the precision this needs.
        const span = clip.loopSpan();
        if (span > 0.0 and self.elapsed >= span) self.elapsed = @mod(self.elapsed, span);

        clip.sampleWeights(clip.cursorAt(self.elapsed), self.weights);
    }

    fn resetToDefaults(self: *Animator) void {
        @memcpy(self.weights, self.template.defaults);
    }
};

// The first weight track of a clip, which is the one sampleWeights answers with.
// A second weight channel on one object would be a document animating the same
// weights twice, and glTF 2.0 section 5.5.1 forbids two channels of one
// animation from having the same target.
fn weightTrack(animation: *const Animation) ?WeightTrack {
    for (animation.channels) |*channel| {
        switch (channel.track) {
            .weights => |track| return track,
            else => {},
        }
    }
    return null;
}
