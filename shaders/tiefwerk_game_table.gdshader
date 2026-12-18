shader_type spatial;
render_mode fog_disabled;
// (tiefwerk_*: the boardgen shader family of the look path class, tools/ci_look_paths.txt) The game table round a small-system board
// (BoardgenGameTable, openspec skirmish-game-table D1): one texture set in world space at real scale, fully textured up to fade_in_m beyond
// the board's table rim, black from fade_out_m (the fade band). Albedo, normal strength and specular fade together, so nothing of the
// table shows against the black background. Fog disabled: no haze colour lies over the black. Display only.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;   // R occlusion, G roughness, B metallic
uniform bool textured = false;      // false: the flat tone (the kit's set is not cached yet)
uniform vec3 flat_tone : source_color = vec3(0.35, 0.29, 0.23);   // the set's mean albedo (manifest albedo_mean_srgb)
uniform float tile_m = 1.8;         // metres: one texture repeat
uniform vec2 rim_half = vec2(0.625);   // metres: half extent of the board's table rim
uniform float fade_in_m = 0.3048;   // metres beyond the rim: fully textured up to here (1 ft)
uniform float fade_out_m = 1.2192;  // metres beyond the rim: black from here (4 ft)
uniform float tone = 1.0;           // albedo gain
uniform float metal = 0.0;          // metallic gain
uniform float mip_bias = 0.0;       // 1.0 below High: the 1024 px mip is the top level read
uniform vec2 graze = vec2(0.06, 0.35);   // view-to-table cosine: black below x, full above y. A low camera sees the far fade band squeezed
                                         // into a thin bright stripe at the horizon (mockup review 16.12.); it goes dark, the near table stays
varying vec2 lpos;
varying vec3 wpos;

void vertex() {
	lpos = VERTEX.xz;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float d = length(max(abs(lpos) - rim_half, vec2(0.0)));
	float f = 1.0 - smoothstep(fade_in_m, fade_out_m, d);
	f = f * f * smoothstep(graze.x, graze.y, clamp(dot(NORMAL, VIEW), 0.0, 1.0));
	vec2 uv = wpos.xz / tile_m;
	vec3 orm = textured ? texture(orm_tex, uv, mip_bias).rgb : vec3(1.0, 0.8, 0.0);
	ALBEDO = (textured ? texture(albedo_tex, uv, mip_bias).rgb : flat_tone) * tone * f;
	if (textured) {
		NORMAL_MAP = texture(normal_tex, uv, mip_bias).rgb;
		NORMAL_MAP_DEPTH = f;
	}
	ROUGHNESS = mix(1.0, orm.g, f);
	METALLIC = orm.b * metal * f;
	SPECULAR = 0.5 * f;
	AO = orm.r;
}
