// The foundry vault's pierced iron screen: one quad per bay, from the floor to the cap beam. The pointed arch opening, the rose's
// cusped quatrefoil in the tympanum over it and the small cinquefoils beside it and in the spandrels are cut out (discard): the dark
// alcove shows through. Where they sit comes from the vault script's tympanum layout (the rings that mould them use the same numbers).
// Unshaded like every venue surface; the room's light comes baked later.
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://shaders/venue_common.gdshaderinc"
VENUE_VARYINGS

uniform vec2 size_m = vec2(2.0, 5.0);   // the quad: width, height (from the floor)
uniform float half_span = 0.8;          // the opening's half width
uniform float spring_h = 2.2;           // the springing height over the floor
uniform float radius = 1.6;             // the arcs' radius (>= half_span: pointed)
uniform float rose_r = 0.46;            // the rose window over the arch
uniform float rose_gap = 0.1;           // between the apex and the rose's ring
uniform vec3 rose_glow = vec3(0.0);     // what the tympanum's piercings show, independent of the lit alcove behind (black: cut out instead)
uniform vec3 foil = vec3(0.0);          // a cinquefoil each side of the opening's apex: x from the centre, y, radius (0: none)
uniform vec3 corner = vec3(0.0);        // a cinquefoil in each upper spandrel, outside the tympanum's frame

bool in_disc(vec2 p, vec2 c, float r) { return distance(p, c) < r; }

// A cusped foil of `lobes` round lobes inside radius r (the lobes overlap, their meeting points are the cusps), lobes up/down/left/right.
bool in_foil(vec2 p, vec2 c, float r, float lobes, float lobe) {
	vec2 d = p - c;
	float seg = 6.2831853 / lobes;
	float ang = mod(atan(d.y, d.x) - 1.5707963 + seg * 0.5, seg) - seg * 0.5;
	vec2 q = vec2(cos(ang), sin(ang)) * length(d);
	return length(d) < r * (1.0 - lobe) * 0.55 || distance(q, vec2(r * (1.0 - lobe), 0.0)) < r * lobe;
}

void vertex() {
	VENUE_VERTEX
}

void fragment() {
	vec2 p = vec2((UV.x - 0.5) * size_m.x, (1.0 - UV.y) * size_m.y);
	float a = half_span;
	float apex = spring_h + sqrt(radius * radius - (radius - a) * (radius - a));
	bool opening = abs(p.x) < a && (p.y < spring_h || (in_disc(p, vec2(radius - a, spring_h), radius) && in_disc(p, vec2(a - radius, spring_h), radius)));
	vec2 rc = vec2(0.0, apex + rose_gap + rose_r);   // the rose window: a cusped quatrefoil inside a moulded iron ring
	vec2 rp = p - rc;
	bool band = in_foil(p, rc, rose_r * 0.72, 4.0, 0.42);
	vec2 m = vec2(abs(p.x), p.y);
	bool foils = (foil.z > 0.04 && in_foil(m, foil.xy, foil.z, 5.0, 0.38)) || (corner.z > 0.04 && in_foil(m, corner.xy, corner.z, 5.0, 0.38));
	if ((band || foils) && dot(rose_glow, vec3(1.0)) > 0.0) {   // a little lighter in the middle, fading towards the ring
		ALBEDO = rose_glow * mix(1.0, 0.55, smoothstep(0.0, rose_r, length(rp)));
	} else {
		if (opening || band || foils) {
			discard;
		}
		ALBEDO = venue_albedo(UV, v_pos, v_nrm) * venue_light(UV2, v_pos, v_nrm);
	}
}
