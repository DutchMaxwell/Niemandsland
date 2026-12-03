shader_type spatial;
// (tiefwerk_*: the boardgen shader family of the look path class, tools/ci_look_paths.txt) The floor round a generated board's table (BoardgenSetting): the setting's tone with a faint mottle, darkening into the night
// over its outer half so its edge is never seen. Display only.
#include "res://shaders/tiefwerk_noise.gdshaderinc"

uniform vec3 tone : source_color = vec3(0.09);
uniform float half_size = 60.0;   // metres: the plane's half size
varying vec2 lp;

void vertex() {
	lp = VERTEX.xz;
}

void fragment() {
	float mottle = mix(0.8, 1.15, fbm(lp * 0.6));
	float fade = 1.0 - smoothstep(0.15, 0.6, length(lp) / half_size);
	ALBEDO = tone * mottle * fade;
	ROUGHNESS = 0.85;
}
