shader_type spatial;
// Chimney and yard smoke as a real volume: a ray march through a box (its back faces drawn, so the camera may stand inside it), cut at
// the scene depth so a roof in front hides the plume. Per pixel, not on the volumetric-fog grid: at table scale that grid is centimetres
// deep and smeared a 3 in plume into a dark slab. Box space is metres; UVW is 0..1 inside the box, y = 0 at the source.
// The plume widens and leans with the wind as it rises; puffs of value noise climb through it and thin out towards the top.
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
	float r = length(u.xz - centre) / mix(0.07, 0.42, sqrt(h));
	if (r >= 1.3) {
		return 0.0;
	}
	vec3 q = vec3(u.x * 3.0, (h - clock * rise) * 4.0, u.z * 3.0) + seed;
	float n = vnoise(q) * 0.55 + vnoise(q * 2.3 + 7.3) * 0.30 + vnoise(q * 5.1 + 3.1) * 0.15;
	float column = 1.0 - smoothstep(0.2, 1.0, r + (n - 0.5) * 0.6);   // ragged edges, not a tube
	float fade = smoothstep(0.0, 0.06, h) * (1.0 - smoothstep(0.25, 0.95, h));
	return density * column * smoothstep(0.34, 0.78, n) * fade;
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
	for (int i = 0; i < steps; i++) {
		vec3 u = (v_cam + dir * t) / box_size + 0.5;
		float e = plume(u, seed);
		if (e > 0.0) {
			float absorb = 1.0 - exp(-e * dt * to_world);
			col += trans * absorb * mix(smoke_shade, smoke_lit, clamp(u.y * 1.4 + 0.2, 0.0, 1.0));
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
	ALBEDO = col / alpha;
	ALPHA = alpha;
}
