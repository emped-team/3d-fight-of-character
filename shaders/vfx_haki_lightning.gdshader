shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_opaque;

// Conqueror's Haki Black-Crimson Lightning (Pure Pitch-Black Core + Intense Crimson Rim + Alpha Scissor)

uniform vec4 core_color : source_color = vec4(0.012, 0.006, 0.016, 1.0);
uniform vec4 rim_color : source_color = vec4(0.98, 0.04, 0.10, 1.0);
uniform float emission_strength : hint_range(1.0, 6.0) = 2.6;
uniform float progress : hint_range(0.0, 1.0) = 0.35;
uniform float bolt_thickness : hint_range(0.04, 0.42) = 0.165;
uniform float core_ratio : hint_range(0.25, 0.85) = 0.58;
uniform float bolt_jaggedness : hint_range(0.02, 0.35) = 0.155;
uniform float bolt_frequency : hint_range(4.0, 28.0) = 11.0;
uniform float flicker_fps : hint_range(6.0, 30.0) = 16.0;
uniform float seed : hint_range(0.0, 100.0) = 1.0;
uniform float alpha_cutout : hint_range(0.1, 0.9) = 0.5;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

float jagged_wave(float x, float freq, float t_seed) {
	float s = x * freq;
	float idx = floor(s);
	float f = fract(s);
	float a = hash11(idx + t_seed) * 2.0 - 1.0;
	float b = hash11(idx + 1.0 + t_seed) * 2.0 - 1.0;
	// Linear piecewise segments create sharp anime lightning corners
	return mix(a, b, f);
}

void fragment() {
	float step_t = floor(TIME * flicker_fps) * 1.37 + seed * 17.13;

	// Two-octave jagged anime lightning centerline
	float j1 = jagged_wave(UV.x, bolt_frequency, step_t);
	float j2 = jagged_wave(UV.x, bolt_frequency * 2.3, step_t + 41.7) * 0.42;
	float taper = sin(clamp(UV.x, 0.0, 1.0) * PI);
	float center_y = 0.5 + (j1 + j2) * bolt_jaggedness * taper;

	// Variable stroke thickness along bolt + shrink-out on progress > 0.65
	float life_scale = smoothstep(0.0, 0.12, progress) * (1.0 - smoothstep(0.62, 1.0, progress));
	float width_knot = 0.72 + 0.55 * hash11(floor(UV.x * bolt_frequency * 1.5) + step_t * 0.5);
	float outer_half = bolt_thickness * taper * width_knot * life_scale;
	float core_half = outer_half * core_ratio;

	float dist_center = abs(UV.y - center_y);

	// Razor-sharp alpha mask cut cleanly via ALPHA_SCISSOR_THRESHOLD
	float outer_mask = 1.0 - smoothstep(outer_half - 0.012, outer_half + 0.012, dist_center);
	float core_mask = 1.0 - smoothstep(core_half - 0.008, core_half + 0.008, dist_center);

	// Pure black core with zero emission, bordered by intense crimson HDR rim
	vec3 final_albedo = mix(rim_color.rgb, core_color.rgb, core_mask);
	vec3 final_emission = rim_color.rgb * (emission_strength * (1.0 - core_mask));

	ALBEDO = final_albedo;
	EMISSION = final_emission;
	ALPHA = outer_mask;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutout;
}
