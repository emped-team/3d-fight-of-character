shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;

// Sakuga Anime Crescent Blade Slash:
// Pitch-black / deep crimson ink inner core + blinding HDR crimson-white razor leading edge
// + directional speedline noise erosion + needle-sharp tip tapering + smooth alpha dissolve.

uniform vec4 core_color : source_color = vec4(1.0, 0.94, 0.92, 1.0);
uniform vec4 slash_color : source_color = vec4(0.92, 0.10, 0.18, 1.0);
uniform vec4 edge_color : source_color = vec4(0.03, 0.008, 0.02, 1.0);
uniform float progress : hint_range(0.0, 1.0) = 0.35;
uniform float emission_strength : hint_range(0.5, 6.0) = 2.65;
uniform float erosion_scale : hint_range(2.0, 24.0) = 9.5;
uniform float alpha_cutout : hint_range(0.05, 0.9) = 0.28;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void fragment() {
	// UV.x = arc sweep (0 tail -> 1 leading tip), UV.y = radial (0 inner wake -> 1 outer razor edge)
	float u = clamp(UV.x, 0.0, 1.0);
	float head_reveal = mix(0.30, 1.06, smoothstep(0.0, 0.22, progress));
	float tail_dissolve = smoothstep(0.24, 1.0, progress);
	float life_fade = 1.0 - smoothstep(0.72, 1.0, progress);

	float head_mask = 1.0 - smoothstep(head_reveal - 0.12, head_reveal + 0.02, u);
	float tail_mask = smoothstep(tail_dissolve - 0.18, tail_dissolve + 0.12, u);

	// Razor-tapered anime crescent silhouette: needle-sharp tail & leading tip, peak near leading third
	float arc_sin = sin(u * PI);
	float tip_taper = clamp(pow(arc_sin, 1.35) * mix(0.32, 1.18, smoothstep(0.0, 0.72, u)), 0.0, 1.0);

	// Hook outer boundary inward slightly at tips so both ends converge to true blade points
	float outer_bound = 0.985 - pow(1.0 - arc_sin, 2.2) * 0.14;
	float blade_width = tip_taper * 0.68 * (1.0 - tail_dissolve * 0.52);
	float inner_bound = clamp(outer_bound - blade_width, 0.08, outer_bound - 0.015);
	float radial = clamp((UV.y - inner_bound) / max(outer_bound - inner_bound, 0.02), 0.0, 1.0);

	// Directional anime speedline streaks stretched along the sweep arc (UV.x) and split radially (UV.y)
	vec2 streak_uv1 = vec2(u * 2.6 - progress * 4.8, UV.y * (erosion_scale * 2.4));
	vec2 streak_uv2 = vec2(u * 5.8 - progress * 8.2, UV.y * (erosion_scale * 4.8) + 3.1);
	float s1 = value_noise(streak_uv1);
	float s2 = value_noise(streak_uv2);
	float speedlines = s1 * 0.62 + s2 * 0.38;
	float tear_noise = value_noise(vec2(u * erosion_scale * 0.9 - progress * 3.5, UV.y * erosion_scale * 1.1));

	// Erode trailing inner wake into wispy speedline ribbons while keeping the outer razor solid
	float erode_thresh = alpha_cutout + tail_dissolve * 0.40 - radial * 0.44;
	float streak_carve = smoothstep(erode_thresh, erode_thresh + 0.24, speedlines * 0.76 + tear_noise * 0.24 + radial * 0.42);
	float outer_edge_mask = 1.0 - smoothstep(outer_bound - 0.018, outer_bound + 0.012, UV.y);
	float inner_edge_mask = smoothstep(inner_bound - 0.02, inner_bound + 0.14 * tip_taper + 0.02, UV.y);
	float silhouette = outer_edge_mask * inner_edge_mask * mix(streak_carve, 1.0, smoothstep(0.72, 0.92, radial));

	// 3 high-contrast sakuga zones: deep pitch-black/oxblood ink core -> vivid crimson -> HDR white-hot razor edge
	vec3 ink_core = mix(edge_color.rgb, slash_color.rgb * 0.26, smoothstep(0.36, 0.82, speedlines));
	float crimson_band = smoothstep(0.52, 0.82, radial + (speedlines - 0.5) * 0.20);
	float razor_edge = smoothstep(0.83, 0.96, radial) * outer_edge_mask;

	vec3 col = mix(ink_core, slash_color.rgb * 1.12, crimson_band);
	col = mix(col, core_color.rgb, razor_edge);

	// Keep inner core dark/ominous; bloom ONLY the outer crimson rim & razor-sharp white-hot blade tip
	float hdr_gain = mix(0.14, emission_strength * 0.95, crimson_band);
	hdr_gain = mix(hdr_gain, emission_strength * 2.15, razor_edge);

	float alpha = clamp(silhouette * head_mask * tail_mask * life_fade * smoothstep(0.0, 0.10, tip_taper), 0.0, 1.0);
	ALBEDO = col;
	EMISSION = col * hdr_gain * (0.76 + 0.24 * speedlines);
	ALPHA = alpha * mix(0.92, 1.0, razor_edge);
}
