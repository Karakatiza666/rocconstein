import Lamps
import Lit
import PhaseDraws
import Put
import Record
import RoomBytes
import gpu.Gfx
import math.Camera
import math.Math
import math.Vec3
import "bloom.wgsl" as bloom_file : Str
import "display.wgsl" as display_file : Str
import "haze.wgsl" as haze_file : Str
import "layout.wgsl" as layout_file : Str
import "light.wgsl" as light_file : Str
import "shine.wgsl" as shine_file : Str
import "shine_plain.wgsl" as shine_plain_file : Str
import "sky_map.wgsl" as sky_map_file : Str
import "show_direct.wgsl" as show_direct_file : Str
import "show_flat.wgsl" as show_flat_file : Str
import "show_hdr.wgsl" as show_hdr_file : Str
import "shown_fine.wgsl" as shown_fine_file : Str
import "shown_one.wgsl" as shown_one_file : Str
import "sky.wgsl" as sky_file : Str
import "surface.wgsl" as surface_file : Str
import "tone.wgsl" as tone_file : Str
import "through.wgsl" as through_file : Str
import "veil.wgsl" as veil_file : Str
import "view.wgsl" as view_file : Str

bloom_source : Str
bloom_source = Gfx.wgsl(bloom_file)

display_source : Str
display_source = Gfx.wgsl(display_file)

haze_source : Str
haze_source = Gfx.wgsl(haze_file)

through_source : Str
through_source = Gfx.wgsl(through_file)

layout_source : Str
layout_source = Gfx.wgsl(layout_file)

light_source : Str
light_source = Gfx.wgsl(light_file)

shine_source : Str
shine_source = Gfx.wgsl(shine_file)

shine_plain_source : Str
shine_plain_source = Gfx.wgsl(shine_plain_file)

sky_map_source : Str
sky_map_source = Gfx.wgsl(sky_map_file)

show_direct : Str
show_direct = Gfx.wgsl(show_direct_file)

show_flat : Str
show_flat = Gfx.wgsl(show_flat_file)

show_hdr : Str
show_hdr = Gfx.wgsl(show_hdr_file)

shown_fine : Str
shown_fine = Gfx.wgsl(shown_fine_file)

shown_one : Str
shown_one = Gfx.wgsl(shown_one_file)

sky_source : Str
sky_source = Gfx.wgsl(sky_file)

surface_source : Str
surface_source = Gfx.wgsl(surface_file)

veil_source : Str
veil_source = Gfx.wgsl(veil_file)

view_source : Str
view_source = Gfx.wgsl(view_file)

tone_keep_hue : Str
tone_keep_hue = Gfx.wgsl(tone_file)

# No curve: `to_srgb` clamps.
tone_clamp : Str
tone_clamp = "fn tone(c : vec3<f32>) -> vec3<f32> { return c; }\n"

## The frame of a game: one command list with all passes, and one buffer with all data that the
## CPU makes for the picture.
##
## ```roc
## s1 = stage.turn().begin(Deep(camera), size).light(Sun(sun))
## (s2, room) = s1.room(16, |b| b.f32(1).f32(2).f32(3).f32(4))
## s3 = s2.draw(Opaque, |d| d.pipeline(p).group(2, records).draw({ vertices: 3, instances: 1, first_vertex: 0, first_instance: (room.offset // 16).to_u32_wrap() }))
## s4 = s3.records(encoder.bytes()).finish()
## s4.commands()
## ```
##
## Each turn starts with `turn` and ends with `finish`. A turn with no `begin`, or before
## `install`, gives a list with the side writes and the records only.
Stage :: {
	now : Stage.Now,
	# The command list. Its first record is the one write of the frame buffer, so the rooms are
	# written straight into the list.
	out : List(U8),
	# The writes and records that come after the frame buffer and before the passes.
	side : List(U8),
	# The bytes of all draws, an item for each key, and the place of each item in the bytes.
	draws : List(U8),
	keys : List(U64),
	spans : List(U64),
	lamps : Lamps,
}.{

	## Make one from `flat`, `solid`, `light_solid`, `above` or `light_above`, and pass it through `fit`.
	##
	## | Picture | Use | Passes |
	## | --- | --- | --- |
	## | `Flat` | 2D, no depth test | main |
	## | `Direct` | 3D on phones | shadows, main |
	## | `Hdr` | 3D with a main picture in linear light. `scale` is its size relative to the target | shadows, main, bloom, display |
	Config : {
		picture : [Flat, Direct, Hdr({ bloom : Bool, scale : F32 })],

		## `Image` is an `Rgba8` texture of the app of this size, with the usage `Target`.
		target : [Surface, Image({ width : U32, height : U32 })],

		## Samples of each pixel of the main pass: 1 or 4.
		samples : U8,

		## 1 to 4 cascades of `size` x `size` texels, up to `far` from the eye.
		##
		## `Ground` is for a camera above the land: the cascades enclose the land in the picture, at
		## each height and zoom of the camera. The land and all on it lie between the heights `low`
		## and `high`. A narrow range gives sharper shadows.
		shadows : Stage.Shadows,

		## The size of the frame buffer. A room that does not fit is dropped.
		frame_bytes : U64,

		## How light above what a screen shows, and dark light, becomes a pixel. `KeepHue` rolls
		## off bright light and takes the reflection of 0.04 away from dark colours. It scales
		## the three channels alike, so a colour keeps its hue. `Clamp` has no curve: each
		## channel is cut off at 1.
		tone : [KeepHue, Clamp],

		## The colour behind everything, encoded as sRGB. `Hdr` maps its tone like that of all light.
		clear : { r : F32, g : F32, b : F32, a : F32 },

		## Darkness over the ground, such as what a player of a strategy game does not see:
		## `width` x `height` cells of `cell` metres in x and z, the corner of the first one at
		## (`x`, `z`). `veil` sets how much light reaches each cell, and `light_surface`
		## multiplies with it. Before the first `veil` all cells are dark. `Flat` has no veil. Make
		## it with `veil_over`.
		veil : [NoVeil, Veil(Stage.VeilPart)],

		## Air that takes the colour of the sky with the distance: `light_surface` blends into
		## `colour` (sRGB, r in the low byte) from `near` metres from the eye on, and gives `colour`
		## alone from `far` on. With the colour of `clear`, the world has no edge that a player sees.
		## `Flat` has no haze. Make it with `haze_over`.
		haze : [NoHaze, Haze(Stage.HazePart)],

		## Reflections of the sky: `light_surface` gives a reflection the colour `up` or `down` of
		## `Ambient` by its direction, and more of it at a flat angle. Without it a reflection has
		## the light of the matte surface, and metal looks flat. `Flat` has none. Write
		## `Stage.sky_shine`, which needs no texture, or `Stage.sky_map` for the light of a real sky.
		shine : [NoShine, Shine(Stage.ShinePart)],

		## Light through leaves, wax and skin: the materials that the build of the packs gives a `scatter`.
		## Without it they are solid. `Flat` has no such light. Take `light_through`.
		through : [NoThrough, Through(Stage.ThroughPart)],
		caps : Gfx.Caps,
	}

	## The distances and the colour of `Config.haze`.
	Haze : { near : F32, far : F32, colour : U32 }

	HazePart : { air : Stage.Haze, fits : Stage.Haze, Bool -> Bool, surface : Stage.Haze, Str -> Str }

	## A haze with these numbers, for `Config.haze`.
	haze_over : Stage.Haze -> [NoHaze, Haze(Stage.HazePart)]
	haze_over = |air| Haze({ air, fits: |h, is_flat| !is_flat and h.near >= 0 and h.far > h.near, surface: hazy_surface })

	# The code comes with the value, as that of the veil.
	ShinePart : {
		sky : {} -> Str,
		slots : List(Gfx.Slot) -> List(Gfx.Slot),
		kit : Gfx.Kit -> Gfx.Kit,
		# The number of textures that the kit has after that of the map.
		map : Gfx.Made, U64 -> Stage.Map,
	}

	## The texture and the buffer of `sky_map`. 0 without it.
	Map : { texture : U64, numbers : U64 }

	## Reflections of the sky, for `Config.shine`.
	sky_shine : [NoShine, Shine(Stage.ShinePart)]
	sky_shine = Shine({ sky: |_| Str.concat(shine_plain_source, shine_source), slots: |lit| lit, kit: |made| made, map: |_, _| no_map })

	## Light from a map of a real sky, for `Config.shine`: reflections show it, sharp or rough, and
	## matte surfaces have its light from all sides. The build makes the map from a `.hdr` panorama,
	## and `Stage.sky` shows it. The colours of `Ambient` scale the map, `up` where it shows the sky
	## and `down` where it shows the ground: 1 for both gives the light of the file. Before the first
	## `Stage.sky` the light is black.
	sky_map : [NoShine, Shine(Stage.ShinePart)]
	sky_map = Shine({ sky: |_| Str.concat(sky_map_source, shine_source), slots: map_slots, kit: with_sky_map, map: map_of })

	# `lights`, `surface` and `model` change light.wgsl, surface.wgsl or veil.wgsl, and model.wgsl of `draw`.
	ThroughPart : { fits : Bool -> Bool, lights : Str -> Str, surface : Str -> Str, model : Str -> Str }

	## The light through surfaces, for `Config.through`.
	light_through : [NoThrough, Through(Stage.ThroughPart)]
	light_through = Through({ fits: |is_flat| !is_flat, lights: lights_through, surface: surface_through, model: model_through })

	## The text of model.wgsl for this config. For `draw` only.
	model_text : Stage.Config, Str -> Str
	model_text = |raw, text|
		match Stage.fit(raw, raw.caps).through {
			Through(part) => (part.model)(text)
			NoThrough => text
		}

	## The shadows of the sun, for `Config.shadows`.
	Shadows : [
		NoShadows,
		Cascades({ count : U32, size : U32, far : F32 }),
		Ground({ count : U32, size : U32, far : F32, low : F32, high : F32 }),
	]

	## The cells of `Config.veil`.
	Veil : { x : F32, z : F32, cell : F32, width : U32, height : U32 }

	# The code comes with the cells, so a game that makes no veil has none of it. The compiler keeps
	# both branches of a `match` on a config, but not a call of a function that no code makes. So a
	# branch for `Veil` or `Haze` does nothing before it calls one of these.
	VeilPart : {
		cells : Stage.Veil,
		fit : Stage.Veil, U32 -> Try(Stage.Veil, [NoCells]),
		slots : List(Gfx.Slot) -> List(Gfx.Slot),
		kit : Gfx.Kit, Stage.Veil -> Gfx.Kit,
		texture : List(U64) -> U64,
		cover : Stage.Veil -> Stage.Cover,
		surface : {} -> Str,
	}

	## A veil over these cells, for `Config.veil`.
	veil_over : Stage.Veil -> [NoVeil, Veil(Stage.VeilPart)]
	veil_over = |cells|
		Veil({
			cells,
			fit: fit_veil,
			slots: veil_slots,
			kit: with_veil,
			texture: |made| made.last() ?? 0,
			cover: |v| { x: v.x, z: v.z, per_width: 1 / (v.width.to_f32() * v.cell), per_height: 1 / (v.height.to_f32() * v.cell), width: v.width, height: v.height },
			surface: |_| veil_source,
		})

	## When and how a draw is drawn, in the order of the frame. `Casters` draws into each shadow
	## cascade. `Blend` has the distance from the eye: far draws come first, and equal distances
	## keep the order of the calls. `Over` is in the world but not depth tested. `Screen` has CSS
	## pixels from the top left corner. `Ground` is the land under all solid things: it comes after
	## them, so the GPU lights only what they do not cover, and at an equal depth they win. A
	## picture with no depth, `Flat`, draws its ground in `Opaque`, before what stands on it.
	Phase : [Casters, Opaque, Ground, Sky, Blend(F32), Debug, Over, Screen]

	## The camera of a frame. `Field` shows a field from (0, 0) to its size, whole and in the
	## middle of the target. `Plane` has its point in the middle, with `zoom` CSS pixels a unit.
	## In both, y goes down and z has no effect. `Deep` is a perspective view with no far plane.
	Eye : [Field({ width : F32, height : F32 }), Plane({ x : F32, y : F32, zoom : F32 }), Deep(Camera.Camera)]

	## The target in device pixels, and the device pixels of a CSS pixel.
	Size : { width : U32, height : U32, scale : F32 }

	## `toward` points to the sun. `colour` is linear, and 1 on a white matte face gives 1.
	Sun : { toward : Vec3.Vec3, colour : Vec3.Vec3, casts : Bool }

	## `Ambient` is the light from the sky and from the ground, in linear colour.
	##
	## `Point` and `Spot` are lamps. They give the light of a sun of the same `colour` at distance
	## 1, less with the square of the distance, and none from `range` on. A spot shines along
	## `toward`, with angles from there in radians: full light up to `inner`, none from `outer`
	## on. Lamps cast no shadow.
	Light : [
		Sun(Stage.Sun),
		Ambient({ up : Vec3.Vec3, down : Vec3.Vec3 }),
		Point({ at : Vec3.Vec3, range : F32, colour : Vec3.Vec3 }),
		Spot({ at : Vec3.Vec3, range : F32, colour : Vec3.Vec3, toward : Vec3.Vec3, inner : F32, outer : F32 }),
	]

	## The facts of the camera for culling and LOD.
	##
	## | Field | `deep` | not `deep` |
	## | --- | --- | --- |
	## | `right`, `up`, `forward` | the unit axes of the picture | x, -y, z |
	## | `tan_x`, `tan_y` | half the picture at distance 1 | half the picture in units |
	## | `sec_x`, `sec_y` | the secants of the half angles | 1 |
	## | `pixels` | device pixels of a unit at distance 1 | device pixels of a unit |
	## | `shadow_at`, `shadow_far` | a thing in this sphere can throw a shadow into the picture. The radius is 0 without shadows | 0 |
	View : { eye : Vec3.Vec3, right : Vec3.Vec3, up : Vec3.Vec3, forward : Vec3.Vec3, tan_x : F32, tan_y : F32, sec_x : F32, sec_y : F32, near : F32, far : F32, pixels : F32, shadow_at : Vec3.Vec3, shadow_far : F32, deep : Bool }

	## A place in the frame buffer, whose handle is `buffer`. `bytes` is 0 when the room was
	## dropped, and then nothing may be drawn from it.
	Room : { buffer : U64, offset : U64, bytes : U64 }

	## What a pipeline of a phase needs: the fields of its `Gfx.Shape`, the slots of the groups
	## 0 and 2, and the WGSL to put before its source.
	Fit : {
		depth : Gfx.Depth,
		color_targets : List({ format : Gfx.Colour, blend : Gfx.Blend }),
		samples : U8,
		bias : { constant : I32, slope : F32 },
		group0 : List(Gfx.Slot),
		records : List(Gfx.Slot),
		prelude : Str,
	}

	## A pass with one triangle over its whole target. Its pipeline has the view as group 0.
	Step : { target : U64, pipeline : U64, group : U64 }

	## The handles of the objects of the stage. 0 is an object that the picture does not have.
	Parts : {
		target : U64,
		colour : U64,
		depth : U64,
		resolved : U64,
		atlas : U64,
		frame : U64,
		view_group : U64,
		lit_group : U64,

		## The texture of `Config.veil`.
		veil : U64,
		map : Stage.Map,

		## The group 2 of CPU records: the whole frame buffer.
		records : U64,
		display : { pipeline : U64, group : U64 },
		bloom : List(Stage.Step),
	}

	## The part of a stage that a turn does not write. It is in a box, so that a turn does not
	## copy its bytes into the new model.
	# `Kept` is what a frame needs of the config. It has no functions: the compiler does not see
	# through a box, so there each of them would keep its code in every game.
	Base : { cfg : Stage.Kept, parts : Stage.Parts }
	Kept : { picture : [Flat, Direct, Hdr({ bloom : Bool, scale : F32 })], shadows : Stage.Shadows, frame_bytes : U64, clear : { r : F32, g : F32, b : F32, a : F32 }, veil : Stage.Cover }

	# The veil for a frame: the corner, 1 over its size, and its cells. All are 0 with no veil.
	Cover : { x : F32, z : F32, per_width : F32, per_height : F32, width : U32, height : U32 }

	## The values of one frame. For the package only.
	Now : { base : Box(Stage.Base), ready : Bool, live : Bool, sun : Lit.Sun, sky : Lit.Sky, view : Stage.View, dropped : U32, posed : Stage.Posed, shown : U32 }

	## The matrices for joints that the draws of a turn took, and the actors of the turn that
	## found no room. For the package `draw` only.
	Posed : { matrices : U32, unposed : U32 }

	## 2D.
	flat : Stage.Config
	flat = {
		picture: Flat,
		target: Surface,
		samples: 1,
		shadows: NoShadows,
		tone: KeepHue,
		frame_bytes: 4194304,
		clear: { r: 0, g: 0, b: 0, a: 1 },
		veil: NoVeil,
		haze: NoHaze,
		shine: NoShine,
		through: NoThrough,
		caps: { bc: Bool.False, astc: Bool.False, rg11b10: Bool.False, timestamps: Bool.False, texture_2d: 8192, layers: 256 },
	}

	## 3D for desktop GPUs.
	solid : Stage.Config
	solid = { ..flat, picture: Hdr({ bloom: Bool.True, scale: 1 }), samples: 4, shadows: Cascades({ count: 3, size: 2048, far: 120 }) }

	## 3D for phones: no pass stores a picture that a later pass reads, except the shadows.
	light_solid : Stage.Config
	light_solid = { ..flat, picture: Direct, samples: 4, shadows: Cascades({ count: 2, size: 1024, far: 60 }) }

	## `above` for phones: no bloom, and 4 samples for the smooth edges. The GPU of a phone keeps them in its own
	## memory, and no later pass reads the picture.
	light_above : Stage.Config
	light_above = { ..light_solid, shadows: Ground({ count: 1, size: 1536, far: 400, low: -10, high: 20 }) }

	## 3D for a camera above the land, on desktop GPUs. One cascade follows the land in the picture. A
	## main picture larger than the target gives smooth edges, and thin things such as pikes, for less
	## than 4 samples where many small things have many edges. Give `low` and `high` of the own land.
	above : Stage.Config
	above = { ..flat, picture: Hdr({ bloom: Bool.True, scale: 1.4 }), samples: 1, shadows: Ground({ count: 1, size: 2048, far: 400, low: -10, high: 20 }) }

	## The config for a device: it keeps the caps and lowers what the device or the picture
	## cannot do. Use the result for `kit`, `parts`, `new`, `fit_of` and the pipelines.
	fit : Stage.Config, Gfx.Caps -> Stage.Config
	fit = |c, caps| {
		is_flat = c.picture == Flat
		picture = match c.picture {
			Hdr(h) => Hdr({ ..h, scale: h.scale.max(0.1).min(2) })
			other => other
		}
		fitting = |count, size| (count.min(4), size.min(caps.texture_2d // count.min(4).max(1)))
		shadows = match c.shadows {
			Cascades(s) if !is_flat and s.count > 0 and s.size > 0 => {
				(count, size) = fitting(s.count, s.size)
				Cascades({ ..s, count, size })
			}
			Ground(s) if !is_flat and s.count > 0 and s.size > 0 => {
				(count, size) = fitting(s.count, s.size)
				Ground({ ..s, count, size })
			}
			_ => NoShadows
		}
		cover = match c.veil {
			Veil(part) =>
				match (part.fit)(part.cells, if (is_flat) 0 else caps.texture_2d) {
					Ok(cells) => Veil({ ..part, cells })
					Err(NoCells) => NoVeil
				}
			NoVeil => NoVeil
		}
		haze = match c.haze {
			Haze(part) => if ((part.fits)(part.air, is_flat)) Haze(part) else NoHaze
			NoHaze => NoHaze
		}
		through = match c.through {
			Through(part) => if ((part.fits)(is_flat)) Through(part) else NoThrough
			NoThrough => NoThrough
		}
		{
			..c,
			picture,
			shadows,
			veil: cover,
			haze,
			shine: if (is_flat) NoShine else c.shine,
			through,
			samples: if (is_flat or c.samples < 2) 1 else 4,
			# Whole words, room for the parts of the stage, and the storage binding limit of WebGPU.
			frame_bytes: (c.frame_bytes // 4 * 4).max(8192).min(134217728),
			caps,
		}
	}

	## What a pipeline of `phase` needs. The distance of `Blend` has no effect. Use the blend
	## `Replace` for opaque draws and `Premultiplied` for the others.
	fit_of : Stage.Config, Stage.Phase, Gfx.Blend -> Stage.Fit
	fit_of = |raw, phase, blend| {
		c = Stage.fit(raw, raw.caps)
		is_flat = c.picture == Flat
		is_hdr = !is_flat and c.picture != Direct
		main = {
			depth: NoDepth,
			color_targets: [{ format: main_format(c), blend }],
			samples: c.samples,
			bias: { constant: 0, slope: 0 },
			group0: if (is_flat) view_slots else lit_slots_of(c),
			records: record_slots,
			prelude: prelude_of(c, if (is_flat) show_flat else if (is_hdr) show_hdr else show_direct),
		}
		# The depth of the main pass is 1 at the near plane and 0 at infinity.
		tested = |writes| if (is_flat) NoDepth else Depth({ compare: GreaterEqual, write: writes })
		behind = if (is_flat) NoDepth else Depth({ compare: Greater, write: Bool.True })
		match phase {
			Casters => { ..main, depth: Depth({ compare: LessEqual, write: Bool.True }), color_targets: [], samples: 1, bias: { constant: 2, slope: 2 }, group0: view_slots }
			Opaque => { ..main, depth: tested(Bool.True) }
			Ground => { ..main, depth: behind }
			Sky | Blend(_) | Debug => { ..main, depth: tested(Bool.False) }
			Over | Screen => {
				late = { ..main, prelude: prelude_of(c, show_flat) }
				if is_hdr {
					{ ..late, color_targets: [{ format: target_format(c), blend }], samples: 1, group0: view_slots }
				} else if is_flat {
					late
				} else {
					{ ..late, depth: Depth({ compare: Always, write: Bool.False }) }
				}
			}
		}
	}

	## The GPU objects of the stage. Give what the adapter makes of them to `parts`.
	kit : Stage.Config -> Gfx.Kit
	kit = |raw| {
		c = Stage.fit(raw, raw.caps)
		casters = Stage.fit_of(c, Casters, Replace)
		main = Stage.fit_of(c, Opaque, Replace)
		view_shape = {
			contract: 1,
			source: layout_source,
			vertex: "vertex",
			fragment: "",
			buffers: [],
			groups: [view_slots, [], record_slots],
			topology: Triangles,
			cull: None,
			depth: casters.depth,
			color_targets: [],
		}
		frame = { size: c.frame_bytes, usage: [Uniform, Storage, Vertex, Index, CopyDst], data: [] }
		view_entry = BufPart(0, 0, view_size)
		base = {
			..Gfx.no_kit,
			shapes: [view_shape],
			buffers: [frame],
			groups: [{ shape: 0, group: 0, entries: [view_entry] }, { shape: 0, group: 2, entries: [Buf(0)] }],
		}
		made = if c.picture == Flat {
			base
		} else {
			picture = |scale, format, samples, usage| {
				size = match c.target {
					Surface => Follow(scale)
					Image(i) => Fixed({ width: scaled(i.width, scale), height: scaled(i.height, scale) })
				}
				{ size, layers: 0, mips: 1, samples, format, usage, data: [] }
			}
			scale = main_scale(c)
			# With no shadows, group 0 still needs a depth texture.
			(wide, high) = match c.shadows {
				Cascades(s) => (s.count * s.size, s.size)
				Ground(s) => (s.count * s.size, s.size)
				NoShadows => (1, 1)
			}
			atlas = { size: Fixed({ width: wide, height: high }), layers: 0, mips: 1, samples: 1, format: Depth32, usage: [Target, Sampled], data: [] }
			depth = picture(scale, Depth32, c.samples, [Target, Transient])
			format = texture_format(c)
			many = if (c.samples > 1) [picture(scale, format, c.samples, [Target, Transient])] else []
			lit = {
				..base,
				shapes: base.shapes.append({ ..view_shape, depth: main.depth, samples: 1, groups: [lit_slots_of(c), [], record_slots] }),
				samplers: [
					{ filter: Linear, wrap: Clamp, compare: LessEqual, anisotropy: 1 },
					{ filter: Linear, wrap: Clamp, compare: NoCompare, anisotropy: 1 },
				],
				groups: base.groups.append({ shape: 1, group: 0, entries: [view_entry, BufPart(0, 0, Lit.size), Tex(0), Samp(0), Buf(0)] }),
			}
			match c.picture {
				Hdr(h) => {
					late = Stage.fit_of(c, Over, Replace)
					display = {
						..view_shape,
						source: late.prelude |> Str.concat(display_source) |> Str.concat(if (scale > 1) shown_fine else shown_one),
						fragment: if (h.bloom) "fragment_bloom" else "fragment",
						groups: [view_slots, if (h.bloom) picture_slots.append({ binding: 2, stages: FragmentStage, kind: Texture2d }) else picture_slots],
						depth: NoDepth,
						color_targets: late.color_targets,
					}
					plain = {
						..lit,
						shapes: lit.shapes.append(display),
						textures: [atlas, depth, picture(scale, format, 1, [Target, Sampled])].concat(many),
						groups: lit.groups.append({ shape: 2, group: 1, entries: [Tex(2), Samp(1)] }),
					}
					if h.bloom {
						# The textures of the 4 levels, which are 1/2, 1/4, 1/8 and 1/16 of the main picture, or of the target if
						# that is smaller.
						level = |i| plain.textures.len() + i
						{
							..plain,
							shapes: plain.shapes.concat([bloom_shape(display, c, "first", Replace), bloom_shape(display, c, "smaller", Replace), bloom_shape(display, c, "larger", Add)]),
							textures: plain.textures.concat([0.5, 0.25, 0.125, 0.0625].map(|part| picture(scale.min(1) * part, format, 1, [Target, Sampled]))),
							groups: lit.groups.concat([{ shape: 2, group: 1, entries: [Tex(2), Samp(1), Tex(level(0))] }].concat([2, level(0), level(1), level(2), level(3)].map(bloom_group))),
						}
					} else {
						plain
					}
				}
				_ => { ..lit, textures: [atlas, depth].concat(many) }
			}
		}
		# The texture of the veil stays the last one.
		shining = match c.shine {
			Shine(part) => (part.kit)(made)
			NoShine => made
		}
		match c.veil {
			Veil(part) => (part.kit)(shining, part.cells)
			NoVeil => shining
		}
	}

	## The parts for `install`, from the handle of the target (a surface, or the texture of
	## `Image`) and the objects that the adapter made of `kit`.
	parts : Stage.Config, U64, Gfx.Made -> Stage.Parts
	parts = |raw, target, made| {
		c = Stage.fit(raw, raw.caps)
		at = |list, i| list.get(i) ?? 0
		is_hdr = c.picture != Flat and c.picture != Direct
		has_bloom = match c.picture {
			Hdr(h) => h.bloom
			_ => Bool.False
		}
		first_level = if (c.samples == 1) 3 else 4
		# A bloom pass from the picture of group `from` into level `to`. Group 4 has the main
		# picture, and group 5 + i has level i.
		step = |pipeline, from, to| { target: at(made.textures, first_level + to), pipeline: at(made.pipelines, pipeline), group: at(made.groups, from) }
		{
			target,
			atlas: at(made.textures, 0),
			depth: at(made.textures, 1),
			resolved: if (is_hdr) at(made.textures, 2) else 0,
			colour: if (c.samples == 1) 0 else at(made.textures, if (is_hdr) 3 else 2),
			frame: at(made.buffers, 0),
			view_group: at(made.groups, 0),
			records: at(made.groups, 1),
			lit_group: at(made.groups, 2),
			veil: match c.veil {
				Veil(part) => (part.texture)(made.textures)
				NoVeil => 0
			},
			map: match c.shine {
				Shine(part) => {
					after = match c.veil {
						Veil(_) => 1
						NoVeil => 0
					}
					(part.map)(made, after)
				}
				NoShine => no_map
			},
			display: { pipeline: if (is_hdr) at(made.pipelines, 2) else 0, group: at(made.groups, 3) },
			bloom: if (has_bloom) [step(3, 4, 0), step(4, 5, 1), step(4, 6, 2), step(4, 7, 3), step(5, 8, 2), step(5, 7, 1), step(5, 6, 0)] else [],
		}
	}

	## Parts with no objects. `install` with them gives a stage that writes its whole list, for
	## tests with no GPU.
	no_parts : Stage.Parts
	no_parts = { target: 0, colour: 0, depth: 0, resolved: 0, atlas: 0, frame: 0, view_group: 0, lit_group: 0, veil: 0, map: no_map, records: 0, display: { pipeline: 0, group: 0 }, bloom: [] }

	## A stage with no GPU objects yet. Call it at run time, because it reserves its memory.
	new : Stage.Config -> Stage
	new = |raw| {
		cfg = Stage.fit(raw, raw.caps)
		kept = kept_of(cfg)
		{
			now: {
				base: Box.box({ cfg: kept, parts: Stage.no_parts }),
				ready: Bool.False,
				live: Bool.False,
				sun: no_sun,
				sky: no_sky,
				view: flat_view(Vec3.zero, { width: 1, height: 1, scale: 1 }, 1),
				dropped: 0,
				posed: { matrices: 0, unposed: 0 },
				shown: 0,
			},
			out: List.with_capacity(cfg.frame_bytes + 262144),
			# Room for the cells of the veil, which `veil` writes there.
			side: List.with_capacity(65536 + kept.veil.width.to_u64() * kept.veil.height.to_u64()),
			draws: List.with_capacity(65536),
			keys: List.with_capacity(1024),
			spans: List.with_capacity(1024),
			lamps: Lamps.new({}),
		}
	}

	## The GPU objects are made: the next frame draws. Call it again after they are made anew.
	install : Stage, Stage.Parts -> Stage
	install = |s, made| {
		{ now, out, side, draws, keys, spans, lamps } = s
		{ now: { ..now, base: Box.box({ cfg: Box.unbox(now.base).cfg, parts: made }), ready: Bool.True, shown: 0 }, out, side, draws, keys, spans, lamps }
	}

	## The parts of the last `install`, for GPU objects that are made after the load, such as
	## those of `particles`. `no_parts` before it.
	installed : Stage -> Stage.Parts
	installed = |s| Box.unbox(s.now.base).parts

	## Start a turn, also one that draws nothing. The lights of the last frame are gone.
	turn : Stage -> Stage
	turn = |s| {
		{ now, out, side, draws, keys, spans, lamps } = s
		{
			now: { ..now, live: Bool.False, sun: no_sun, sky: no_sky, dropped: 0, posed: { matrices: 0, unposed: 0 } },
			# The contract word of the command list.
			out: out.clear() |> Put.u32(1),
			side: side.clear(),
			draws: draws.clear(),
			keys: keys.clear(),
			spans: spans.clear(),
			lamps: lamps.clear(),
		}
	}

	## Start the picture of a turn. A second `begin` in one turn does nothing.
	begin : Stage, Stage.Eye, Stage.Size -> Stage
	begin = |s, eye, size| {
		{ now, out, side, draws, keys, spans, lamps } = s
		if now.live {
			{ now, out, side, draws, keys, spans, lamps }
		} else {
			view = view_of(eye, size, Box.unbox(now.base).cfg)
			next = { ..now, view, live: now.ready }
			head = if now.ready {
				write_head(out, Box.unbox(now.base).parts.frame, 0)
					|> put_view(view, size, 0, 0, Box.unbox(now.base).cfg.veil)
					|> put_view(flat_view(Vec3.zero, size, size.scale), size, -1, 1, no_cover)
			} else {
				out
			}
			{ now: next, out: head, side, draws, keys, spans, lamps }
		}
	}

	## The most lamps of a picture. The stage drops and counts those after them.
	most_lamps : U64
	most_lamps = Lamps.max

	## Set the sun or the ambient light of the frame, or add a lamp. Call it after `begin`.
	## A lamp that lights nothing in the picture is left out. The picture shows 256 lamps. More
	## are dropped and counted, so add the important ones first. `Flat` has no light.
	light : Stage, Stage.Light -> Stage
	light = |s, l| {
		{ now, out, side, draws, keys, spans, lamps } = s
		match l {
			Sun(sun) => { now: { ..now, sun }, out, side, draws, keys, spans, lamps }
			Ambient(colours) => { now: { ..now, sky: colours }, out, side, draws, keys, spans, lamps }
			Point(p) => {
				lamp = { at: p.at, range: p.range, colour: p.colour, toward: Vec3.zero, outer: -2, inner: -1 }
				(next, more) = add_lamp(now, out.len(), lamps, lamp, { at: p.at, radius: p.range })
				{ now: next, out, side, draws, keys, spans, lamps: more }
			}
			Spot(p) => {
				toward = Vec3.normalize(p.toward)
				lamp = { at: p.at, range: p.range, colour: p.colour, toward, outer: Math.cos(p.outer), inner: Math.cos(p.inner) }
				(next, more) = add_lamp(now, out.len(), lamps, lamp, Lamps.around({ at: p.at, range: p.range, toward, outer: p.outer }))
				{ now: next, out, side, draws, keys, spans, lamps: more }
			}
		}
	}

	## The camera of the frame.
	eye_of : Stage -> Stage.View
	eye_of = |s| s.now.view

	## For the package `draw` only.
	posed : Stage -> Stage.Posed
	posed = |s| s.now.posed

	## For the package `draw` only.
	with_posed : Stage, Stage.Posed -> Stage
	with_posed = |s, taken| {
		{ now, out, side, draws, keys, spans, lamps } = s
		{ now: { ..now, posed: taken }, out, side, draws, keys, spans, lamps }
	}

	## Whether a sphere can be in the picture.
	sees : Stage.View, Vec3.Vec3, F32 -> Bool
	sees = |v, at, radius| {
		d = Vec3.sub(at, v.eye)
		x = Vec3.dot(d, v.right).abs()
		y = Vec3.dot(d, v.up).abs()
		if v.deep {
			z = Vec3.dot(d, v.forward)
			z + radius > v.near and z - radius < v.far and x <= z * v.tan_x + radius * v.sec_x and y <= z * v.tan_y + radius * v.sec_y
		} else {
			x <= v.tan_x + radius and y <= v.tan_y + radius
		}
	}

	## The bytes that the rooms of this frame can still take, 0 outside of a picture.
	left : Stage -> U64
	left = |s| if (s.now.live) room_end(Box.unbox(s.now.base).cfg, s.lamps.count()).minus_saturated(s.out.len() - head_bytes) else 0

	## Append the bytes that `f` writes to the frame buffer, at a multiple of `align`. If they do
	## not fit, the whole room is dropped and counted in `stats`.
	room : Stage, U64, (Stage.Bytes -> Stage.Bytes) -> (Stage, Stage.Room)
	room = |s, align, f| {
		{ now, out, side, draws, keys, spans, lamps } = s
		if now.live {
			before = out.len()
			start = pad(out, align)
			offset = start.len() - head_bytes
			done = f(RoomBytes.on(start)).done()
			bytes = done.len() - head_bytes - offset
			if offset + bytes <= room_end(Box.unbox(now.base).cfg, lamps.count()) {
				({ now, out: done, side, draws, keys, spans, lamps }, { buffer: Box.unbox(now.base).parts.frame, offset, bytes })
			} else {
				kept = done.drop_last(done.len() - before)
				({ now: { ..now, dropped: now.dropped + 1 }, out: kept, side, draws, keys, spans, lamps }, no_room)
			}
		} else {
			({ now, out, side, draws, keys, spans, lamps }, no_room)
		}
	}

	## Write another buffer of the app before all passes, also on a turn that draws nothing. The
	## offset is a multiple of 4. The bytes are filled up to a whole word with zeros.
	write : Stage, { buffer : U64, offset : U64 }, (Stage.Bytes -> Stage.Bytes) -> Stage
	write = |s, to, f| {
		{ now, out, side, draws, keys, spans, lamps } = s
		at = side.len()
		done = f(RoomBytes.on(write_head(side, to.buffer, to.offset))).done()
		{ now, out, side: end_write(done, at), draws, keys, spans, lamps }
	}

	## Write a rectangle of level 0 of a texture of the app before all passes, also on a turn that
	## draws nothing: `bytes` are its rows, `bytes_per_row` apart. The texture needs the usage
	## `CopyDst`.
	write_texture : Stage, { texture : U64, x : U32, y : U32, width : U32, height : U32, bytes_per_row : U32 }, List(U8) -> Stage
	write_texture = |s, to, bytes| write_level(s, to, 0, bytes)

	## Set the light of each cell of `Config.veil`: a byte for each, rows of x one after the
	## other in z, 0 for dark and 255 for full light. The picture blends the cells that are
	## beside each other, and a place outside of them has the light of the nearest one. It stays
	## until the next `veil`. A list of another length, a stage with no veil and one before
	## `install` change nothing.
	veil : Stage, List(U8) -> Stage
	veil = |s, cells| {
		base = Box.unbox(s.now.base)
		{ width, height, .. } = base.cfg.veil
		if s.now.ready and width > 0 and cells.len() == width.to_u64() * height.to_u64() {
			Stage.write_texture(s, { texture: base.parts.veil, x: 0, y: 0, width, height, bytes_per_row: width }, cells)
		} else {
			s
		}
	}

	## Show the light of a map (`Library.data` of a `.hdr` file of a pack) with `Config.shine` as
	## `Stage.sky_map`. Call it in each turn: it writes the map only when it is another one than the
	## last one. A list of another length, a stage without `sky_map` and one before `install` change
	## nothing.
	sky : Stage, List(U8) -> Stage
	sky = |s, map| {
		to = Box.unbox(s.now.base).parts.map
		if s.now.ready and to.texture != 0 and map.len() == map_bytes {
			matte = map.take_first(numbers_bytes)
			shown = mark_of(matte)
			if shown == s.now.shown {
				s
			} else {
				with = Stage.write(s, { buffer: to.numbers, offset: 0 }, |b| b.list(matte))
				{ now, out, side, draws, keys, spans, lamps } = write_levels(with, to.texture, map, numbers_bytes, 0)
				{ now: { ..now, shown }, out, side, draws, keys, spans, lamps }
			}
		} else {
			s
		}
	}

	## The records of an `Encoder` of roc-boink, as the bytes of its whole list. They run before
	## all passes, in the order of the calls of `write` and `records`.
	records : Stage, List(U8) -> Stage
	records = |s, list| {
		{ now, out, side, draws, keys, spans, lamps } = s
		# `concat` onto an empty list shares the list of the app, and `side` would lose its room.
		more = match U32.from_le_bytes(list, 4) {
			Ok(first) => Put.u32(side, first).concat(list.drop_first(8))
			Err(_) => side
		}
		{ now, out, side: more, draws, keys, spans, lamps }
	}

	## Add draws to a phase. `f` sets the pipeline, the groups 1 to 3 and the buffers that its
	## draws use, because the state of the draws before it is not known.
	draw : Stage, Stage.Phase, (Stage.Draws -> Stage.Draws) -> Stage
	draw = |s, phase, f| {
		{ now, out, side, draws, keys, spans, lamps } = s
		i = keys.len()
		if !now.live {
			{ now, out, side, draws, keys, spans, lamps }
		} else if i >= max_items {
			{ now: { ..now, dropped: now.dropped + 1 }, out, side, draws, keys, spans, lamps }
		} else {
			at = draws.len()
			done = f(PhaseDraws.on(draws)).done()
			span = at.shl_wrap(32).bitwise_or(done.len() - at)
			{ now, out, side, draws: done, keys: keys.append(key_of(phase, i)), spans: spans.append(span), lamps }
		}
	}

	## Draw `instances` of 6 vertices into a texture of the app before all passes, over what it
	## has: for a picture that changes rarely. The pipeline has no depth and reads `group` as its
	## group 0. Writes of this turn that come before this call are there for it.
	draw_into : Stage, { target : U64, pipeline : U64, group : U64, instances : U32 } -> Stage
	draw_into = |{ now, out, side, draws, keys, spans, lamps }, to| {
		passed = Record.pass(side, { colour: to.target, resolve: 0, flags: keep_colour, clear: { r: 0, g: 0, b: 0, a: 0 }, depth: 0, clear_depth: 0 })
			|> Record.pipeline(to.pipeline)
			|> Record.group(0, to.group)
			|> Record.draw({ vertices: 6, instances: to.instances, first_vertex: 0, first_instance: 0 })
			|> Put.u32(end_pass)
		{ now, out, side: passed, draws, keys, spans, lamps }
	}

	## End the turn: `commands` has the whole list.
	finish : Stage -> Stage
	finish = |s| {
		{ now, out, side, draws, keys, spans, lamps } = s
		if now.live {
			sorted = in_order(keys)
			ready = lamps.placed()
			{ now, out: assemble(now, out, side, draws, sorted, spans, ready), side, draws, keys: sorted, spans, lamps: ready }
		} else {
			{ now, out: out.concat(side), side, draws, keys, spans, lamps }
		}
	}

	## The command list of the turn, for the frame loop of roc-boink.
	commands : Stage -> List(U8)
	commands = |s| s.out

	## The items of `draw`, the bytes of the command list, and the rooms, items and lamps that
	## were dropped in this turn.
	stats : Stage -> { items : U32, bytes : U32, dropped : U32 }
	stats = |s| { items: s.keys.len().to_u32_wrap(), bytes: s.out.len().to_u32_wrap(), dropped: s.now.dropped }

	## The writer of a room or of a buffer write.
	Bytes : RoomBytes

	## The draws of one item.
	Draws : PhaseDraws
}

# ---- Layouts

view_size : U64
view_size = 256

write_level : Stage, { texture : U64, x : U32, y : U32, width : U32, height : U32, bytes_per_row : U32 }, U32, List(U8) -> Stage
write_level = |s, to, level, bytes| {
	{ now, out, side, draws, keys, spans, lamps } = s
	count = bytes.len()
	# `WriteTexture` in the long form of a record: its length counts the two words of the head.
	head = side
		|> Put.u32(0x0202)
		|> Put.u32((11 + (count + 3) // 4).to_u32_wrap())
		|> Put.id(to.texture)
		|> Put.u32(to.x)
		|> Put.u32(to.y)
		|> Put.u32(to.width)
		|> Put.u32(to.height)
		|> Put.u32(to.bytes_per_row)
		|> Put.u32(count.to_u32_wrap())
		|> Put.u32(level)
		|> Put.u32(0)
	{ now, out, side: Put.zeros(head.concat(bytes), (4 - count % 4) % 4), draws, keys, spans, lamps }
}

view_slots : List(Gfx.Slot)
view_slots = [{ binding: 0, stages: BothStages, kind: Uniform({ size: 256, dynamic: Bool.True }) }]

lit_slots : List(Gfx.Slot)
lit_slots = view_slots.concat([
	{ binding: 1, stages: FragmentStage, kind: Uniform({ size: Lit.size.to_u32_wrap(), dynamic: Bool.True }) },
	{ binding: 2, stages: FragmentStage, kind: TextureDepth },
	{ binding: 3, stages: FragmentStage, kind: CompareSampler },
	{ binding: 4, stages: FragmentStage, kind: Storage({ stride: 16 }) },
])

lit_slots_of : Stage.Config -> List(Gfx.Slot)
lit_slots_of = |c| {
	shining = match c.shine {
		Shine(part) => (part.slots)(lit_slots)
		NoShine => lit_slots
	}
	match c.veil {
		Veil(part) => (part.slots)(shining)
		NoVeil => shining
	}
}

map_slots : List(Gfx.Slot) -> List(Gfx.Slot)
map_slots = |lit| lit.concat([
	{ binding: 8, stages: FragmentStage, kind: Texture2d },
	{ binding: 9, stages: FragmentStage, kind: Sampler },
	{ binding: 10, stages: FragmentStage, kind: Uniform({ size: numbers_bytes.to_u32_wrap(), dynamic: Bool.False }) },
])

# A map of packages/gltf/Sky.roc: the numbers of the matte light, and 4 levels from `map_side` texels
# a side, 8 bytes each.
numbers_bytes : U64
numbers_bytes = 144

map_side : U64
map_side = 128

map_bytes : U64
map_bytes = numbers_bytes + 8 * 340 * (map_side // 16) * (map_side // 16)

no_map : Stage.Map
no_map = { texture: 0, numbers: 0 }

with_sky_map : Gfx.Kit -> Gfx.Kit
with_sky_map = |kit| {
	side = map_side.to_u32_wrap()
	texture = { size: Fixed({ width: side, height: side }), layers: 0, mips: 4, samples: 1, format: Rgba16Float, usage: [Sampled, CopyDst], data: [] }
	groups = match kit.groups.get(2) {
		Ok(lit) => kit.groups.set(2, { ..lit, entries: lit.entries.concat([Tex(kit.textures.len()), Samp(1), Buf(kit.buffers.len())]) }) ?? []
		Err(_) => kit.groups
	}
	{ ..kit, groups, textures: kit.textures.append(texture), buffers: kit.buffers.append({ size: numbers_bytes, usage: [Uniform, CopyDst], data: [] }) }
}

map_of : Gfx.Made, U64 -> Stage.Map
map_of = |made, after| {
	texture: made.textures.get(made.textures.len().minus_saturated(after + 1)) ?? 0,
	numbers: made.buffers.last() ?? 0,
}

# The levels of a map from byte `at` on.
write_levels : Stage, U64, List(U8), U64, U32 -> Stage
write_levels = |s, texture, map, at, level| {
	if level == 4 {
		s
	} else {
		side = map_side.shr_zf_wrap(level.to_u8_wrap()).to_u32_wrap()
		len = 8 * side.to_u64() * side.to_u64()
		more = write_level(s, { texture, x: 0, y: 0, width: side, height: side, bytes_per_row: 8 * side }, level, map.sublist({ start: at, len }))
		write_levels(more, texture, map, at + len, level + 1)
	}
}

# A number for the 9 colours of a map. Two maps with equal colours are the same map. 0 is no map.
mark_of : List(U8) -> U32
mark_of = |matte| matte.fold(1.U64, |h, b| (h * 16777619 + b.to_u64()) % 4294967291).to_u32_wrap().max(1)

veil_slots : List(Gfx.Slot) -> List(Gfx.Slot)
veil_slots = |lit| lit.concat([{ binding: 5, stages: FragmentStage, kind: Texture2d }, { binding: 6, stages: FragmentStage, kind: Sampler }])

# `side`: the most cells of a side, 0 for a picture that has no veil.
fit_veil : Stage.Veil, U32 -> Try(Stage.Veil, [NoCells])
fit_veil = |v, side| if (side > 0 and v.cell > 0 and v.width > 0 and v.height > 0) Ok({ ..v, width: v.width.min(side), height: v.height.min(side) }) else Err(NoCells)

kept_of : Stage.Config -> Stage.Kept
kept_of = |c| {
	veil = match c.veil {
		Veil(part) => (part.cover)(part.cells)
		NoVeil => no_cover
	}
	{ picture: c.picture, shadows: c.shadows, frame_bytes: c.frame_bytes, clear: c.clear, veil }
}

no_cover : Stage.Cover
no_cover = { x: 0, z: 0, per_width: 0, per_height: 0, width: 0, height: 0 }

# The kit of a lit picture, with the texture of the veil in its lit group.
with_veil : Gfx.Kit, Stage.Veil -> Gfx.Kit
with_veil = |kit, v| {
	texture = { size: Fixed({ width: v.width, height: v.height }), layers: 0, mips: 1, samples: 1, format: R8, usage: [Sampled, CopyDst], data: [] }
	groups = match kit.groups.get(2) {
		Ok(lit) => kit.groups.set(2, { ..lit, entries: lit.entries.concat([Tex(kit.textures.len()), Samp(1)]) }) ?? []
		Err(_) => kit.groups
	}
	{ ..kit, groups, textures: kit.textures.append(texture) }
}

record_slots : List(Gfx.Slot)
record_slots = [{ binding: 0, stages: VertexStage, kind: Storage({ stride: 16 }) }]

# The group 1 of the passes over the whole picture.
picture_slots : List(Gfx.Slot)
picture_slots = [{ binding: 0, stages: FragmentStage, kind: Texture2d }, { binding: 1, stages: FragmentStage, kind: Sampler }]

# The pipeline of a bloom pass, from that of the display pass.
bloom_shape : Gfx.Shape, Stage.Config, Str, Gfx.Blend -> Gfx.Shape
bloom_shape = |display, c, fragment, blend| { ..display, source: bloom_source, fragment, groups: [view_slots, picture_slots], color_targets: [{ format: main_format(c), blend }] }

# The group 1 of a bloom pass that reads a texture of the kit.
bloom_group : U64 -> Gfx.Group
bloom_group = |texture| { shape: 3, group: 1, entries: [Tex(texture), Samp(1)] }

prelude_of : Stage.Config, Str -> Str
prelude_of = |c, show| {
	curve = if (c.tone == Clamp) tone_clamp else tone_keep_hue
	near_surface = match c.veil {
		Veil(part) => (part.surface)({})
		NoVeil => surface_source
	}
	(lights, through_surface) = match c.through {
		Through(part) => ((part.lights)(light_source), (part.surface)(near_surface))
		NoThrough => (light_source, near_surface)
	}
	surface = match c.haze {
		Haze(part) => (part.surface)(part.air, through_surface)
		NoHaze => through_surface
	}
	sky = match c.shine {
		Shine(part) => (part.sky)({})
		NoShine => sky_source
	}
	view_source |> Str.concat(curve) |> Str.concat(lights) |> Str.concat(sky) |> Str.concat(surface) |> Str.concat(show)
}

# light.wgsl with through.wgsl around its `light_from`.
lights_through : Str -> Str
lights_through = |text| text.replace_each("fn light_from(", "fn light_front(").concat(through_source)

# The sun also shines on what looks away from it, when light comes through.
surface_through : Str -> Str
surface_through = |text| text
	.replace_each("if (dot(s.normal, lit.sun.xyz) > 0.0)", "if (dot(s.normal, lit.sun.xyz) > 0.0 || through.kind != 0u)")
	.replace_each("sun_shadow(s.at, s.normal)", "sun_through(s.at, s.normal)")

# model.wgsl sets `through` from the row of the material, and the change of the normal from the pixels.
model_through : Str -> Str
model_through = |text| text.replace_each("  return light_surface(surface) + glow;", "  through = Through(in.material >> 16u, weight_of(m.maps, m.tint, orm), linear_of(m.tint).rgb, m.reach, m.power, m.bend, curve_of(in.at, in.normal));\n  return light_surface(surface) + glow;")

# The text of surface.wgsl or veil.wgsl, with the haze around its `light_surface`.
hazy_surface : Stage.Haze, Str -> Str
hazy_surface = |h, near_surface| {
	numbers = "const haze_bits = vec3<u32>(${h.near.to_bits().to_str()}u, ${h.far.to_bits().to_str()}u, ${h.colour.to_str()}u);\n"
	near_surface.replace_each("fn light_surface(", "fn clear_light(").concat(numbers).concat(haze_source)
}

# The format of a pipeline target that is the target of the stage, and that of the main pass.
target_format : Stage.Config -> Gfx.Colour
target_format = |c|
	match c.target {
		Surface => Screen
		Image(_) => Rgba8
	}

main_format : Stage.Config -> Gfx.Colour
main_format = |c|
	match c.picture {
		Hdr(_) => if (c.caps.rg11b10) Rg11b10Float else Rgba16Float
		_ => target_format(c)
	}

# The same format for the textures of the main pass.
texture_format : Stage.Config -> Gfx.Format
texture_format = |c|
	match main_format(c) {
		Screen => Screen
		Rgba8 => Rgba8
		Rgba8Srgb => Rgba8Srgb
		Rgba16Float => Rgba16Float
		Rg11b10Float => Rg11b10Float
	}

main_scale : Stage.Config -> F32
main_scale = |c|
	match c.picture {
		Hdr(h) => h.scale
		_ => 1
	}

scaled : U32, F32 -> U32
scaled = |side, scale| (side.to_f32() * scale).to_u32_wrap().max(1)

# ---- The frame buffer

# The contract word and the header of the one write. Frame offset 0 comes after them.
head_bytes : U64
head_bytes = 28

# Where the rooms must end. After them come the lit block, the lamps and the view of each cascade. The
# lit block and the views start at multiples of 256.
room_end : Stage.Kept, U64 -> U64
room_end = |c, lamps|
	match c.picture {
		Flat => c.frame_bytes
		_ => c.frame_bytes.minus_saturated(2 * 256 + Lit.size + Lamps.size(lamps) + 4 * view_size)
	}

no_room : Stage.Room
no_room = { buffer: 0, offset: 0, bytes: 0 }

no_sun : Lit.Sun
no_sun = { toward: { x: 0, y: 1, z: 0 }, colour: Vec3.zero, casts: Bool.False }

no_sky : Lit.Sky
no_sky = { up: Vec3.zero, down: Vec3.zero }

# Zeros until the frame offset is a multiple of `align`.
pad : List(U8), U64 -> List(U8)
pad = |b, align| {
	past = (b.len() - head_bytes) % align.max(1)
	if (past == 0) b else Put.zeros(b, align - past)
}

# `WriteBuffer` (0x0201) with the long header, whose length `end_write` sets.
write_head : List(U8), U64, U64 -> List(U8)
write_head = |b, buffer, offset| b |> Put.u32(0x0201) |> Put.u32(0) |> Put.id(buffer) |> Put.u64(offset) |> Put.u32(0)

# Close the write whose header is at byte `at`. A write of no bytes goes away.
end_write : List(U8), U64 -> List(U8)
end_write = |b, at| {
	bytes = b.len() - at - 24
	if bytes == 0 {
		b.drop_last(24)
	} else {
		count = (bytes + 3) // 4 * 4
		Put.zeros(b, count - bytes) |> Put.patch(at + 4, (6 + count // 4).to_u32_wrap()) |> Put.patch(at + 20, count.to_u32_wrap())
	}
}

view_of : Stage.Eye, Stage.Size, Stage.Kept -> Stage.View
view_of = |eye, size, cfg| {
	wide = size.width.max(1).to_f32()
	high = size.height.max(1).to_f32()
	match eye {
		Deep(c) => {
			{ c0, c1, c2, .. } = Camera.view(c)
			tan_y = Math.sin(c.fovy * 0.5) / Math.cos(c.fovy * 0.5)
			tan_x = tan_y * wide / high
			view = {
				eye: c.eye,
				right: { x: c0.x, y: c1.x, z: c2.x },
				up: { x: c0.y, y: c1.y, z: c2.y },
				forward: { x: -c0.z, y: -c1.z, z: -c2.z },
				tan_x,
				tan_y,
				sec_x: Math.sqrt(1 + tan_x * tan_x),
				sec_y: Math.sqrt(1 + tan_y * tan_y),
				near: c.near,
				far: c.far,
				pixels: high * 0.5 / tan_y,
				shadow_at: c.eye,
				shadow_far: 0,
				deep: Bool.True,
			}
			match cfg.shadows {
				NoShadows => view
				Cascades(s) => { ..view, shadow_far: s.far }
				Ground(_) => {
					ball = Lit.reach(cascades_of(cfg, view), cone_of(view))
					{ ..view, shadow_at: Vec3.add(c.eye, Vec3.scale(view.forward, ball.distance)), shadow_far: ball.radius }
				}
			}
		}
		Plane(p) => flat_view({ x: p.x, y: p.y, z: 0 }, size, p.zoom * size.scale)
		Field(f) => flat_view({ x: f.width * 0.5, y: f.height * 0.5, z: 0 }, size, (wide / f.width).min(high / f.height))
	}
}

cone_of : Stage.View -> Lit.Cone
cone_of = |view| { eye: view.eye, forward: view.forward, tan_x: view.tan_x, tan_y: view.tan_y }

# The cascades of a frame.
cascades_of : Stage.Kept, Stage.View -> Lit.Cascades
cascades_of = |cfg, view|
	match cfg.shadows {
		NoShadows => { count: 0, size: 1, near: 0, land: 0, far: 0 }
		Cascades({ count, size, far }) => { count, size, near: 0, land: far, far }
		Ground({ count, size, far, low, high }) => {
			# What the steepest and the flattest edge of the picture fall in a unit along the view.
			spread = view.tan_y * view.up.y.abs() + view.tan_x * view.right.y.abs()
			steep = spread - view.forward.y
			flat = 0 - spread - view.forward.y
			land = if (flat > 0 and view.eye.y > low) ((view.eye.y - low) / flat).min(far) else far
			near = if (steep > 0 and view.eye.y > high) ((view.eye.y - high) / steep).min(0.9 * land) else 0
			# The end of the last cascade fades, and no land in the picture is there.
			{ count, size, near, land, far: (1.12 * land).min(far) }
		}
	}

flat_view : Vec3.Vec3, Stage.Size, F32 -> Stage.View
flat_view = |eye, size, pixels| {
	eye,
	right: { x: 1, y: 0, z: 0 },
	up: { x: 0, y: -1, z: 0 },
	forward: { x: 0, y: 0, z: 1 },
	tan_x: size.width.max(1).to_f32() * 0.5 / pixels,
	tan_y: size.height.max(1).to_f32() * 0.5 / pixels,
	sec_x: 1,
	sec_y: 1,
	near: 0,
	far: 0,
	pixels,
	shadow_at: eye,
	shadow_far: 0,
	deep: Bool.False,
}

# The structure `View` of view.wgsl. The eye of a flat view lands on the clip position (`x`, `y`).
put_view : List(U8), Stage.View, Stage.Size, F32, F32, Stage.Cover -> List(U8)
put_view = |b, v, size, x, y, veil| {
	sx = 1 / v.tan_x
	sy = 1 / v.tan_y
	matrix = if v.deep {
		b
			|> Put.vec4(v.right.x * sx, v.up.x * sy, 0, v.forward.x)
			|> Put.vec4(v.right.y * sx, v.up.y * sy, 0, v.forward.y)
			|> Put.vec4(v.right.z * sx, v.up.z * sy, 0, v.forward.z)
			|> Put.vec4(0, 0, v.near, 0)
	} else {
		b
			|> Put.vec4(sx, 0, 0, 0)
			|> Put.vec4(0, -sy, 0, 0)
			|> Put.vec4(0, 0, 0, 0)
			|> Put.vec4(x, y, 0.5, 1)
	}
	put_facts(matrix, v, size, veil)
}

# The part of `View` after the matrix.
put_facts : List(U8), Stage.View, Stage.Size, Stage.Cover -> List(U8)
put_facts = |b, v, size, veil| {
	facts = b
		|> Put.vec3(v.eye, 0)
		|> Put.vec4(size.width.max(1).to_f32(), size.height.max(1).to_f32(), size.scale, v.pixels)
		|> Put.vec3(v.right, v.near)
		|> Put.vec3(v.up, v.far)
		|> Put.vec3(v.forward, if (v.deep) 1 else 0)
	# `free` of view.wgsl. veil.wgsl reads its first four numbers.
	Put.zeros(facts |> Put.vec4(veil.x, veil.z, veil.per_width, veil.per_height), 96)
}

# Add a lamp whose light is inside `ball`, if the picture shows it. Its `at` is in the world. `written`:
# the bytes of the command list up to the end of the rooms.
add_lamp : Stage.Now, U64, Lamps, Lamps.Lamp, { at : Vec3.Vec3, radius : F32 } -> (Stage.Now, Lamps)
add_lamp = |now, written, lamps, lamp, ball| {
	{ view, .. } = now
	if !now.live or Box.unbox(now.base).cfg.picture == Flat or !(lamp.range > 0) or !Stage.sees(view, ball.at, ball.radius) {
		(now, lamps)
	} else if lamps.count() >= Lamps.max or written > head_bytes + room_end(Box.unbox(now.base).cfg, lamps.count() + 1) {
		({ ..now, dropped: now.dropped + 1 }, lamps)
	} else {
		d = Vec3.sub(ball.at, view.eye)
		seen_at = { x: Vec3.dot(d, view.right), y: -Vec3.dot(d, view.up), z: Vec3.dot(d, view.forward), radius: ball.radius }
		(now, lamps.add({ ..lamp, at: Vec3.sub(lamp.at, view.eye) }, seen_at, { tan_x: view.tan_x, tan_y: view.tan_y, deep: view.deep }))
	}
}

# ---- The order of the draws

# A key has the number of its item in 16 bits.
max_items : U64
max_items = 65536

# The phase, then the inverted distance, then the number of the item. A key is unique.
key_of : Stage.Phase, U64 -> U64
key_of = |phase, i| {
	(rank, nearness) = match phase {
		Casters => (0.U64, 0.U64)
		Opaque => (1, 0)
		Ground => (1, 1)
		Sky => (2, 0)
		# The bits of positive floats have the order of the floats. `max` gives 0 for NaN.
		Blend(distance) => (3, 0x7F80_0000 - (if (distance > 0) distance.to_bits() else 0).to_u64())
		Debug => (4, 0)
		Over => (5, 0)
		Screen => (6, 0)
	}
	rank.shl_wrap(56).bitwise_or(nearness.shl_wrap(16)).bitwise_or(i)
}

# The keys in rising order, in place: a heap sort, unless they are in order.
in_order : List(U64) -> List(U64)
in_order = |keys| {
	n = keys.len()
	if (is_rising(keys, 1)) keys else unheap(heap(keys, n // 2, n), n)
}

is_rising : List(U64), U64 -> Bool
is_rising = |keys, i| if (i >= keys.len()) Bool.True else if (key_at(keys, i - 1) > key_at(keys, i)) Bool.False else is_rising(keys, i + 1)

key_at : List(U64), U64 -> U64
key_at = |keys, i| keys.get(i) ?? 0

set_key : List(U64), U64, U64 -> List(U64)
set_key = |keys, i, key| keys.set(i, key) ?? crash "stage: a key is outside the list"

heap : List(U64), U64, U64 -> List(U64)
heap = |keys, i, n| if (i == 0) keys else heap(sink(keys, i - 1, n), i - 1, n)

unheap : List(U64), U64 -> List(U64)
unheap = |keys, n|
	if n < 2 {
		keys
	} else {
		first = key_at(keys, 0)
		last = key_at(keys, n - 1)
		unheap(sink(keys |> set_key(0, last) |> set_key(n - 1, first), 0, n - 1), n - 1)
	}

# Move the key at `i` down until no child in the first `n` keys is larger.
sink : List(U64), U64, U64 -> List(U64)
sink = |keys, i, n| {
	left = 2 * i + 1
	if left >= n {
		keys
	} else {
		child = if (left + 1 < n and key_at(keys, left + 1) > key_at(keys, left)) left + 1 else left
		mine = key_at(keys, i)
		theirs = key_at(keys, child)
		if (mine >= theirs) keys else sink(keys |> set_key(i, theirs) |> set_key(child, mine), child, n)
	}
}

# ---- The command list

# Flags of `BeginPass`: draw over the colour that is there, do not store the colour, do not store
# the depth.
keep_colour : U32
keep_colour = 1

drop_colour : U32
drop_colour = 4

drop_depth : U32
drop_depth = 8

# The passes of the bloom that halve the picture.
bloom_levels : U64
bloom_levels = 4

end_pass : U32
end_pass = 0x0001_0102

# The list of a turn that draws: the frame buffer, the side records, the shadows, the main
# pass, bloom, the display pass.
assemble : Stage.Now, List(U8), List(U8), List(U8), List(U64), List(U64), Lamps -> List(U8)
assemble = |now, out, side, draws, keys, spans, lamps| {
	{ sun, view, .. } = now
	{ cfg, parts } = Box.unbox(now.base)
	is_flat = cfg.picture == Flat
	all_cascades = cascades_of(cfg, view)
	cascades = { ..all_cascades, count: if (sun.casts and view.deep) all_cascades.count else 0 }
	cone = cone_of(view)
	lit_start = if (is_flat) out else pad(out, 256)
	lit_at = (lit_start.len() - head_bytes).to_u32_wrap()
	lamps_at = { count: lamps.count().to_u32_wrap(), at: (lit_at + Lit.size.to_u32_wrap()) // 16 }
	views_start = if (is_flat) lit_start else pad(Lit.block(lit_start, sun, now.sky, cascades, cone, lamps_at) |> Lamps.put(lamps), 256)
	views_at = (views_start.len() - head_bytes).to_u32_wrap()
	frame = put_cascades(views_start, 0, sun, cascades, cone, view)
	written = end_write(frame, 4).concat(side)

	shaded = if cascades.count > 0 {
		Record.pass(written, { colour: 0, resolve: 0, flags: 0, clear: cfg.clear, depth: parts.atlas, clear_depth: 1 })
			|> cast(0, cascades, views_at, parts.view_group, draws, keys, spans)
			|> Put.u32(end_pass)
	} else {
		written
	}

	phases = |b, first, last| put_phases(b, draws, keys, spans, 0, first, last)
	# The main pass draws into `into`, through the texture with many samples if there is one.
	main = |b, into, clear|
		if parts.colour == 0 {
			Record.pass(b, { colour: into, resolve: 0, flags: drop_depth, clear, depth: parts.depth, clear_depth: 0 })
		} else {
			Record.pass(b, { colour: parts.colour, resolve: into, flags: drop_colour + drop_depth, clear, depth: parts.depth, clear_depth: 0 })
		}

	match cfg.picture {
		Flat =>
			Record.pass(shaded, { colour: parts.target, resolve: 0, flags: 0, clear: cfg.clear, depth: 0, clear_depth: 0 })
				|> Record.view_group(parts.view_group, 0)
				|> phases(rank_opaque, rank_over)
				|> Record.view_group(parts.view_group, screen_view)
				|> phases(rank_screen, rank_screen)
				|> Put.u32(end_pass)

		Direct =>
			main(shaded, parts.target, cfg.clear)
				|> Record.lit_group(parts.lit_group, 0, lit_at)
				|> phases(rank_opaque, rank_over)
				|> Record.lit_group(parts.lit_group, screen_view, lit_at)
				|> phases(rank_screen, rank_screen)
				|> Put.u32(end_pass)

		Hdr(_) => {
			world = main(shaded, parts.resolved, linear(cfg.clear))
				|> Record.lit_group(parts.lit_group, 0, lit_at)
				|> phases(rank_opaque, rank_debug)
				|> Put.u32(end_pass)
			glow = put_steps(world, parts.bloom, 0, parts.view_group)
			put_step(glow, { target: parts.target, pipeline: parts.display.pipeline, group: parts.display.group }, 0, parts.view_group)
				|> phases(rank_over, rank_over)
				|> Record.view_group(parts.view_group, screen_view)
				|> phases(rank_screen, rank_screen)
				|> Put.u32(end_pass)
		}
	}
}

# The ranks of the phases in `key_of`.
rank_opaque : U64
rank_opaque = 1

rank_debug : U64
rank_debug = 4

rank_over : U64
rank_over = 5

rank_screen : U64
rank_screen = 6

# The offset of the view of `Screen` in the frame buffer.
screen_view : U32
screen_view = 256

# The view block of each cascade.
put_cascades : List(U8), U32, Lit.Sun, Lit.Cascades, Lit.Cone, Stage.View -> List(U8)
put_cascades = |b, i, sun, c, cone, view|
	if i >= c.count {
		b
	} else {
		size = { width: c.size, height: c.size, scale: 1 }
		Lit.matrix(b, i, sun, c, cone) |> put_facts(view, size, no_cover) |> put_cascades(i + 1, sun, c, cone, view)
	}

# The casters, once for each cascade, in viewports side by side.
cast : List(U8), U32, Lit.Cascades, U32, U64, List(U8), List(U64), List(U64) -> List(U8)
cast = |b, i, c, views_at, group, draws, keys, spans|
	if i >= c.count {
		b
	} else {
		side = c.size.to_f32()
		b
			|> Put.u32(0x0007_0109)
			|> Put.vec4(i.to_f32() * side, 0, side, side)
			|> Put.f32(0)
			|> Put.f32(1)
			|> Record.view_group(group, views_at + view_size.to_u32_wrap() * i)
			|> put_phases(draws, keys, spans, 0, 0, 0)
			|> cast(i + 1, c, views_at, group, draws, keys, spans)
	}

# The draws of the phases `first` to `last`, in the order of the keys from key `i` on.
put_phases : List(U8), List(U8), List(U64), List(U64), U64, U64, U64 -> List(U8)
put_phases = |b, draws, keys, spans, i, first, last|
	if i >= keys.len() {
		b
	} else {
		key = key_at(keys, i)
		rank = key.shr_zf_wrap(56)
		if rank > last {
			b
		} else if rank < first {
			put_phases(b, draws, keys, spans, i + 1, first, last)
		} else {
			span = key_at(spans, key.bitwise_and(0xFFFF))
			item = draws.sublist({ start: span.shr_zf_wrap(32), len: span.bitwise_and(0xFFFF_FFFF) })
			put_phases(b.concat(item), draws, keys, spans, i + 1, first, last)
		}
	}

# The passes of the bloom. After the ones that halve the picture, each adds to its target.
put_steps : List(U8), List(Stage.Step), U64, U64 -> List(U8)
put_steps = |b, steps, i, view_group|
	match steps.get(i) {
		Ok(step) => put_step(b, step, if (i < bloom_levels) 0 else keep_colour, view_group) |> Put.u32(end_pass) |> put_steps(steps, i + 1, view_group)
		Err(_) => b
	}

# A pass with its triangle, not ended yet.
put_step : List(U8), Stage.Step, U32, U64 -> List(U8)
put_step = |b, step, flags, view_group|
	Record.pass(b, { colour: step.target, resolve: 0, flags, clear: { r: 0, g: 0, b: 0, a: 1 }, depth: 0, clear_depth: 0 })
		|> Record.view_group(view_group, 0)
		|> Record.pipeline(step.pipeline)
		|> Record.group(1, step.group)
		|> Record.draw({ vertices: 3, instances: 1, first_vertex: 0, first_instance: 0 })

# An encoded colour in linear light, by a polynomial that is within 0.004 of the sRGB curve.
linear : { r : F32, g : F32, b : F32, a : F32 } -> { r : F32, g : F32, b : F32, a : F32 }
linear = |c| {
	one = |x| x * (x * (x * 0.305306 + 0.6821711) + 0.0125229)
	{ r: one(c.r), g: one(c.g), b: one(c.b), a: c.a }
}

# ---- Tests

# The words of a list of bytes.
words : List(U8) -> List(U32)
words = |b| {
	var $out = []
	var $at = 0.U64
	while $at < b.len() {
		$out = $out.append(U32.from_le_bytes(b, $at) ?? crash "a list that is not whole words")
		$at = $at + 4
	}
	$out
}

word_at : List(U8), U64 -> U32
word_at = |b, i| U32.from_le_bytes(b, 4 * i) ?? 0

# The records of a command list, each with its header. The contract word is checked.
decode : List(U8) -> List(List(U32))
decode = |b| {
	all = words(b)
	var $out = if (all.first() == Ok(1)) [] else crash "no contract word"
	var $at = 1.U64
	while $at < all.len() {
		header = all.get($at) ?? 0
		long = header < 65536
		n = if (long) all.get($at + 1) ?? 0 else header.shr_zf_wrap(16)
		record = all.sublist({ start: $at, len: n.to_u64() })
		$out = if (n == 0 or record.len() != n.to_u64()) crash "a record with a wrong length" else $out.append(record)
		$at = $at + n.to_u64()
	}
	$out
}

op_of : List(U32) -> U32
op_of = |record| (record.first() ?? 0).bitwise_and(0xFFFF)

ops : Stage -> List(U32)
ops = |s| decode(s.commands()).map(op_of)

# What a list draws: each pass as (colour, resolve, flags, depth), each group 0 with its
# offsets, each viewport by its x, each pipeline.
Seen : [Write(U32), Pass(U32, U32, U32, U32), End, View(U32, U32), LitView(U32, U32, U32), Left(F32), Pipeline(U32), Other(U32)]

seen : Stage -> List(Seen)
seen = |s| decode(s.commands()).keep_if(|r| !drawn(r)).map(
	|r| {
		at = |i| r.get(i) ?? 0
		match op_of(r) {
			0x0201 => Write(at(2))
			0x0101 => Pass(at(1), at(2), at(3), at(8))
			0x0102 => End
			0x0104 => if (at(3) == 2) LitView(at(2), at(4), at(5)) else View(at(2), at(4))
			0x0109 => Left(F32.from_bits(at(1)))
			0x0103 => Pipeline(at(1))
			op => Other(op)
		}
	},
)

# The draws, and the groups 1 to 3 that no test here looks at.
drawn : List(U32) -> Bool
drawn = |r| op_of(r) == 0x0107 or (op_of(r) == 0x0104 and (r.get(1) ?? 0) != 0)

fake_parts : Stage.Parts
fake_parts = { target: 1, colour: 2, depth: 3, resolved: 4, atlas: 5, frame: 6, view_group: 7, lit_group: 8, veil: 0, map: no_map, records: 9, display: { pipeline: 10, group: 11 }, bloom: [{ target: 12, pipeline: 13, group: 14 }, { target: 15, pipeline: 16, group: 17 }] }

camera : Camera.Camera
camera = Camera.look_at({ x: 0, y: 2, z: -10 }, { x: 0, y: 1, z: 0 })

hd : Stage.Size
hd = { width: 1600, height: 900, scale: 2 }

daylight : Stage.Light
daylight = Sun({ toward: { x: 0, y: 1, z: 0 }, colour: Vec3.one, casts: Bool.True })

opened : Stage.Config, Stage.Eye -> Stage
opened = |config, eye| Stage.new(config).install(fake_parts).turn().begin(eye, hd)

tri : Stage.Draws, U64 -> Stage.Draws
tri = |d, id| d.pipeline(id).draw({ vertices: 3, instances: 1, first_vertex: 0, first_instance: 0 })

# One item in each phase, called in the wrong order. The pipelines name the phases.
busy : Stage -> Stage
busy = |s|
	s
		.draw(Screen, |d| tri(d, 107))
		.draw(Over, |d| tri(d, 106))
		.draw(Debug, |d| tri(d, 105))
		.draw(Blend(5), |d| tri(d, 104))
		.draw(Blend(9), |d| tri(d, 103))
		.draw(Sky, |d| tri(d, 102))
		.draw(Ground, |d| tri(d, 108))
		.draw(Opaque, |d| tri(d, 101))
		.draw(Casters, |d| tri(d, 100))

wide_caps : Gfx.Caps
wide_caps = { ..Stage.flat.caps, rg11b10: Bool.True, texture_2d: 4096 }

# The whole order of a frame: the frame buffer, side writes and records, the cascades, the main
# pass, bloom, the display pass. The lit block is at 512 and the cascades are after it.
expect seen(busy(opened(Stage.solid, Deep(camera)).light(daylight)).write({ buffer: 50, offset: 0 }, |b| b.u32(1)).records([1, 0, 0, 0, 0x02, 0x04, 1, 0]).finish()) == [
	Write(6),
	Write(50),
	Other(0x0402),
	Pass(0, 0, 0, 5),
	Left(0),
	View(7, 1024),
	Pipeline(100),
	Left(2048),
	View(7, 1280),
	Pipeline(100),
	Left(4096),
	View(7, 1536),
	Pipeline(100),
	End,
	Pass(2, 4, 12, 3),
	LitView(8, 0, 512),
	Pipeline(101),
	Pipeline(108),
	Pipeline(102),
	Pipeline(103),
	Pipeline(104),
	Pipeline(105),
	End,
	Pass(12, 0, 0, 0),
	View(7, 0),
	Pipeline(13),
	End,
	Pass(15, 0, 0, 0),
	View(7, 0),
	Pipeline(16),
	End,
	Pass(1, 0, 0, 0),
	View(7, 0),
	Pipeline(10),
	Pipeline(106),
	View(7, 256),
	Pipeline(107),
	End,
]

expect seen(busy(opened(Stage.light_solid, Deep(camera)).light(daylight)).finish()) == [
	Write(6),
	Pass(0, 0, 0, 5),
	Left(0),
	View(7, 1024),
	Pipeline(100),
	Left(1024),
	View(7, 1280),
	Pipeline(100),
	End,
	Pass(2, 1, 12, 3),
	LitView(8, 0, 512),
	Pipeline(101),
	Pipeline(108),
	Pipeline(102),
	Pipeline(103),
	Pipeline(104),
	Pipeline(105),
	Pipeline(106),
	LitView(8, 256, 512),
	Pipeline(107),
	End,
]

# `Flat` has one pass, and it does not draw the casters.
expect seen(busy(opened(Stage.flat, Plane({ x: 0, y: 0, zoom: 1 })).light(daylight)).finish()) == [
	Write(6),
	Pass(1, 0, 0, 0),
	View(7, 0),
	Pipeline(101),
	Pipeline(108),
	Pipeline(102),
	Pipeline(103),
	Pipeline(104),
	Pipeline(105),
	Pipeline(106),
	View(7, 256),
	Pipeline(107),
	End,
]

# With one sample, the main pass draws straight into its target.
expect {
	s = Stage.new({ ..Stage.light_solid, samples: 1 }).install({ ..fake_parts, colour: 0 }).turn().begin(Deep(camera), hd).finish()
	seen(s) == [Write(6), Pass(1, 0, 8, 3), LitView(8, 0, 512), LitView(8, 256, 512), End]
}

# From above on a phone: one cascade and the main pass, and no pass for bloom or display.
expect ops(busy(opened(Stage.light_above, Deep(camera)).light(daylight)).finish()).count_if(|op| op == 0x0101) == 2

# No shadow pass without a sun that casts, and none for a flat view.
expect {
	passes = |s| ops(s.finish()).count_if(|op| op == 0x0101)
	dim = Sun({ toward: { x: 0, y: 1, z: 0 }, colour: Vec3.one, casts: Bool.False })
	passes(opened(Stage.light_solid, Deep(camera))) == 1
		and passes(opened(Stage.light_solid, Deep(camera)).light(dim)) == 1
		and passes(opened(Stage.light_solid, Field({ width: 10, height: 10 })).light(daylight)) == 1
		and passes(opened(Stage.light_solid, Deep(camera)).light(daylight)) == 2
}

# The sun of a frame does not stay for the next one.
expect ops(opened(Stage.light_solid, Deep(camera)).light(daylight).finish().turn().begin(Deep(camera), hd).finish()).count_if(|op| op == 0x0101) == 1

expect Stage.installed(Stage.new(Stage.solid)).records == 0 and Stage.installed(Stage.new(Stage.solid).install({ ..Stage.no_parts, records: 7 })).records == 7

# A turn with no `begin`, or before `install`, has the side records only.
expect {
	side = |s| seen(busy(s).write({ buffer: 50, offset: 8 }, |b| b.u32(1)).records([1, 0, 0, 0, 0x02, 0x04, 1, 0]).finish()) == [Write(50), Other(0x0402)]
	side(Stage.new(Stage.solid).turn().begin(Deep(camera), hd)) and side(Stage.new(Stage.solid).install(fake_parts).turn()) and side(opened(Stage.solid, Deep(camera)).finish().turn())
}

expect {
	(s, room) = Stage.new(Stage.flat).install(fake_parts).turn().room(16, |b| b.u32(1))
	room.bytes == 0 and s.left() == 0 and words(s.finish().commands()) == [1]
}

# A second `begin` in a turn does nothing.
expect {
	s = opened(Stage.flat, Plane({ x: 0, y: 0, zoom: 1 }))
	s.begin(Plane({ x: 9, y: 9, zoom: 1 }), hd).finish().commands() == s.finish().commands()
}

# Rooms: aligned offsets, a dropped room in the middle, and the bytes at their offsets.
expect {
	s0 = opened({ ..Stage.flat, frame_bytes: 8192 }, Field({ width: 800, height: 600 }))
	(s1, a) = s0.room(16, |b| b.two(1, 2).f32(1))
	(s2, b) = s1.room(256, |x| x.list(List.repeat(0, 9000)))
	(s3, c) = s2.room(48, |x| x.two(5, 6))
	list = s3.finish().commands()
	a == { buffer: 6, offset: 512, bytes: 12 }
		and b.bytes == 0
		and c == { buffer: 6, offset: 528, bytes: 8 }
		and s3.stats().dropped == 1
		and s3.left() == 8192 - 536
		and word_at(list, 7 + 128) == 1
		and word_at(list, 7 + 129) == 2
		and word_at(list, 7 + 132) == 5
		and word_at(list, 7 + 133) == 6
		# The byte count of the one write.
		and word_at(list, 6) == 536
		and s3.finish().turn().stats().dropped == 0
}

# A room can take exactly what is left, and not one byte more.
expect [Stage.flat, Stage.solid].fold(
	Bool.True,
	|ok, config| {
		s = opened({ ..config, frame_bytes: 8192 }, Deep(camera)).light(daylight)
		left = s.left()
		(full, all) = s.room(4, |b| b.list(List.repeat(0, left)))
		(_, more) = s.room(4, |b| b.list(List.repeat(0, left + 1)))
		# The parts of the stage after the rooms also fit into the buffer.
		ok and all.bytes == left and full.left() == 0 and more.bytes == 0 and word_at(full.finish().commands(), 6) <= 8192
	},
)

# Side writes: the offset, whole words, and no record for no bytes.
expect {
	s = Stage.new(Stage.flat).turn()
		.write({ buffer: 5, offset: 0x1_0000_0002 }, |b| b.list([1, 2, 3, 4, 5]))
		.write({ buffer: 6, offset: 0 }, |b| b)
		.write({ buffer: 7, offset: 4 }, |b| b.u32(9))
	words(s.finish().commands()) == [1, 0x0201, 8, 5, 2, 1, 8, 0x0403_0201, 5, 0x0201, 7, 7, 4, 0, 4, 9]
}

# A write of a texture: a record of the long form with the whole bytes, padded to a word.
expect {
	s = Stage.new(Stage.flat).turn().write_texture({ texture: 5, x: 1, y: 2, width: 3, height: 1, bytes_per_row: 12 }, [1, 2, 3, 4, 5])
	words(s.finish().commands()) == [1, 0x0202, 13, 5, 1, 2, 3, 1, 12, 5, 0, 0, 0x0403_0201, 5]
}

Mail :: List(U8).{
	append_to : Mail, U64, U32, List(U8) -> List(U8)
	append_to = |Mail.(m), at, count, into| into.concat(m.sublist({ start: at, len: count.to_u64() }))
}

expect {
	s = Stage.new(Stage.flat).turn().write({ buffer: 5, offset: 0 }, |b| b.mail(Mail.([1, 2, 3, 4, 5, 6]), 1, 4))
	words(s.finish().commands()) == [1, 0x0201, 7, 5, 0, 0, 4, 0x0504_0302]
}

# The words of each draw record, as in the tests of `core.Encoder`.
expect {
	s = opened(Stage.flat, Plane({ x: 0, y: 0, zoom: 1 })).draw(
		Opaque,
		|d|
			d
				.pipeline(13)
				.group(0, 99)
				.group(4, 99)
				.group(2, 14)
				.vertices(2, { buffer: 7, offset: 0x1_0000_0002 })
				.indices({ buffer: 7, offset: 4 }, Index16)
				.indices({ buffer: 9, offset: 0 }, Index32)
				.draw({ vertices: 3, instances: 2, first_vertex: 4, first_instance: 5 })
				.draw_indexed({ indices: 36, instances: 2, first_index: 3, base_vertex: -1, first_instance: 4 })
				.draw_indexed_indirect({ args: 7, offset: 20 }),
	)
	decode(s.finish().commands()).sublist({ start: 3, len: 8 }) == [
		[0x0002_0103, 13],
		[0x0004_0104, 2, 14, 0],
		[0x0005_0105, 2, 7, 2, 1],
		[0x0005_0106, 7, 16, 4, 0],
		[0x0005_0106, 9, 32, 0, 0],
		[0x0005_0107, 3, 2, 4, 5],
		[0x0006_0108, 36, 2, 3, 0xFFFF_FFFF, 4],
		[0x0004_010C, 7, 20, 0],
	]
}

# Far draws first, equal distances in call order, a distance below 0 or NaN last.
expect {
	distances = [2, 0, F32.nan, 9, 2, -4, 1000000, 9]
	s = distances.fold_with_index(opened(Stage.flat, Plane({ x: 0, y: 0, zoom: 1 })), |s0, x, i| s0.draw(Blend(x), |d| tri(d, 100 + i)))
	seen(s.finish()).drop_first(3).take_first(8) == [106, 103, 107, 100, 104, 101, 102, 105].map(|p| Pipeline(p))
}

# The sort against the sort of the standard library, for lists of 0 to 59 keys.
expect {
	sorts = |n| {
		keys = List.repeat(0.U64, n).map_with_index(|_, i| (i * 7919 + n * 31) % 101)
		in_order(keys) == keys.sort_with(|a, b| if (a < b) Before else if (a > b) After else Same)
	}
	List.repeat(0.U64, 60).map_with_index(|_, n| sorts(n)) == List.repeat(Bool.True, 60)
}

# Items over the limit are dropped and counted.
expect {
	var $s = opened(Stage.flat, Plane({ x: 0, y: 0, zoom: 1 }))
	var $i = 0.U64
	while $i < max_items + 2 {
		$s = $s.draw(Opaque, |d| d)
		$i = $i + 1
	}
	$s.stats().items == 65536 and $s.stats().dropped == 2
}

float_at : List(U8), U64 -> F32
float_at = |b, i| F32.from_bits(word_at(b, i))

# Where the view at word `first` of the frame buffer puts a point: pixels from the top left.
lands : Stage, U64, Vec3.Vec3 -> { x : F32, y : F32, depth : F32 }
lands = |s, first, p| {
	list = s.finish().commands()
	at = |i| float_at(list, 7 + first + i)
	d = { x: p.x - at(16), y: p.y - at(17), z: p.z - at(18) }
	row = |r| at(r) * d.x + at(4 + r) * d.y + at(8 + r) * d.z + at(12 + r)
	w = row(3)
	{ x: (row(0) / w + 1) * 800, y: (1 - row(1) / w) * 450, depth: row(2) / w }
}

near_to : F32, F32 -> Bool
near_to = |a, b| (a - b).abs() < 0.01

# The perspective view agrees with `Camera.project`. The depth is 1 at `near` and falls.
expect {
	cam = { ..Camera.look_at({ x: 3, y: 5, z: 8 }, { x: -1, y: 0.5, z: 0 }), up: { x: 0.2, y: 1, z: 0.1 } }
	s = opened(Stage.solid, Deep(cam))
	[{ x: 0, y: 0, z: 0 }, { x: 2, y: 1, z: -3 }, { x: -4, y: 0, z: 2 }].fold(
		Bool.True,
		|ok, p| {
			got = lands(s, 0, p)
			ok and match Camera.project(cam, p, { width: 1600, height: 900 }) {
				Screen(want) => near_to(got.x, want.x) and near_to(got.y, want.y) and got.depth > 0 and got.depth < 1
				Behind => Bool.False
			}
		},
	)
}

expect {
	cam = Camera.look_at(Vec3.zero, { x: 0, y: 0, z: 1 })
	s = opened(Stage.solid, Deep(cam))
	near_to(lands(s, 0, { x: 0, y: 0, z: cam.near }).depth, 1) and lands(s, 0, { x: 0, y: 0, z: 1 }).depth > lands(s, 0, { x: 0, y: 0, z: 2 }).depth
}

# The matrices of a turn are gone in the next one.
expect {
	s = opened(Stage.solid, Deep(Camera.look_at({ x: 0, y: 9, z: 0 }, Vec3.zero))).with_posed({ matrices: 32, unposed: 1 })
	s.posed() == { matrices: 32, unposed: 1 } and s.finish().turn().posed() == { matrices: 0, unposed: 0 }
}

# A camera that looks straight down has a view.
expect {
	v = Stage.eye_of(opened(Stage.solid, Deep(Camera.look_at({ x: 0, y: 9, z: 0 }, Vec3.zero))))
	near_to(Vec3.length(v.right), 1) and near_to(Vec3.length(v.up), 1) and near_to(v.forward.y, -1)
}

# `Field` is whole and in the middle: 400 x 300 on 1600 x 900 has 3 pixels a unit. `z` has no
# effect. `Plane` counts CSS pixels, which are 2 device pixels here, and so does `Screen`.
expect {
	field = opened(Stage.flat, Field({ width: 400, height: 300 }))
	plane = opened(Stage.flat, Plane({ x: 10, y: 20, zoom: 4 }))
	lands(field, 0, { x: 0, y: 0, z: 7 }) == { x: 200, y: 0, depth: 0.5 }
		and Stage.eye_of(field).pixels == 3
		and lands(plane, 0, { x: 11, y: 21, z: 0 }) == { x: 808, y: 458, depth: 0.5 }
		and lands(plane, 64, { x: 0, y: 0, z: 0 }) == { x: 0, y: 0, depth: 0.5 }
		and lands(plane, 64, { x: 800, y: 450, z: 0 }) == { x: 1600, y: 900, depth: 0.5 }
}

# The facts after the matrix and the eye: the size, the axes, near, far and the kind of view.
expect {
	list = opened(Stage.flat, Plane({ x: 10, y: 20, zoom: 4 })).commands()
	facts = List.repeat(0.F32, 20).map_with_index(|_, i| float_at(list, 7 + 16 + i))
	facts == [10, 20, 0, 0, 1600, 900, 2, 8, 1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0]
}

# Culling of spheres, deep and flat.
expect {
	v = Stage.eye_of(opened(Stage.solid, Deep(Camera.look_at(Vec3.zero, { x: 0, y: 0, z: 1 }))))
	f = Stage.eye_of(opened(Stage.flat, Field({ width: 400, height: 300 })))
	Stage.sees(v, { x: 0, y: 0, z: 10 }, 1)
		# The sphere touches the side plane, though its middle is more than 1 outside.
		and Stage.sees(v, { x: 11.5, y: 0, z: 10 }, 1)
		and !Stage.sees(v, { x: 0, y: 0, z: -1.05 }, 1)
		and Stage.sees(f, { x: 468, y: 150, z: 0 }, 5)
		and !Stage.sees(v, { x: 0, y: 0, z: -10 }, 1)
		and Stage.sees(v, { x: 0, y: 0, z: -10 }, 11)
		and !Stage.sees(v, { x: 40, y: 0, z: 10 }, 1)
		and !Stage.sees(v, { x: 0, y: 20, z: 10 }, 1)
		and !Stage.sees(v, { x: 0, y: 0, z: 2000 }, 1)
		and Stage.sees(f, { x: 1, y: 1, z: 50 }, 0)
		and !Stage.sees(f, { x: 200, y: 310, z: 0 }, 5)
		and Stage.sees(f, { x: 200, y: 310, z: 0 }, 11)
}

# The lit block has the sun, and the count of cascades in its fourth word.
expect {
	list = opened(Stage.light_solid, Deep(camera)).light(daylight).light(Ambient({ up: { x: 0.25, y: 0.5, z: 0.75 }, down: Vec3.zero })).finish().commands()
	[0.U64, 1, 2, 3, 4, 7, 8, 9, 10].map(|i| float_at(list, 7 + 128 + i)) == [0, 1, 0, 2, 1, 1024, 0.25, 0.5, 0.75]
}

format_of : Stage.Config, Stage.Phase -> List(Gfx.Colour)
format_of = |c, phase| Stage.fit_of(c, phase, Replace).color_targets.map(|t| t.format)

# The format of the main pass of `Hdr` depends on the caps, for the pipelines and the textures.
expect {
	poor = Stage.fit(Stage.solid, { ..wide_caps, rg11b10: Bool.False })
	rich = Stage.fit(Stage.solid, wide_caps)
	formats = |c| Stage.kit(c).textures.map(|t| t.format)
	format_of(poor, Opaque) == [Rgba16Float]
		and format_of(rich, Opaque) == [Rg11b10Float]
		and formats(poor) == [Depth32, Depth32].concat(List.repeat(Rgba16Float, 6))
		and formats(rich) == [Depth32, Depth32].concat(List.repeat(Rg11b10Float, 6))
		and format_of(rich, Screen) == [Screen]
}

# A texture of the app as the target: its format and its size in place of those of the surface.
expect {
	c = { ..Stage.light_solid, target: Image({ width: 300, height: 200 }) }
	size = Fixed({ width: 300, height: 200 })
	half = Stage.kit({ ..Stage.solid, picture: Hdr({ bloom: Bool.False, scale: 0.5 }), target: Image({ width: 300, height: 200 }) })
	format_of(c, Opaque) == [Rgba8]
		and format_of({ ..c, picture: Flat }, Screen) == [Rgba8]
		and Stage.kit(c).textures.drop_first(1).map(|t| (t.size, t.format, t.samples)) == [(size, Depth32, 4), (size, Rgba8, 4)]
		and half.textures.drop_first(1).map(|t| t.size) == List.repeat(Fixed({ width: 150, height: 100 }), 3)
}

# The multisampled texture of `Direct` has the format of the surface that it resolves to.
expect Stage.kit(Stage.light_solid).textures.map(|t| (t.size, t.format, t.samples)) == [(Fixed({ width: 2048, height: 1024 }), Depth32, 1), (Follow(1), Depth32, 4), (Follow(1), Screen, 4)]

# What each phase needs, for each picture.
expect {
	fact = |c, phase| {
		f = Stage.fit_of(c, phase, Premultiplied)
		(f.depth, f.samples, f.group0.len(), f.color_targets.len())
	}
	test = |write| Depth({ compare: GreaterEqual, write })
	casters = (Depth({ compare: LessEqual, write: Bool.True }), 1, 1, 0)
	behind = Depth({ compare: Greater, write: Bool.True })
	[Casters, Opaque, Ground, Sky, Blend(1), Debug, Over, Screen].map(|p| fact(Stage.solid, p)) == [casters, (test(Bool.True), 4, 5, 1), (behind, 4, 5, 1), (test(Bool.False), 4, 5, 1), (test(Bool.False), 4, 5, 1), (test(Bool.False), 4, 5, 1), (NoDepth, 1, 1, 1), (NoDepth, 1, 1, 1)]
		and [Opaque, Blend(1), Over].map(|p| fact(Stage.light_solid, p)) == [(test(Bool.True), 4, 5, 1), (test(Bool.False), 4, 5, 1), (Depth({ compare: Always, write: Bool.False }), 4, 5, 1)]
		and [Opaque, Ground, Over, Screen].map(|p| fact(Stage.flat, p)) == List.repeat((NoDepth, 1, 1, 1), 4)
}

# The output functions of the prelude follow the phase.
expect {
	ends = |c, phase, text| Stage.fit_of(c, phase, Replace).prelude.ends_with(text)
	ends(Stage.solid, Opaque, show_hdr) and ends(Stage.solid, Over, show_flat) and ends(Stage.light_solid, Blend(1), show_direct) and ends(Stage.light_solid, Screen, show_flat) and ends(Stage.flat, Opaque, show_flat)
}

# The curve of the config is the one `tone` of the prelude.
expect {
	holds = |c, curve| Stage.fit_of(c, Opaque, Replace).prelude.contains(curve)
	clamp = { ..Stage.light_solid, tone: Clamp }
	holds(Stage.light_solid, tone_keep_hue) and !holds(Stage.light_solid, tone_clamp) and holds(clamp, tone_clamp) and !holds(clamp, tone_keep_hue)
}

# `fit` lowers what the device or the picture cannot do.
expect {
	big = { ..Stage.solid, shadows: Cascades({ count: 9, size: 4096, far: 50 }), samples: 3, frame_bytes: 1 }
	c = Stage.fit(big, wide_caps)
	f = Stage.fit({ ..big, picture: Flat, frame_bytes: 9999 }, wide_caps)
	c.shadows == Cascades({ count: 4, size: 1024, far: 50 })
		and (c.samples, c.frame_bytes, c.caps) == (4, 8192, wide_caps)
		and (f.shadows, f.samples, f.frame_bytes) == (NoShadows, 1, 9996)
		and Stage.fit({ ..big, shadows: Cascades({ count: 0, size: 9, far: 9 }) }, wide_caps).shadows == NoShadows
}

# What an adapter could make of the kit: pipelines from 100, buffers from 200, textures from 300,
# samplers from 400 and groups from 500.
handles : Stage.Config -> Gfx.Made
handles = |c| {
	k = Stage.kit(c)
	from = |base, n| List.repeat(0.U64, n).map_with_index(|_, i| base + i)
	{ pipelines: from(100, k.shapes.len()), buffers: from(200, k.buffers.len()), textures: from(300, k.textures.len()), samplers: from(400, k.samplers.len()), groups: from(500, k.groups.len()) }
}

# The parts of each picture from the handles in the order of the kit.
expect {
	parts = |c| Stage.parts(c, 9, handles(c))
	base = { ..Stage.no_parts, target: 9, frame: 200, view_group: 500, records: 501 }
	hdr = { ..base, atlas: 300, depth: 301, resolved: 302, colour: 303, lit_group: 502, display: { pipeline: 102, group: 503 } }
	# The passes into the levels 0 to 3 and back, for the texture of level 0.
	bloom = |level| [(103, 504, 0), (104, 505, 1), (104, 506, 2), (104, 507, 3), (105, 508, 2), (105, 507, 1), (105, 506, 0)].map(|(pipeline, group, to)| { target: level + to, pipeline, group })
	parts(Stage.solid) == { ..hdr, bloom: bloom(304) }
		and parts({ ..Stage.solid, samples: 1 }) == { ..hdr, colour: 0, bloom: bloom(303) }
		and parts({ ..Stage.solid, picture: Hdr({ bloom: Bool.False, scale: 1 }) }) == hdr
		and parts(Stage.light_solid) == { ..base, atlas: 300, depth: 301, resolved: 0, colour: 302, lit_group: 502, display: { pipeline: 0, group: 0 } }
		and parts(Stage.flat) == base
}

# Each group of a kit has one entry for each slot of its shape.
expect [Stage.flat, Stage.light_solid, Stage.solid].fold(
	Bool.True,
	|ok, c| {
		k = Stage.kit(c)
		k.groups.fold(
			ok,
			|ok1, g| {
				slots = match k.shapes.get(g.shape) {
					Ok(shape) => (shape.groups.get(g.group.to_u64()) ?? []).len()
					Err(_) => 0
				}
				ok1 and slots > 0 and slots == g.entries.len()
			},
		)
	},
)

sighted : Stage.Config
sighted = { ..Stage.light_solid, veil: Stage.veil_over({ x: -4, z: 8, cell: 2, width: 4, height: 2 }) }

# A veil adds a texture at the end of the kit and two slots to the lit group. A picture without
# it has no name of it in any shader, and the other objects are equal.
expect [Stage.light_solid, Stage.solid].fold(
	Bool.True,
	|ok, c| {
		plain = Stage.kit(c)
		dark = Stage.kit({ ..c, veil: sighted.veil })
		fit = Stage.fit_of(c, Opaque, Replace)
		seen_fit = Stage.fit_of({ ..c, veil: sighted.veil }, Opaque, Replace)
		entries = |k| (k.groups.get(2).map_ok(|g| g.entries) ?? [])
		ok and entries(dark) == entries(plain).concat([Tex(plain.textures.len()), Samp(1)])
			and dark.textures.len() == plain.textures.len() + 1
			and dark.textures.drop_last(1) == plain.textures
			and fit.group0.len() == 5 and seen_fit.group0.len() == 7
			and !fit.prelude.contains("veil")
			and seen_fit.prelude.contains("return light * veil_light(s.at);")
			and Stage.parts({ ..c, veil: sighted.veil }, 9, handles({ ..c, veil: sighted.veil })).veil == 300 + plain.textures.len()
			and Stage.parts(c, 9, handles(c)).veil == 0
	},
)

# The view of the world has the place and the size of the veil, in a picture with a veil only.
expect {
	at = |config, word| U32.from_le_bytes(opened(config, Deep(camera)).finish().commands(), 28 + 144 + word * 4).map_ok(F32.from_bits) ?? 9
	[0.U64, 1, 2, 3].map(|w| at(sighted, w)) == [-4, 8, 0.125, 0.25] and [0.U64, 1, 2, 3].map(|w| at(Stage.light_solid, w)) == [0, 0, 0, 0]
}

# `Flat` and a veil with no cells have none.
expect {
	none = |c|
		match Stage.fit(c, c.caps).veil {
			NoVeil => Bool.True
			Veil(_) => Bool.False
		}
	none({ ..Stage.flat, veil: sighted.veil })
		and none({ ..Stage.solid, veil: Stage.veil_over({ x: 0, z: 0, cell: 0, width: 4, height: 4 }) })
		and none({ ..Stage.solid, veil: Stage.veil_over({ x: 0, z: 0, cell: 2, width: 0, height: 4 }) })
		and none({ ..Stage.solid, veil: Stage.veil_over({ x: 0, z: 0, cell: 2, width: 4, height: 0 }) })
}

# `veil` writes the whole texture, and nothing for a list of another length, with no veil or
# before `install`.
expect {
	cells = [0.U8, 128, 255, 0, 0, 0, 0, 0]
	sent = |s| s.turn().veil(cells).finish().commands()
	plain = Stage.new(Stage.light_solid).install(fake_parts)
	dark = Stage.new(sighted).install({ ..fake_parts, veil: 40 })
	written = plain.turn().write_texture({ texture: 40, x: 0, y: 0, width: 4, height: 2, bytes_per_row: 4 }, cells).finish().commands()
	sent(dark) == written and written.len() > 8
		and dark.turn().veil([1, 2]).finish().commands() == dark.turn().finish().commands()
		and sent(plain) == plain.turn().finish().commands()
		and sent(Stage.new(sighted)) == Stage.new(sighted).turn().finish().commands()
}

# `Ground` encloses the land in the picture, at each height and angle of the camera: where the corner
# rays meet the lowest and the highest land is in the sphere of the casters. A camera that looks at
# the horizon has shadows up to `far`.
over_land : Stage.Config
over_land = { ..Stage.above, shadows: Ground({ count: 1, size: 2048, far: 400, low: -10, high: 20 }) }

expect [(9.F32, 3.F32), (30, 20), (81, 58), (81, 1), (140, 100)].fold(
	Bool.True,
	|ok, (height, back)| {
		eye = { x: 70, y: 20 + height, z: -back }
		v = Stage.eye_of(opened(over_land, Deep({ ..Camera.look_at(eye, { x: 70, y: 20, z: 0 }), fovy: 0.7 })))
		c = cascades_of(kept_of(over_land), v)
		held = |x, y, level| {
			ray = Vec3.add(v.forward, Vec3.add(Vec3.scale(v.right, x * v.tan_x), Vec3.scale(v.up, y * v.tan_y)))
			depth = (v.eye.y - level) / (0 - ray.y)
			at = Vec3.add(v.eye, Vec3.scale(ray, depth))
			depth >= 0.999 * c.near and depth <= 1.001 * c.land and Vec3.length(Vec3.sub(at, v.shadow_at)) <= 1.001 * v.shadow_far
		}
		corners = |level| held(1, 1, level) and held(-1, 1, level) and held(1, -1, level) and held(-1, -1, level)
		ok and corners(-10) and corners(20) and v.shadow_far < 250
	},
)

expect {
	facts = |c, at| {
		v = Stage.eye_of(opened(over_land, Deep(Camera.look_at(c, at))))
		cascades_of(kept_of(over_land), v)
	}
	level = facts({ x: 0, y: 40, z: 0 }, { x: 0, y: 40, z: 9 })
	below = facts({ x: 0, y: 5, z: 0 }, { x: 0, y: 4, z: 0.1 })
	level.land == 400 and level.far == 400 and below.near == 0 and below.land < 40 and below.far > below.land
}

# The sphere of the casters is around the eye for `Cascades`, and there is none with no shadows.
expect {
	sphere = |c| {
		v = Stage.eye_of(opened(c, Deep(camera)))
		(v.shadow_at == v.eye, v.shadow_far)
	}
	sphere(Stage.solid) == (Bool.True, 120) and sphere({ ..Stage.solid, shadows: NoShadows }) == (Bool.True, 0)
}

# `fit` limits both kinds of cascades, and their kits are equal.
expect {
	caps = { ..Stage.solid.caps, texture_2d: 4096 }
	ground = { ..Stage.solid, shadows: Ground({ count: 9, size: 2048, far: 90, low: 0, high: 1 }) }
	plain = { ..Stage.solid, shadows: Cascades({ count: 9, size: 2048, far: 90 }) }
	Stage.fit(ground, caps).shadows == Ground({ count: 4, size: 1024, far: 90, low: 0, high: 1 })
		and Stage.fit({ ..ground, shadows: Ground({ count: 0, size: 9, far: 90, low: 0, high: 1 }) }, caps).shadows == NoShadows
		and Stage.kit(Stage.fit(ground, caps)) == Stage.kit(Stage.fit(plain, caps))
}

# Light through surfaces changes the four places that it needs, also under a veil and in haze. A config without it
# has no text of it, and `Flat` neither.
expect {
	prelude = |c| Stage.fit_of(c, Opaque, Replace).prelude
	lit_through = |c| { ..c, through: Stage.light_through }
	count = |text, part| text.split_on(part).len() - 1
	has_all = |c| {
		text = prelude(lit_through(c))
		[("fn light_front(", 1), ("fn light_from(", 1), ("> 0.0 || through.kind != 0u)", 1), ("sun_through(s.at, s.normal);", 1), ("sun_shadow(s.at, s.normal)", 0)].all(|(part, n)| count(text, part) == n)
	}
	last = "  return light_surface(surface) + glow;"
	[Stage.solid, Stage.light_solid, sighted, { ..sighted, haze: Stage.haze_over({ near: 1, far: 2, colour: 7 }) }].all(has_all)
		and count(prelude(lit_through(sighted)), "veil") == count(prelude(sighted), "veil")
		and !prelude(Stage.solid).contains("through") and prelude(lit_through(Stage.flat)) == prelude(Stage.flat)
		and Stage.model_text(Stage.solid, last) == last and Stage.model_text(lit_through(Stage.flat), last) == last
		and count(Stage.model_text(lit_through(Stage.solid), last), "through = Through(") == 1
}

# A main picture larger than the target is read at four places of each pixel, and the bloom keeps
# the size of the target. Other configs do not have that shader.
expect {
	source = |scale| {
		kit = Stage.kit({ ..Stage.solid, picture: Hdr({ bloom: Bool.True, scale }) })
		(kit.shapes.any(|s| s.source.contains("sum * 0.25")), kit.textures.any(|t| t.size == Follow(0.5)))
	}
	source(1) == (Bool.False, Bool.True) and source(1.4) == (Bool.True, Bool.True) and source(0.5).0 == Bool.False
}

# Haze wraps the light of a surface, also under a veil. A picture without it has no name of it.
expect {
	prelude = |c| Stage.fit_of(c, Opaque, Replace).prelude
	hazy = |c| { ..c, haze: Stage.haze_over({ near: 1, far: 2, colour: 7 }) }
	wrapped = |text| text.contains("vec3<u32>(1065353216u, 1073741824u, 7u)") and text.split_on("fn light_surface(").len() == 2 and text.contains("fn clear_light(")
	wrapped(prelude(hazy(Stage.solid))) and wrapped(prelude(hazy(sighted))) and prelude(hazy(sighted)).contains("veil_light(s.at)")
		and !prelude(Stage.solid).contains("haze") and !prelude(Stage.solid).contains("clear_light")
		and Stage.kit(hazy(Stage.solid)).textures == Stage.kit(Stage.solid).textures
}

# `shine` takes the place of the plain light of the sky, also under a veil and haze. A picture without
# it, and `Flat`, have no name of it.
expect {
	prelude = |c| Stage.fit_of(c, Opaque, Replace).prelude
	shiny = |c| { ..c, shine: Stage.sky_shine }
	one = |text| text.split_on("fn sky_light(").len() == 2
	has = |text| one(text) and text.contains("fn sky_curve(") and text.contains("mirrored")
	has(prelude(shiny(Stage.solid))) and has(prelude(shiny({ ..sighted, haze: Stage.haze_over({ near: 1, far: 2, colour: 7 }) })))
		and one(prelude(Stage.solid)) and !prelude(Stage.solid).contains("sky_curve") and !prelude(shiny(Stage.flat)).contains("sky_curve")
		and Stage.kit(shiny(Stage.solid)).groups == Stage.kit(Stage.solid).groups
}

# `sky_map` has a texture and a buffer in the lit group, also beside a veil, whose texture stays the last
# one. The bindings of the slots, the entries and the shader agree.
expect [Stage.solid, sighted].fold(
	Bool.True,
	|ok, c| {
		mapped = { ..c, shine: Stage.sky_map }
		(plain, kit) = (Stage.kit(c), Stage.kit(mapped))
		entries = (kit.groups.get(2).map_ok(|g| g.entries) ?? [])
		place = Stage.kit({ ..c, veil: NoVeil }).textures.len()
		fit = Stage.fit_of(mapped, Opaque, Replace)
		slots = fit.group0.map(|s| s.binding)
		parts = Stage.parts(mapped, 9, handles(mapped))
		ok and slots.sublist({ start: 5, len: 3 }) == [8, 9, 10] and slots.len() == entries.len()
			and entries.sublist({ start: 5, len: 3 }) == [Tex(place), Samp(1), Buf(1)]
			and kit.textures.get(place).map_ok(|t| (t.mips, t.format)) == Ok((4, Rgba16Float))
			and parts.map.texture == 300 + place and parts.map.numbers == (handles(mapped).buffers.get(1) ?? 0)
			and parts.veil == Stage.parts(c, 9, handles(c)).veil + (if (parts.veil == 0) 0 else 1)
			and plain.textures.len() + 1 == kit.textures.len()
			and fit.prelude.contains("@binding(8)") and fit.prelude.contains("fn sky_curve(") and !Stage.fit_of({ ..c, shine: Stage.sky_shine }, Opaque, Replace).prelude.contains("@binding(8)")
	},
)

# `sky` writes the numbers and each level once for a map, again for another map and after a new `install`.
expect {
	sides = [128.U64, 64, 32, 16]
	map = sides.map_with_index(|side, i| List.repeat((i + 1).to_u8_wrap(), 8 * side * side)).fold(List.repeat(7.U8, 144), |a, b| a.concat(b))
	parts = { ..fake_parts, map: { texture: 40, numbers: 41 } }
	stage = Stage.new({ ..Stage.light_solid, shine: Stage.sky_map }).install(parts)
	none = stage.turn().finish().commands()
	first = stage.turn().sky(map).finish()
	list = first.commands()
	word = |i| U32.from_le_bytes(list, 4 * i) ?? 0
	# The records of the 4 levels are the last ones: the width, the height, the level and the first byte.
	start = (list.len() - 4 * 44 - (map.len() - 144)) // 4
	(_, levels) = sides.fold((start, []), |(at, found), _| (at + word(at + 1).to_u64(), found.append((word(at + 5), word(at + 6), word(at + 9), word(at + 11) % 256))))
	same = first.turn().sky(map).finish()
	other = same.turn().sky(map.set(3, 9) ?? []).finish()
	map.len() == map_bytes and word(start) == 0x0202
		and levels == [(128, 128, 0, 1), (64, 64, 1, 2), (32, 32, 2, 3), (16, 16, 3, 4)]
		and same.commands() == none and other.commands().len() == list.len()
		and same.install(parts).turn().sky(map).finish().commands() == list
		and stage.turn().sky(map.drop_last(1)).finish().commands() == none
		and Stage.new(Stage.light_solid).install(fake_parts).turn().sky(map).finish().commands() == none
}

# `Flat` has no haze, and so has a haze that ends before it starts.
expect {
	none = |c, near, far|
		match Stage.fit({ ..c, haze: Stage.haze_over({ near, far, colour: 7 }) }, c.caps).haze {
			NoHaze => Bool.True
			Haze(_) => Bool.False
		}
	none(Stage.flat, 1, 2) and none(Stage.solid, 2, 2) and none(Stage.solid, -1, 2) and !none(Stage.solid, 0, 2)
}

# The clear colour of `Hdr` is linear.
expect {
	c = linear({ r: 0, g: 0.5, b: 1, a: 0.5 })
	near_to(c.r, 0) and near_to(c.g, 0.214) and near_to(c.b, 1) and c.a == 0.5
}

# Each bloom pass reads the target of the pass before it. The first 4 passes clear their target and the last 3 keep it.
expect {
	k = Stage.kit(Stage.solid)
	parts = Stage.parts(Stage.solid, 1, handles(Stage.solid))
	read = |step| match k.groups.get(step.group - 500) {
		Ok({ entries: [Tex(i), ..], .. }) => 300 + i
		_ => 0
	}
	levels = parts.bloom.map(|step| step.target)
	sizes = k.textures.drop_first(4).map(|t| t.size)
	s = Stage.new(Stage.solid).install(parts).turn().begin(Deep(camera), hd).finish()
	passes = seen(s).keep_if(
		|x| match x {
			Pass(_, _, _, 0) => Bool.True
			_ => Bool.False
		},
	)
	parts.bloom.map(read) == [parts.resolved].concat(levels.drop_last(1))
		and sizes == [Follow(0.5), Follow(0.25), Follow(0.125), Follow(0.0625)]
		and passes == levels.map_with_index(|t, i| Pass(t.to_u32_wrap(), 0, if (i < 4) 0 else 1, 0)).append(Pass(1, 0, 0, 0))
}

# The lit block of a frame at `word`, and behind its 88 words the 116 of the masks and the lamps.
lit_word : Stage, U64 -> U32
lit_word = |s, word| word_at(s.finish().commands(), 7 + 128 + word)

ahead : Stage.Config -> Stage
ahead = |c| opened(c, Deep(Camera.look_at({ x: 5, y: 0, z: 0 }, { x: 5, y: 0, z: 1 })))

bulb : F32, F32 -> Stage.Light
bulb = |x, z| Point({ at: { x, y: 0, z }, range: 2, colour: Vec3.one })

# A lamp is relative to the eye. One that is not in the picture is left out and not counted.
expect {
	s = ahead(Stage.light_solid).light(bulb(5, -10)).light(bulb(5, 10)).light(bulb(500, 10))
	(lit_word(s, 20), lit_word(s, 23)) == (1, (512 + 352) // 16)
		and [0.U64, 1, 2, 3].map(|i| F32.from_bits(lit_word(s, 204 + i))) == [0, 0, 10, 2]
		and s.stats().dropped == 0
}

# The cosines of a spot, and its direction with length 1.
expect {
	s = ahead(Stage.light_solid).light(Spot({ at: { x: 5, y: 0, z: 10 }, range: 2, colour: Vec3.one, toward: { x: 0, y: -4, z: 0 }, inner: 0, outer: 1.0471976 }))
	near_to(F32.from_bits(lit_word(s, 211)), 0.5) and [212.U64, 213, 214, 215].map(|i| F32.from_bits(lit_word(s, i))) == [0, -1, 0, 1]
}

# A lamp at the left has the first column and not the last. One up in the picture has the first row.
expect {
	at = |x, y| ahead(Stage.light_solid).light(Point({ at: { x, y, z: 10 }, range: 1, colour: Vec3.one }))
	right = Stage.eye_of(ahead(Stage.light_solid)).right.x
	mask = |s, i| lit_word(s, 88 + i)
	left = at(5 - 9 * right, 0)
	high = at(5, 5)
	(mask(left, 0), mask(left, 31), mask(high, 32), mask(high, 49)) == (1, 0, 1, 0)
}

# The picture has 256 lamps. The next one is dropped and counted. The next turn has none.
expect {
	full = List.repeat({}, 257).fold(ahead(Stage.light_solid), |s, _| s.light(bulb(5, 10)))
	lit_word(full, 20) == 256
		and full.stats().dropped == 1
		and lit_word(full.finish().turn().begin(Deep(camera), hd), 20) == 0
}

# Lamps take room from the frame buffer. The one that does not fit is dropped.
expect {
	small = ahead({ ..Stage.light_solid, frame_bytes: 8192 })
	full = List.repeat({}, 200).fold(small, |s, _| s.light(bulb(5, 10)))
	count = lit_word(full, 20).to_u64()
	small.left() - small.light(bulb(5, 10)).left() == Lamps.size(1)
		and count > 32 and count < 200 and full.stats().dropped.to_u64() == 200 - count and full.left() < 48 + 4 * 82 + 16
		and full.finish().commands().len() < 8192 + 1000
}

# `Flat`, a turn with no picture and a lamp with no range have no lamps.
expect {
	dark = |s| s.lamps.count() == 0
	dark(ahead(Stage.flat).light(bulb(5, 10)))
		and dark(Stage.new(Stage.solid).turn().light(bulb(5, 10)))
		and dark(ahead(Stage.solid).light(Point({ at: { x: 5, y: 0, z: 10 }, range: 0, colour: Vec3.one })))
}

# The records of encoders come one after the other, also with no side write before them. A list
# with the contract word only adds nothing.
expect {
	list = Stage.new(Stage.solid).turn().records([1, 0, 0, 0]).records([1, 0, 0, 0, 2, 4, 2, 0, 5, 0, 0, 0]).records([1, 0, 0, 0, 3, 4, 1, 0]).finish().commands()
	list.drop_first(4) == [2, 4, 2, 0, 5, 0, 0, 0, 3, 4, 1, 0]
}
