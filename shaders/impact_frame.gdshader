shader_type canvas_item;
render_mode unshaded;

// 1-2 Frame High-Contrast Sakuga B&W Impact Frame + Radial Manga Speedlines (Godot 4.7)
// Preserves BOTH attacker & victim silhouettes via 3x3 Sobel luminance+color edges and
// chroma foreground separation, with zero shadow checkerboard/dither artifacts and a
// clean central engagement window free of speedlines.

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
	vec3 luma_w = vec3(0.299, 0.587, 0.114);

	// 3x3 multi-channel neighborhood for Sobel luminance+color edges and noise-free posterization
	vec2 px = SCREEN_PIXEL_SIZE * 1.45;
	vec3 tl = texture(screen_tex, SCREEN_UV + vec2(-px.x, -px.y)).rgb;
	vec3 tc = texture(screen_tex, SCREEN_UV + vec2(0.0, -px.y)).rgb;
	vec3 tr = texture(screen_tex, SCREEN_UV + vec2(px.x, -px.y)).rgb;
	vec3 ml = texture(screen_tex, SCREEN_UV + vec2(-px.x, 0.0)).rgb;
	vec3 mc = src;
	vec3 mr = texture(screen_tex, SCREEN_UV + vec2(px.x, 0.0)).rgb;
	vec3 bl = texture(screen_tex, SCREEN_UV + vec2(-px.x, px.y)).rgb;
	vec3 bc = texture(screen_tex, SCREEN_UV + vec2(0.0, px.y)).rgb;
	vec3 br = texture(screen_tex, SCREEN_UV + vec2(px.x, px.y)).rgb;

	// Gaussian-smoothed sample removes floor micro-grain / shadow-texel checkerboard noise
	vec3 src_smooth = (tl + tr + bl + br + 2.0 * (tc + ml + mr + bc) + 4.0 * mc) * 0.0625;
	float lum_smooth = dot(src_smooth, luma_w);

	// 3x3 Sobel luminance + RGB color edge detector (recovers every fighter outline & internal line)
	vec3 gx = -tl - 2.0 * ml - bl + tr + 2.0 * mr + br;
	vec3 gy = -tl - 2.0 * tc - tr + bl + 2.0 * bc + br;
	float edge_lum = length(vec2(dot(gx, luma_w), dot(gy, luma_w)));
	float edge_col = sqrt(dot(gx, gx) + dot(gy, gy)) * 0.65;
	float edge_raw = max(edge_lum, edge_col);

	// Color saturation & channel hue cues for separating characters from low-sat limestone arena
	float cmax = max(src_smooth.r, max(src_smooth.g, src_smooth.b));
	float cmin = min(src_smooth.r, min(src_smooth.g, src_smooth.b));
	float sat = (cmax - cmin) / max(cmax, 0.0001);

	// Detect cool-blue floor cast shadow (b >> r, mid-low lum) so ZERO shadow checkerboard ever leaks
	float is_floor_shadow_raw = smoothstep(0.095, 0.145, src_smooth.b - src_smooth.r)
		* smoothstep(0.21, 0.27, lum_smooth)
		* (1.0 - smoothstep(0.49, 0.545, lum_smooth));

	// Suppress faint floor tile grout & cast-shadow boundary outlines so the arena stays clean pitch-black
	float min_lum_3x3 = min(min(min(dot(tl, luma_w), dot(tr, luma_w)), min(dot(bl, luma_w), dot(br, luma_w))),
		min(min(dot(tc, luma_w), dot(bc, luma_w)), min(dot(ml, luma_w), dot(mr, luma_w))));
	float max_lum_3x3 = max(max(max(dot(tl, luma_w), dot(tr, luma_w)), max(dot(bl, luma_w), dot(br, luma_w))),
		max(max(dot(tc, luma_w), dot(bc, luma_w)), max(dot(ml, luma_w), dot(mr, luma_w))));
	// True fighter outlines have a dark ink core (<0.26) or strong warm/vivid chroma; sunlit floor grout sits in [0.46..0.78]
	float is_floor_grout_zone = (1.0 - smoothstep(0.06, 0.14, sat))
		* smoothstep(0.45, 0.55, min_lum_3x3)
		* (1.0 - smoothstep(0.76, 0.81, max_lum_3x3));
	// Sunlit-stone to cool-shadow floor transition across all 8 neighbors (darkest >= 0.28 & cool blue-tinted)
	vec3 d_a = (dot(ml, luma_w) < dot(mr, luma_w)) ? ml : mr;
	vec3 d_b = (dot(tc, luma_w) < dot(bc, luma_w)) ? tc : bc;
	vec3 d_c = (dot(tl, luma_w) < dot(tr, luma_w)) ? tl : tr;
	vec3 d_d = (dot(bl, luma_w) < dot(br, luma_w)) ? bl : br;
	vec3 d_ab = (dot(d_a, luma_w) < dot(d_b, luma_w)) ? d_a : d_b;
	vec3 d_cd = (dot(d_c, luma_w) < dot(d_d, luma_w)) ? d_c : d_d;
	vec3 darkest_nb = (dot(d_ab, luma_w) < dot(d_cd, luma_w)) ? d_ab : d_cd;
	float darkest_lum = dot(darkest_nb, luma_w);
	float is_shadow_border = smoothstep(0.085, 0.14, darkest_nb.b - darkest_nb.r)
		* smoothstep(0.24, 0.30, darkest_lum)
		* (1.0 - smoothstep(0.49, 0.55, darkest_lum))
		* (1.0 - smoothstep(0.77, 0.82, max_lum_3x3));

	float edge_lo = mix(0.28, 0.62, is_floor_grout_zone);
	float edge_hi = mix(0.56, 0.92, is_floor_grout_zone);
	float edge = smoothstep(edge_lo, edge_hi, edge_raw) * (1.0 - is_shadow_border * 0.96);

	float is_floor_shadow = is_floor_shadow_raw * (1.0 - edge);

	// Reject muted warm-tan arena floor medallion gold (g-b > r-g, mid-high lum, low edge)
	float is_floor_tan = smoothstep(0.05, 0.11, src_smooth.g - src_smooth.b)
		* (1.0 - smoothstep(0.09, 0.16, src_smooth.r - src_smooth.g))
		* smoothstep(0.50, 0.58, lum_smooth)
		* (1.0 - smoothstep(0.74, 0.79, lum_smooth))
		* (1.0 - edge);

	float bg_reject = clamp(max(is_floor_shadow, is_floor_tan), 0.0, 1.0);

	// Foreground character & combat VFX silhouette extraction:
	// 1. Deep ink darks (cloaks, dark pants, cel outlines, haki cracks) well below floor shadow luminance
	float dark_thresh = clamp(contrast_threshold - 0.15, 0.16, 0.33);
	float dark_fg = 1.0 - smoothstep(dark_thresh - 0.035, dark_thresh + 0.035, lum_smooth);

	// 2. Chromatic fighter body & VFX (skin, hair, sashes, martial pants, crimson/gold/cyan VFX: sat > 0.14)
	float sat_fg = smoothstep(0.14, 0.23, sat) * (1.0 - bg_reject);

	// 3. Peak sunlit fighter highlights & white shirts / HDR VFX cores above sunlit stone floor (~0.76)
	float bright_fg = smoothstep(0.775, 0.825, lum_smooth) * (1.0 - bg_reject);

	float fg_fill = clamp(max(dark_fg, max(sat_fg * 0.92, bright_fg * 0.88)), 0.0, 1.0);
	float fg_mask = clamp(max(fg_fill, edge), 0.0, 1.0);

	// Sakuga 2-frame polarity:
	// Frame 1 (invert_polarity = 1.0): stark pitch-black void + pure-white inverted silhouettes & razor lines
	// Frame 2 (invert_polarity = 0.0): stark bright paper + deep-black silhouettes + signature crimson/gold lines
	vec3 bg_ink = vec3(mix(0.95, 0.02, invert_polarity));
	vec3 fg_body_ink = vec3(mix(0.03, 0.94, invert_polarity));
	vec3 fg_dark_accent = vec3(mix(0.01, 0.99, invert_polarity));

	// Keep subtle internal light/dark sculpting inside characters so faces, muscles, folds read cleanly
	float internal_shade = smoothstep(0.28, 0.72, lum_smooth);
	vec3 fighter_tone = mix(fg_dark_accent, fg_body_ink, internal_shade * 0.35);

	vec3 ink_col = mix(bg_ink, fighter_tone, fg_fill);

	// Vivid Sobel character outlines & internal cel lines:
	// Pure blazing white on Frame 1 inversion; high-impact signature accent/white blend on Frame 2
	vec3 edge_frame1 = mix(vec3(1.0), accent_color.rgb, accent_mix * 0.32);
	vec3 edge_frame2 = mix(accent_color.rgb, vec3(1.0), 0.28);
	vec3 edge_col_final = mix(edge_frame2, edge_frame1, invert_polarity);
	ink_col = mix(ink_col, edge_col_final, edge);

	// Subtle sakuga signature color rim along high-chroma VFX & contour edges (zero floor tint)
	float vivid_vfx = smoothstep(0.38, 0.62, sat) * (1.0 - bg_reject);
	ink_col = mix(ink_col, accent_color.rgb, vivid_vfx * accent_mix * mix(0.95, 0.42, invert_polarity));

	// Aspect-corrected radial manga speedlines with guaranteed clean central combat window (dist < 0.42)
	float aspect_x = SCREEN_PIXEL_SIZE.y / max(SCREEN_PIXEL_SIZE.x, 0.00001);
	vec2 delta = (SCREEN_UV - focus_uv) * vec2(aspect_x, 1.0);
	float dist = length(delta);
	float dist_from_center = length((SCREEN_UV - vec2(0.5, 0.5)) * vec2(aspect_x, 1.0));
	float angle = atan(delta.y, delta.x) + PI;

	float sector_f = (angle / TAU) * speedline_density;
	float sector_id = floor(sector_f);
	float sector_local = abs(fract(sector_f) - 0.5) * 2.0;

	float rnd_start = hash11(sector_id * 1.73 + invert_polarity * 19.0);
	float rnd_thick = hash11(sector_id * 3.17 + 7.0);

	float clean_inner = max(speedline_inner_radius, 0.42);
	float line_start = clean_inner + rnd_start * 0.22;
	float center_window = smoothstep(0.42, 0.54, min(dist, dist_from_center));
	float radial_mask = smoothstep(line_start, line_start + 0.14, dist) * center_window;
	float width_thresh = mix(0.10, 0.44, rnd_thick) * smoothstep(line_start, 1.05, dist);
	float line_hit = (1.0 - smoothstep(width_thresh - 0.035, width_thresh + 0.02, sector_local)) * radial_mask;
	// Never let speedlines cut across fighter silhouettes or Sobel character outlines
	line_hit *= (1.0 - fg_mask * 0.94);

	vec3 line_ink = vec3(mix(0.03, 0.98, invert_polarity));
	ink_col = mix(ink_col, line_ink, line_hit * speedline_strength);

	vec3 final_rgb = mix(src, ink_col, intensity);
	COLOR = vec4(final_rgb, clamp(intensity, 0.0, 1.0));
}
