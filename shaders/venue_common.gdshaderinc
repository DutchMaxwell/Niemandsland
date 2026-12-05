// Shared by every venue surface: world-triplanar tiling of the venue kit's texture set, grime, and the
// room's own light - six static lights without shadows (the unbaked path) or the baked lightmap on UV2. Unshaded: no game light reaches a
// venue surface, and venue light never reaches the board (the board does not use this shader). Each shader computes, in vertex(),
// the venue-space position and normal (VENUE_VERTEX) into its varyings v_pos / v_nrm and passes them in.

// 1 / the texture's mean linear albedo (the set's "albedo_mean" in the venue manifest): `tone` stays the surface's mean colour.
uniform float tex_gain = 7.0;
uniform vec3 tone : source_color = vec3(0.1);   // the surface's mean colour (a flat tone while the set is not cached)
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_tex = false;
uniform bool tex_uv = false;   // a scan: its own texture on its own UVs instead of a tiling set
uniform float tile_m = 2.0;   // one texture repeat in metres
uniform float desat = 0.65;   // the sets are scans of bright daylight surfaces: the room keeps its colours under saturation 0.45
uniform float grime = 0.35;   // 0 clean .. 1 filthy: noise patches, contact dirt at the floor, soot under the ceiling
uniform float floor_y = -0.8;
uniform float ceiling_y = 2.2;
uniform mat4 venue_inv;   // world -> venue space (the lights and heights are venue-local)
uniform vec4 light_pos[6];   // xyz, radius (0 = off)
uniform vec4 light_col[6];   // rgb, energy
uniform vec3 ambient = vec3(0.65);   // a linear multiplier, like the lights
uniform sampler2D lightmap : source_color, filter_linear, repeat_disable;
uniform bool use_lightmap = false;
uniform float lightmap_gain = 1.0;   // the baked light against the board's exposure, tuned without a re-bake

float vc_hash(vec3 p) { return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453); }

float vc_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(vc_hash(i), vc_hash(i + vec3(1, 0, 0)), f.x), mix(vc_hash(i + vec3(0, 1, 0)), vc_hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(vc_hash(i + vec3(0, 0, 1)), vc_hash(i + vec3(1, 0, 1)), f.x), mix(vc_hash(i + vec3(0, 1, 1)), vc_hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

vec3 venue_albedo(vec2 uv, vec3 v_pos, vec3 v_nrm) {
	vec3 c = tone;
	if (has_tex && tex_uv) {
		c = texture(albedo_tex, uv).rgb * tone * tex_gain;
	} else if (has_tex) {
		vec3 w = pow(abs(v_nrm), vec3(4.0));
		w /= (w.x + w.y + w.z);
		vec3 p = v_pos / tile_m;
		vec3 t = texture(albedo_tex, p.zy).rgb * w.x + texture(albedo_tex, p.xz).rgb * w.y + texture(albedo_tex, p.xy).rgb * w.z;
		t = mix(t, vec3(dot(t, vec3(0.2126, 0.7152, 0.0722))), desat);
		c = t * tone * tex_gain;
	}
	float patches = vc_noise(v_pos * 1.7) * 0.6 + vc_noise(v_pos * 6.3) * 0.4;
	float contact = 1.0 - smoothstep(0.0, 0.45, v_pos.y - floor_y);
	float soot = smoothstep(ceiling_y - 0.9, ceiling_y, v_pos.y);
	float streak = vc_noise(vec3(v_pos.x * 9.0, v_pos.y * 0.6, v_pos.z * 9.0)) * (1.0 - abs(v_nrm.y));
	float dirt = clamp(grime * (0.55 * smoothstep(0.45, 0.85, patches) + 0.5 * contact + 0.6 * soot + 0.25 * streak), 0.0, 0.8);
	return c * (1.0 - dirt);
}

vec3 venue_light(vec2 uv2, vec3 v_pos, vec3 v_nrm) {
	if (use_lightmap) {
		return texture(lightmap, uv2).rgb * lightmap_gain;
	}
	vec3 l = ambient;
	for (int i = 0; i < 6; i++) {
		if (light_pos[i].w <= 0.0) {
			continue;
		}
		vec3 d = light_pos[i].xyz - v_pos;
		float dist = length(d);
		float fall = clamp(1.0 - dist / light_pos[i].w, 0.0, 1.0);
		float facing = 0.35 + 0.65 * clamp(dot(v_nrm, d / max(dist, 0.001)), 0.0, 1.0);
		l += light_col[i].rgb * light_col[i].a * fall * fall * facing;
	}
	return l;
}

#define VENUE_VARYINGS varying vec3 v_pos; varying vec3 v_nrm;
#define VENUE_VERTEX v_pos = (venue_inv * (MODEL_MATRIX * vec4(VERTEX, 1.0))).xyz; v_nrm = normalize((venue_inv * (MODEL_MATRIX * vec4(NORMAL, 0.0))).xyz);
