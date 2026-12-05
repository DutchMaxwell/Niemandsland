// A faint shaft of light from a window or louvre into a venue: additive, fading along its
// length and at its edges, no depth write. Cheap stand-in for a volumetric beam; kept dim so the board stays the brightest thing.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform vec3 colour : source_color = vec3(0.35, 0.45, 0.38);
uniform float strength = 0.12;

void fragment() {
	float along = 1.0 - UV.y;
	float edge = smoothstep(0.0, 0.25, UV.x) * smoothstep(1.0, 0.75, UV.x);
	ALBEDO = colour * strength * along * edge;
}
