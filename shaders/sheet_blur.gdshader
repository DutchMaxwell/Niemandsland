shader_type canvas_item;
// The menu's scrim over a blurred, dimmed copy of the screen behind it (mockups 05, 08, 09: .blurred = blur 14 px,
// brightness 0.62, saturate 0.9, then the scrim). The rect's alpha runs 0 -> scrim_alpha as the scrim fades in, so
// the blur fades in with it.
uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap;
uniform float scrim_alpha = 0.66;

void fragment() {
	// 14 px at 1080 lines, at any window size; the mip chain is a gaussian pyramid, four taps smooth its steps.
	float lod = log2(max(1.0, 14.0 / (1080.0 * SCREEN_PIXEL_SIZE.y)));
	vec2 step = SCREEN_PIXEL_SIZE * exp2(lod) * 0.5;
	vec3 back = (textureLod(screen, SCREEN_UV + vec2(step.x, step.y), lod).rgb
		+ textureLod(screen, SCREEN_UV + vec2(-step.x, step.y), lod).rgb
		+ textureLod(screen, SCREEN_UV + vec2(step.x, -step.y), lod).rgb
		+ textureLod(screen, SCREEN_UV - step, lod).rgb) * 0.25 * 0.62;
	back = mix(vec3(dot(back, vec3(0.2126, 0.7152, 0.0722))), back, 0.9);
	COLOR = vec4(mix(back, COLOR.rgb, scrim_alpha), clamp(COLOR.a / scrim_alpha, 0.0, 1.0));
}
