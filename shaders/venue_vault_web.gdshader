// The foundry vault's pierced iron screen: one quad per bay, from the floor to the cap beam. The
// pointed arch opening and the rosettes (circles and quatrefoils) in its spandrels are cut out (discard): the dark alcove shows through.
// Unshaded like every venue surface; the room's light comes baked later.
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://shaders/venue_common.gdshaderinc"
VENUE_VARYINGS

uniform vec2 size_m = vec2(2.0, 5.0);   // the quad: width, height (from the floor)
uniform float half_span = 0.8;          // the opening's half width
uniform float spring_h = 2.2;           // the springing height over the floor
uniform float radius = 1.6;             // the arcs' radius (>= half_span: pointed)

bool in_disc(vec2 p, vec2 c, float r) { return distance(p, c) < r; }

bool in_quatrefoil(vec2 p, vec2 c, float r) {
	float q = r * 0.5;
	return in_disc(p, c + vec2(q, 0.0), q) || in_disc(p, c - vec2(q, 0.0), q) || in_disc(p, c + vec2(0.0, q), q) || in_disc(p, c - vec2(0.0, q), q) || in_disc(p, c, q * 0.6);
}

void vertex() {
	VENUE_VERTEX
}

void fragment() {
	vec2 p = vec2((UV.x - 0.5) * size_m.x, (1.0 - UV.y) * size_m.y);
	float a = half_span;
	float apex = spring_h + sqrt(radius * radius - (radius - a) * (radius - a));
	bool opening = abs(p.x) < a && (p.y < spring_h || (in_disc(p, vec2(radius - a, spring_h), radius) && in_disc(p, vec2(a - radius, spring_h), radius)));
	float side = (size_m.x * 0.5 + a) * 0.5;   // the spandrel's middle, left and right of the arch
	bool rosette = in_disc(abs(p) * vec2(1.0, 0.0) + vec2(0.0, p.y), vec2(side, apex - 0.15), (size_m.x * 0.5 - a) * 0.32)
		|| in_quatrefoil(p, vec2(0.0, apex + (size_m.y - apex) * 0.45), min(0.32, (size_m.y - apex) * 0.3));
	if (opening || rosette) {
		discard;
	}
	ALBEDO = venue_albedo(UV, v_pos, v_nrm) * venue_light(UV2, v_pos, v_nrm);
}
