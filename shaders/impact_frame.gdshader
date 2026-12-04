shader_type canvas_item;
render_mode unshaded;

// 1-2 Frame High-Contrast Sakuga B&W Impact Frame + Radial Manga Speedlines (Godot 4.7)

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float contrast_threshold : hint_range(0.08, 0.92) = 0.45;
uniform float invert_polarity : hint_range(0.0, 1.0) = 0.0;
uniform vec2 focus_uv = vec2(0.5, 0.5);
uniform float speedline_density : hint_range(16.0, 180.0) = 76.0;
uniform float speedline_inner_radius : hint_range(0.05, 0.6) = 0.22;
uniform float speedline_strength : hint_range(0.0, 1.0) = 0.88;
uniform vec4 accent_color : source_color = vec4(0.95, 0.12, 0.18, 1.0);
uniform float accent_mix : hint_range(0.0, 0.6) = 0.16;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

void fragment() {
	vec3 src = texture(screen_tex, SCREEN_UV).rgb;
	float lum = dot(src, vec3(0.299, 0.587, 0.114));

	// Hard ink posterization
	float bw = smoothstep(contrast_threshold - 0.035, contrast_threshold + 0.035, lum);
	bw = mix(bw, 1.0 - bw, invert_polarity);
	vec3 ink_col = vec3(bw);

	// Subtle sakuga accent highlight along the luminance contour
	float contour = exp(-pow((lum - contrast_threshold) * 16.0, 2.0));
	ink_col = mix(ink_col, accent_color.rgb, contour * accent_mix);

	// Aspect-corrected radial manga speedlines centered on the impact screen UV
	float aspect_x = SCREEN_PIXEL_SIZE.y / max(SCREEN_PIXEL_SIZE.x, 0.00001);
	vec2 delta = (SCREEN_UV - focus_uv) * vec2(aspect_x, 1.0);
	float dist = length(delta);
	float angle = atan(delta.y, delta.x) + PI;

	float sector_f = (angle / TAU) * speedline_density;
	float sector_id = floor(sector_f);
	float sector_local = abs(fract(sector_f) - 0.5) * 2.0;

	float rnd_start = hash11(sector_id * 1.73 + invert_polarity * 19.0);
	float rnd_thick = hash11(sector_id * 3.17 + 7.0);

	float line_start = speedline_inner_radius + rnd_start * 0.30;
	float radial_mask = smoothstep(line_start, line_start + 0.16, dist);
	float width_thresh = mix(0.18, 0.62, rnd_thick) * smoothstep(line_start, 1.05, dist);
	float line_hit = (1.0 - smoothstep(width_thresh - 0.04, width_thresh + 0.02, sector_local)) * radial_mask;

	// Speedlines stamp in contrasting ink polarity (black lines on white frame, white lines on black frame)
	vec3 line_ink = vec3(mix(0.03, 0.98, invert_polarity));
	ink_col = mix(ink_col, line_ink, line_hit * speedline_strength);

	vec3 final_rgb = mix(src, ink_col, intensity);
	COLOR = vec4(final_rgb, clamp(intensity, 0.0, 1.0));
}
