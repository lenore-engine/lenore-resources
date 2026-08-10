pub const Filter = enum(u8) { nearest, linear };

// How a sample moves between mip levels, including not moving at all. glTF 2.0
// specification, 3.8.4.2: NEAREST and LINEAR sample the original image where the
// four mipmap filters name a pre-minified one, so a minification filter asking
// for no mipmapping is a state this type has to be able to hold. `none` is the
// one member that is a level-of-detail clamp rather than a filtering mode.
pub const MipmapMode = enum(u8) { none, nearest, linear };

pub const AddressMode = enum(u8) { repeat, mirrored_repeat, clamp_to_edge };

// A sampler identity, shared by asset import and rendering. It is a plain value
// of enums and a flag, so it hashes and compares field by field: that value
// identity is what makes it usable as a cache key.
//
// Sampler state is deliberately not part of an image's identity. glTF 2.0
// specification, 3.8.2: a texture pairs a source image with a sampler, and
// nothing stops two textures naming the same source with different samplers. An
// image deduplicated by content must therefore be able to carry a different wrap
// mode per material.
pub const SamplerConfig = struct {
    mag_filter: Filter = .linear,
    min_filter: Filter = .linear,
    mipmap_mode: MipmapMode = .linear,
    address_mode_u: AddressMode = .repeat,
    address_mode_v: AddressMode = .repeat,
    address_mode_w: AddressMode = .repeat,
    // Anisotropy is a per-sampler choice rather than a global default nobody can
    // decline. Its cost on this target is unmeasured, so the default is the one
    // that changes nothing about how textures look.
    anisotropic: bool = true,
};
