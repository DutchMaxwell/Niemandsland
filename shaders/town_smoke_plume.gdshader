shader_type spatial;
// Chimney and yard smoke as a real volume: a ray march through a box (its back faces drawn, so the camera may stand inside it), cut at
// the scene depth so a roof in front hides the plume. Per pixel, not on the volumetric-fog grid: at table scale that grid is centimetres
// deep and smeared a 3 in plume into a dark slab. Box space is metres; UVW is 0..1 inside the box, y = 0 at the source.
// The plume widens and leans with the wind as it rises; puffs of value noise climb through it and thin out towards the top.
// The Tiefwerk vent steam (BoardgenSteam) is the same volume with its own parameters: paler, thinner, faster fading, lit by the wall lamps.
render_mode unshaded, cull_front, depth_test_disabled, depth_draw_never, shadows_disabled, blend_mix;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 box_size = vec3(0.0762, 0.1016, 0.0762);   // metres, the mesh's size
uniform float clock = 0.0;   // seconds; the town life drives it, so a pinned capture or reduce-motion stands still
uniform vec2 drift = vec2(0.0);   // the plume's sideways lean at the top of the box, in UVW (the board story's wind)
uniform float density : hint_range(0.0, 400.0) = 55.0;   // extinction per metre at the plume's core
uniform vec3 smoke_lit : source_color = vec3(0.52, 0.53, 0.55);   // the moonlit top of a puff
uniform vec3 smoke_shade : source_color = vec3(0.20, 0.20, 0.23);   // its underside
uniform float rise = 0.12;   // box heights per second the puffs climb
uniform int steps : hint_range(4, 64) = 24;
uniform vec2 widen = vec2(0.07, 0.42);   // the plume's radius at its foot and at the top, in box widths
uniform vec2 top_fade = vec2(0.25, 0.95);   // box heights where the top starts to thin out and where it is gone
uniform vec2 puff_edge = vec2(0.34, 0.78);   // noise values where a puff starts and is full: a lower start leaves fewer holes
uniform vec3 noise_scale = vec3(3.0, 4.0, 3.0);   // noise cells per box width / height / depth: a taller box keeps round puffs
uniform int lamp_count : hint_range(0, 8) = 0;   // lamps near the plume (the Tiefwerk wall lamps); the town's smoke has none
uniform vec3 lamps[8];   // world metres
uniform vec3 lamp_glow : source_color = vec3(1.0, 0.6, 0.25);

varying vec3 v_cam;
varying vec3 v_pos;

void vertex() {
	v_cam = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	v_pos = VERTEX;
}

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

// Extinction per metre at UVW u.
float plume(vec3 u, vec3 seed) {
	float h = u.y;
	vec2 centre = vec2(0.5) + drift * h * h;
	float r = length(u.xz - centre) / mix(widen.x, widen.y, sqrt(h));
	if (r >= 1.3) {
		return 0.0;
	}
	vec3 q = vec3(u.x, h - clock * rise, u.z) * noise_scale + seed;
	float n = vnoise(q) * 0.55 + vnoise(q * 2.3 + 7.3) * 0.30 + vnoise(q * 5.1 + 3.1) * 0.15;
	float column = 1.0 - smoothstep(0.2, 1.0, r + (n - 0.5) * 0.6);   // ragged edges, not a tube
	float fade = smoothstep(0.0, 0.06, h) * (1.0 - smoothstep(top_fade.x, top_fade.y, h));
	return density * column * smoothstep(puff_edge.x, puff_edge.y, n) * fade;
}

void fragment() {
	vec3 dir = normalize(v_pos - v_cam);
	float to_world = length(mat3(MODEL_MATRIX) * dir);   // box units per world metre along this ray (1 without scale)
	// The ray's span inside the box (slab test).
	vec3 inv = 1.0 / dir;
	vec3 half_size = box_size * 0.5;
	vec3 a = (-half_size - v_cam) * inv;
	vec3 b = (half_size - v_cam) * inv;
	float t0 = max(max(max(min(a.x, b.x), min(a.y, b.y)), min(a.z, b.z)), 0.0);
	float t1 = min(min(max(a.x, b.x), max(a.y, b.y)), max(a.z, b.z));
	// ... cut at the opaque scene behind it.
	float depth = texture(depth_tex, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 view = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, depth) * 2.0 - 1.0, 1.0);
#else
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
#endif
	t1 = min(t1, length(view.xyz / view.w) / to_world);
	if (t1 <= t0) {
		discard;
	}
	vec3 seed = fract((MODEL_MATRIX[3].xyz) * 37.1) * 50.0;   // a different plume per source
	float dt = (t1 - t0) / float(steps);
	float t = t0 + dt * fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));   // interleaved-gradient jitter
	float trans = 1.0;
	vec3 col = vec3(0.0);
	vec3 mid = vec3(0.0);   // the plume's weighted middle along the ray (UVW), where the lamps light it
	for (int i = 0; i < steps; i++) {
		vec3 u = (v_cam + dir * t) / box_size + 0.5;
		float e = plume(u, seed);
		if (e > 0.0) {
			float absorb = 1.0 - exp(-e * dt * to_world);
			col += trans * absorb * mix(smoke_shade, smoke_lit, clamp(u.y * 1.4 + 0.2, 0.0, 1.0));
			mid += trans * absorb * u;
			trans *= 1.0 - absorb;
			if (trans < 0.02) {
				break;
			}
		}
		t += dt;
	}
	float alpha = 1.0 - trans;
	if (alpha < 0.004) {
		discard;
	}
	col /= alpha;
	if (lamp_count > 0) {   // a lamp near the plume lights it warm, most when it stands behind it (the rim glows)
		vec3 at = (MODEL_MATRIX * vec4((mid / alpha - 0.5) * box_size, 1.0)).xyz;
		vec3 view_dir = normalize(at - CAMERA_POSITION_WORLD);
		for (int i = 0; i < lamp_count; i++) {
			vec3 to_lamp = lamps[i] - at;
			float att = pow(clamp(1.0 - length(to_lamp) / 0.4, 0.0, 1.0), 2.0);
			col += lamp_glow * att * (0.3 + 1.3 * pow(max(dot(normalize(to_lamp), view_dir), 0.0), 2.0));
		}
	}
	ALBEDO = col;
	ALPHA = alpha;
}
