shader_type spatial;
render_mode cull_front, unshaded, shadows_disabled, depth_draw_opaque;

// Distance-Compensated Inverted-Hull Dark Ink Anime Outline (VRoid Closeup & Arena Safe)

uniform vec4 outline_color : source_color = vec4(0.055, 0.042, 0.078, 1.0);
uniform float outline_width : hint_range(0.0, 0.04, 0.0001) = 0.0022;
uniform float reference_distance : hint_range(1.0, 25.0) = 4.5;
uniform float distance_falloff : hint_range(0.0, 1.0) = 0.68;
uniform float min_width_scale : hint_range(0.2, 1.5) = 0.55;
uniform float max_width_scale : hint_range(1.0, 4.0) = 2.4;
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform vec4 hit_flash_outline : source_color = vec4(0.95, 0.42, 0.18, 1.0);

void vertex() {
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dist = clamp(distance(CAMERA_POSITION_WORLD, world_pos), 1.5, 14.0);
	float dist_ratio = dist / max(reference_distance, 0.5);
	float comp = clamp(pow(dist_ratio, distance_falloff), min_width_scale, max_width_scale);
	float n_len = length(NORMAL);
	vec3 extrude_dir = n_len > 0.0001 ? (NORMAL / n_len) : vec3(0.0, 1.0, 0.0);
	VERTEX += extrude_dir * (outline_width * comp);
}

void fragment() {
	ALBEDO = mix(outline_color.rgb, hit_flash_outline.rgb, hit_flash * 0.85);
}
