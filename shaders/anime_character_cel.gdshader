shader_type spatial;
render_mode cull_back, depth_draw_opaque;

// PC Forward+ High-Craft 3-Band Anime Cel Shader
// surface_type: 0 = Cloth, 1 = Skin (SSS terminator), 2 = Hair (Angel-Ring), 3 = Metal

group_uniforms Base;
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform int surface_type : hint_range(0, 3) = 0;
uniform float face_smooth_bias : hint_range(0.0, 1.0) = 0.0;

group_uniforms CelShading;
uniform float shadow_threshold : hint_range(0.05, 0.85) = 0.45;
uniform float mid_threshold : hint_range(0.15, 0.95) = 0.74;
uniform float band_feather : hint_range(0.002, 0.15) = 0.018;
uniform vec4 shadow_tint : source_color = vec4(0.30, 0.27, 0.50, 1.0);
uniform vec4 mid_tint : source_color = vec4(0.70, 0.68, 0.82, 1.0);
uniform float shadow_lift : hint_range(0.02, 0.7) = 0.14;

group_uniforms SkinSSS;
uniform vec4 sss_color : source_color = vec4(0.95, 0.38, 0.28, 1.0);
uniform float sss_strength : hint_range(0.0, 1.0) = 0.42;
uniform float sss_width : hint_range(0.02, 0.25) = 0.085;

group_uniforms HairAngelRing;
uniform vec4 hair_ring_color : source_color = vec4(1.0, 0.96, 0.92, 1.0);
uniform float hair_ring_strength : hint_range(0.0, 1.5) = 0.65;
uniform float hair_ring_shift : hint_range(-0.6, 0.6) = 0.14;
uniform float hair_ring_power : hint_range(4.0, 96.0) = 32.0;
uniform float hair_ring_threshold : hint_range(0.2, 0.95) = 0.62;

group_uniforms MetalSpec;
uniform vec4 metal_spec_color : source_color = vec4(1.0, 0.97, 0.90, 1.0);
uniform float metal_spec_strength : hint_range(0.0, 2.0) = 0.95;
uniform float metal_shininess : hint_range(4.0, 128.0) = 36.0;

group_uniforms RimAndFeedback;
uniform vec4 rim_color : source_color = vec4(0.92, 0.96, 1.0, 1.0);
uniform float rim_strength : hint_range(0.0, 1.5) = 0.52;
uniform float rim_power : hint_range(1.0, 8.0) = 3.6;
uniform float rim_threshold : hint_range(0.15, 0.9) = 0.46;
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_strength : hint_range(0.0, 4.0) = 0.0;
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform vec4 hit_flash_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);

varying vec3 v_char_up_view;

void vertex() {
	// Pass character-up direction into view space for robust Hair Angel-Ring shading
	vec3 world_up = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	v_char_up_view = normalize((VIEW_MATRIX * vec4(world_up, 0.0)).xyz);
}

void fragment() {
	vec3 tex_rgb = texture(albedo_texture, UV).rgb;
	vec3 base_albedo = tex_rgb * albedo_color.rgb;
	ALBEDO = mix(base_albedo, hit_flash_color.rgb, hit_flash * 0.72);

	if (surface_type == 3) {
		METALLIC = 0.78;
		ROUGHNESS = 0.24;
	} else if (surface_type == 2) {
		METALLIC = 0.04;
		ROUGHNESS = 0.44;
	} else if (surface_type == 1) {
		METALLIC = 0.0;
		ROUGHNESS = 0.66;
	} else {
		METALLIC = 0.0;
		ROUGHNESS = 0.84;
	}

	SPECULAR = 0.25;
	EMISSION = emission_color.rgb * emission_strength + hit_flash_color.rgb * (hit_flash * 1.15);
}

void light() {
	float ndl = dot(NORMAL, LIGHT);

	// Smooth anime face normal bias softens nose/cheek self-shadow harshness without flattening form
	float ndl_biased = mix(ndl, clamp(ndl * 0.72 + 0.24, -1.0, 1.0), face_smooth_bias);
	float atten = mix(ATTENUATION, mix(ATTENUATION, 1.0, 0.28), face_smooth_bias);
	float shade = clamp((ndl_biased * 0.5 + 0.5), 0.0, 1.0) * atten;

	// Skin gets slightly gentler terminator feather; cloth/metal stay razor-crisp
	float feather = band_feather * (surface_type == 1 ? 1.85 : 1.0);
	float band_mid = smoothstep(shadow_threshold - feather, shadow_threshold + feather, shade);
	float band_hi = smoothstep(mid_threshold - feather, mid_threshold + feather, shade);

	// 3-band artistic shadow hue shift (deep cool shadow -> mid tint -> clean lit)
	vec3 band_tint = mix(shadow_tint.rgb, mid_tint.rgb, band_mid);
	band_tint = mix(band_tint, vec3(1.0), band_hi);

	// Skin subsurface scatter warm glow right on the shadow terminator
	if (surface_type == 1) {
		float sss_dist = (shade - shadow_threshold) / max(sss_width, 0.01);
		float sss_term = exp(-(sss_dist * sss_dist));
		band_tint += sss_color.rgb * (sss_term * sss_strength * (1.0 - band_hi * 0.65));
	}

	// Preserve clean artistic shadow value on directional sun while respecting point-light falloff
	float lit_floor = LIGHT_IS_DIRECTIONAL ? shadow_lift : 0.0;
	float intensity = mix(lit_floor, 1.0, max(band_mid * 0.72, band_hi));
	vec3 light_radiance = LIGHT_COLOR / PI;
	DIFFUSE_LIGHT += light_radiance * band_tint * intensity;

	vec3 half_vec = normalize(LIGHT + VIEW);
	float light_vis = smoothstep(-0.15, 0.35, ndl_biased) * max(atten, 0.15);

	// Hair Angel-Ring anisotropic halo
	if (surface_type == 2) {
		vec3 tangent_hair = normalize(v_char_up_view - NORMAL * dot(v_char_up_view, NORMAL) + vec3(0.0001));
		vec3 shifted_t = normalize(tangent_hair + NORMAL * hair_ring_shift);
		float t_dot_h = dot(shifted_t, half_vec);
		float sin_th = sqrt(max(0.0, 1.0 - t_dot_h * t_dot_h));
		float ring_raw = pow(sin_th, hair_ring_power);
		float ring_step = smoothstep(hair_ring_threshold - 0.08, hair_ring_threshold + 0.08, ring_raw);
		SPECULAR_LIGHT += light_radiance * hair_ring_color.rgb * (ring_step * hair_ring_strength * light_vis);
	}

	// Hard-stepped stylized metal specular
	if (surface_type == 3) {
		float ndh = max(dot(NORMAL, half_vec), 0.0);
		float spec_raw = pow(ndh, metal_shininess);
		float spec_hi = smoothstep(0.42, 0.48, spec_raw);
		float spec_mid = smoothstep(0.14, 0.20, spec_raw) * 0.35;
		SPECULAR_LIGHT += light_radiance * metal_spec_color.rgb * ((spec_hi + spec_mid) * metal_spec_strength * atten);
	}

	// Crisp anime Fresnel rim light
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), rim_power);
	float rim_step = smoothstep(rim_threshold - 0.07, rim_threshold + 0.07, fresnel);
	float rim_scale = (surface_type == 3 ? 1.25 : 1.0) * (1.0 - face_smooth_bias * 0.45);
	SPECULAR_LIGHT += light_radiance * rim_color.rgb * (rim_step * rim_strength * rim_scale * light_vis);
}
