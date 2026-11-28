const bounds = @import("bounds.zig");
const clip = @import("animation/clip.zig");
const draw2d = @import("draw2d.zig");
const hierarchy = @import("animation/hierarchy.zig");
const material = @import("material.zig");
const morph_animation = @import("animation/morph.zig");
const node_animation = @import("animation/node.zig");
const sampler = @import("sampler.zig");
const shelves = @import("shelves.zig");
const skeleton = @import("animation/skeleton.zig");
const text = @import("text.zig");
const trs = @import("trs.zig");
const vertex = @import("vertex.zig");

pub const Vec2 = vertex.Vec2;
pub const Vec3 = vertex.Vec3;
pub const Vec4 = vertex.Vec4;
pub const Vertex3D = vertex.Vertex3D;
pub const VertexStreams = vertex.VertexStreams;

// The two-dimensional draw list a UI produces and a renderer consumes.
pub const Vertex2D = draw2d.Vertex2D;
pub const DrawCommand = draw2d.DrawCommand;
pub const DrawListStorage = draw2d.DrawListStorage;
pub const DrawIndex = draw2d.DrawIndex;
pub const ImageHandle = draw2d.ImageHandle;
pub const PremultipliedColor = draw2d.PremultipliedColor;
pub const Rect = draw2d.Rect;

// Shaped text, which a shaper produces and a UI draws.
pub const FontMetrics = text.FontMetrics;
pub const GlyphPlacement = text.GlyphPlacement;
pub const GlyphRun = text.GlyphRun;
pub const ShapedGlyph = text.ShapedGlyph;
pub const SubpixelBuckets = text.SubpixelBuckets;
pub const SubpixelSplit = text.SubpixelSplit;
pub const subpixelSplit = text.subpixelSplit;

// Room for pictures placed one at a time in one image, and what of it was
// written since a caller last took it.
pub const Shelves = shelves.Shelves;
pub const ShelfError = shelves.Error;
pub const Box = shelves.Box;
pub const DirtyBox = shelves.Dirty;

pub const Bounds = bounds.Bounds;
pub const Aabb = bounds.Aabb;
pub const Sphere = bounds.Sphere;

pub const MaterialInfo = material.MaterialInfo;

pub const SamplerConfig = sampler.SamplerConfig;
pub const Filter = sampler.Filter;
pub const MipmapMode = sampler.MipmapMode;
pub const AddressMode = sampler.AddressMode;

pub const Animation = clip.Animation;
pub const AnimationInitError = clip.InitError;
pub const AnimationSampleError = clip.SampleError;
pub const AnimationChannel = clip.Channel;
pub const AnimationTrack = clip.Track;
pub const Keyframe = clip.Keyframe;
pub const Tangents = clip.Tangents;
pub const TransformTrack = clip.TransformTrack;
pub const Blend = clip.Blend;
pub const Interpolation = clip.Interpolation;
pub const TargetPath = clip.TargetPath;
pub const WeightTrack = clip.WeightTrack;
pub const WeightBlend = clip.WeightBlend;
pub const Slot = hierarchy.Slot;
pub const no_parent = hierarchy.no_parent;
// Exported because a loader has to refuse a hierarchy too large before it
// narrows anything to Slot, and the limit belongs to the type rather than to
// each loader's own copy of the derivation.
pub const max_slots = hierarchy.max_slots;
pub const MorphTemplate = morph_animation.Template;
pub const MorphAnimator = morph_animation.Animator;
pub const NodeTemplate = node_animation.Template;
pub const NodeAnimator = node_animation.Animator;
pub const SkeletonTemplate = skeleton.Template;
pub const SkeletonPose = skeleton.Pose;
pub const SkeletonAnimator = skeleton.Animator;
pub const SkeletonAnimatorInitError = skeleton.AnimatorInitError;
pub const SkeletonPlayError = skeleton.PlayError;
pub const composeTransform = trs.composeTransform;
