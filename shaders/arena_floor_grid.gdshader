shader_type spatial;
render_mode cull_back, depth_draw_opaque;

// Bright Sunlit Colosseum Stone Floor + Central Arena Rings + Wall-Splat Danger Boundary

uniform float arena_radius : hint_range(4.0, 30.0) = 13.5;
uniform vec4 stone_light : source_color = vec4(0.84, 0.80, 0.72, 1.0);
uniform vec4 stone_dark : source_color = vec4(0.72, 0.67, 0.59, 1.0);
uniform vec4 grout_color : source_color = vec4(0.46, 0.43, 0.39, 1.0);
uniform vec4 ring_gold_color : source_color = vec4(0.78, 0.63, 0.34, 1.0);
uniform vec4 ring_slate_color : source_color = vec4(0.36, 0.39, 0.44, 1.0);
uniform vec4 wall_zone_color : source_color = vec4(0.78, 0.31, 0.22, 1.0);
uniform vec4 wall_accent_color : source_color = vec4(0.92, 0.78, 0.52, 1.0);

varying vec3 v_world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 xz = v_world_pos.xz;
	float r = length(xz);
	float angle = atan(xz.y, xz.x) + PI;

	// Concentric masonry rings with staggered radial stone blocks
	float ring_width = 1.35;
	float ring_idx = floor(r / ring_width);
	float ring_local = fract(r / ring_width);

	float seg_count = max(8.0, floor((ring_idx + 1.0) * 6.0));
	float stagger = mod(ring_idx, 2.0) * 0.5;
	float seg_f = (angle / TAU) * seg_count + stagger;
	float seg_idx = floor(seg_f);
	float seg_local = fract(seg_f);

	// Crisp masonry grout lines (scaled by circumference so width stays uniform)
	float radial_grout = 1.0 - (smoothstep(0.0, 0.032, ring_local) * smoothstep(0.0, 0.032, 1.0 - ring_local));
	float arc_thick = clamp(0.035 / max(r * 0.16, 0.35), 0.008, 0.05);
	float seg_grout = 1.0 - (smoothstep(0.0, arc_thick, seg_local) * smoothstep(0.0, arc_thick, 1.0 - seg_local));
	float grout = clamp(max(radial_grout, seg_grout), 0.0, 1.0);

	// Per-block warm limestone tonal variety + fine grain
	float block_rnd = hash21(vec2(ring_idx, seg_idx));
	float micro_grain = hash21(floor(xz * 10.0)) * 0.05 - 0.025;
	vec3 stone_col = mix(stone_dark.rgb, stone_light.rgb, block_rnd * 0.78 + 0.18) + micro_grain;
	stone_col = mix(stone_col, grout_color.rgb, grout * 0.65);

	// Central arena medallion & sparring rings
	float center_disc = 1.0 - smoothstep(0.32, 0.38, r);
	float inner_ring = smoothstep(2.42, 2.48, r) * (1.0 - smoothstep(2.74, 2.80, r));
	float mid_ring = smoothstep(6.25, 6.32, r) * (1.0 - smoothstep(6.52, 6.59, r));
	float cross_axis = (1.0 - smoothstep(0.06, 0.10, min(abs(xz.x), abs(xz.y)))) * smoothstep(0.45, 0.55, r) * (1.0 - smoothstep(2.45, 2.52, r));

	float gold_inlay = clamp(max(max(center_disc, inner_ring), cross_axis), 0.0, 1.0);
	stone_col = mix(stone_col, ring_gold_color.rgb, gold_inlay * 0.82);
	stone_col = mix(stone_col, ring_slate_color.rgb, mid_ring * 0.65);

	// Outer Wall-Splat Danger Boundary (12.4m .. 13.5m)
	float danger_inner = arena_radius - 1.15;
	float danger_band = smoothstep(danger_inner - 0.06, danger_inner + 0.06, r);
	float danger_border = smoothstep(danger_inner - 0.14, danger_inner - 0.08, r) * (1.0 - smoothstep(danger_inner + 0.08, danger_inner + 0.14, r));

	// Stylized alternating warning chevron blocks around outer rim
	float warn_seg = step(0.45, fract((angle / TAU) * 32.0));
	vec3 danger_col = mix(wall_zone_color.rgb, stone_dark.rgb * 0.82, warn_seg * 0.45);
	stone_col = mix(stone_col, danger_col, danger_band * 0.78);
	stone_col = mix(stone_col, wall_accent_color.rgb, danger_border * 0.9);

	ALBEDO = stone_col;
	METALLIC = gold_inlay * 0.28 + danger_border * 0.18;
	ROUGHNESS = clamp(0.82 - gold_inlay * 0.32 + grout * 0.12 - block_rnd * 0.06, 0.42, 0.94);
	SPECULAR = 0.22;
}
