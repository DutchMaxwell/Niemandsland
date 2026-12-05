// The watchman's inn's leaded windows: diamond panes of cool moonlit glass between dark lead cames,
// a mullion down the middle. Unshaded and fog-free like every venue surface; the panes stay dim (the board reads first).
shader_type spatial;
render_mode unshaded, fog_disabled;

uniform vec3 glass : source_color = vec3(0.09, 0.13, 0.2);
uniform vec3 lead : source_color = vec3(0.02, 0.02, 0.025);
uniform vec2 size_m = vec2(0.9, 1.1);
uniform float diamond_m = 0.12;   // a pane's width

void fragment() {
	vec2 p = vec2(UV.x * size_m.x, (1.0 - UV.y) * size_m.y) / diamond_m;
	vec2 d = vec2(p.x + p.y, p.x - p.y);   // the diamond grid: two diagonal line families
	float came = min(abs(fract(d.x) - 0.5), abs(fract(d.y) - 0.5));
	float mullion = abs(UV.x - 0.5) * size_m.x;
	float frame = min(min(UV.x, 1.0 - UV.x) * size_m.x, min(UV.y, 1.0 - UV.y) * size_m.y);
	float transom = abs(UV.y - 0.42) * size_m.y;
	bool dark = came > 0.40 || mullion < 0.03 || transom < 0.025 || frame < 0.04;   // cames thick enough to read from the door
	float moon = 0.8 + 0.4 * (1.0 - UV.y);   // a little brighter at the top
	ALBEDO = dark ? lead : glass * moon;
}
