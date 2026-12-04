shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// PC Forward+ High-Craft Anime Character Cel Shader (VRoid & Commercial Anime Fighter Grade)
// surface_type:
//   0 = ANIME_SKIN  (warm peach/terracotta SSS shadow ramp + smooth face normal bias)
//   1 = CLOTH       (clean 2-band anime cel shading + subtle fabric rim light)
//   2 = ANIME_HAIR  (Kajiya-Kay dual-lobe anime angel-ring specular band)
//   3 = METAL       (sharp steel/brass stepped specular highlights)
//   4 = ANIME_EYE   (clear, smear-free iris/sclera/highlight/lash/brow/mouth rendering)

group_uniforms Base;
uniform sampler2D albedo_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform int surface_type : hint_range(0, 4) = 0;
uniform float face_smooth_bias : hint_range(0.0, 1.0) = 0.0;
uniform float alpha_scissor_threshold : hint_range(0.0, 1.0) = 0.0;

group_uniforms CelShading;
uniform float shadow_threshold : hint_range(0.05, 0.85) = 0.45;
uniform float mid_threshold : hint_range(0.15, 0.95) = 0.74;
uniform float band_feather : hint_range(0.002, 0.15) = 0.018;
uniform vec4 shadow_tint : source_color = vec4(0.30, 0.27, 0.50, 1.0);
uniform vec4 mid_tint : source_color = vec4(0.70, 0.68, 0.82, 1.0);
uniform float shadow_lift : hint_range(0.02, 0.7) = 0.14;

group_uniforms SkinSSS;
uniform vec4 skin_shadow_tint : source_color = vec4(0.78, 0.50, 0.44, 1.0);
uniform vec4 sss_color : source_color = vec4(0.95, 0.38, 0.28, 1.0);
uniform float sss_strength : hint_range(0.0, 1.0) = 0.42;
uniform float sss_width : hint_range(0.02, 0.25) = 0.085;

group_uniforms HairAngelRing;
uniform vec4 hair_ring_color : source_color = vec4(1.0, 0.96, 0.92, 1.0);
uniform float hair_ring_strength : hint_range(0.0, 1.5) = 0.55;
uniform float hair_ring_shift : hint_range(-0.6, 0.6) = 0.16;
uniform float hair_ring_power : hint_range(4.0, 96.0) = 38.0;
uniform float hair_ring_threshold : hint_range(0.2, 0.95) = 0.68;

group_uniforms MetalSpec;
uniform vec4 metal_spec_color : source_color = vec4(1.0, 0.97, 0.90, 1.0);
uniform float metal_spec_strength : hint_range(0.0, 2.0) = 1.05;
uniform float metal_shininess : hint_range(4.0, 128.0) = 42.0;

group_uniforms RimAndFeedback;
uniform vec4 rim_color : source_color = vec4(0.92, 0.96, 1.0, 1.0);
uniform float rim_strength : hint_range(0.0, 1.5) = 0.48;
uniform float rim_power : hint_range(1.0, 8.0) = 3.6;
uniform float rim_threshold : hint_range(0.15, 0.9) = 0.46;
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_strength : hint_range(0.0, 4.0) = 0.0;
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform vec4 hit_flash_color : source_color = vec4(1.0, 0.95, 0.85, 1.0);

varying vec3 v_char_up_view;

void vertex() {
	// Pass character-up direction into view space for stable Hair Angel-Ring shading
	vec3 world_up = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	v_char_up_view = normalize((VIEW_MATRIX * vec4(world_up, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_texture, UV);
	if (alpha_scissor_threshold > 0.01) {
		ALPHA = tex.a * albedo_color.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_scissor_threshold;
	} else {
		ALPHA = 1.0;
		ALPHA_SCISSOR_THRESHOLD = 0.0;
	}

	vec3 base_albedo = tex.rgb * albedo_color.rgb;
	ALBEDO = mix(base_albedo, hit_flash_color.rgb, hit_flash * 0.72);

	if (surface_type == 3) {
		METALLIC = 0.78;
		ROUGHNESS = 0.22;
		SPECULAR = 0.55;
	} else if (surface_type == 2) {
		METALLIC = 0.04;
		ROUGHNESS = 0.42;
		SPECULAR = 0.28;
	} else if (surface_type == 0) {
		METALLIC = 0.0;
		ROUGHNESS = 0.72;
		SPECULAR = 0.14;
	} else if (surface_type == 4) {
		METALLIC = 0.0;
		ROUGHNESS = 0.26;
		SPECULAR = 0.12;
	} else {
		METALLIC = 0.0;
		ROUGHNESS = 0.84;
		SPECULAR = 0.20;
	}

	// Keep anime eyes/iris/highlights vivid and clean in shadow without exceeding AgX glow threshold
	vec3 eye_clarity = (surface_type == 4) ? (base_albedo * 0.26) : vec3(0.0);
	EMISSION = eye_clarity + emission_color.rgb * emission_strength + hit_flash_color.rgb * (hit_flash * 1.15);
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	vec3 light_radiance = LIGHT_COLOR / PI;

	// 4 = ANIME_EYE: crystal-clear eyes/iris/highlight/eyelash/brow/mouth with zero muddy cel smudge
	if (surface_type == 4) {
		float eye_atten = mix(ATTENUATION, 1.0, 0.78);
		float eye_shade = clamp(ndl * 0.20 + 0.85, 0.70, 1.0) * eye_atten;
		vec3 eye_tint = mix(vec3(0.88, 0.88, 0.92), vec3(1.0), smoothstep(0.38, 0.86, eye_shade));
		float eye_intensity = LIGHT_IS_DIRECTIONAL ? mix(0.76, 1.0, eye_shade) : eye_shade;
		DIFFUSE_LIGHT += light_radiance * eye_tint * eye_intensity;
	} else {
		// Smooth anime face normal & shadow bias prevents harsh nose/cheek self-shadowing
		float face_w = (surface_type == 0) ? face_smooth_bias : (face_smooth_bias * 0.35);
		float ndl_biased = mix(ndl, clamp(ndl * 0.68 + 0.28, -1.0, 1.0), face_w);
		float atten = mix(ATTENUATION, mix(ATTENUATION, 1.0, 0.42), face_w);
		float shade = clamp((ndl_biased * 0.5 + 0.5), 0.0, 1.0) * atten;

		if (surface_type == 0) {
			// 0 = ANIME_SKIN: warm peach/terracotta shadow ramp + warm SSS terminator (zero gray mud)
			float skin_feather = band_feather * mix(2.0, 2.75, face_smooth_bias);
			float band_mid = smoothstep(shadow_threshold - skin_feather, shadow_threshold + skin_feather, shade);
			float band_hi = smoothstep(mid_threshold - skin_feather, mid_threshold + skin_feather, shade);

			vec3 skin_mid = mix(skin_shadow_tint.rgb, vec3(1.0, 0.95, 0.91), 0.56);
			vec3 band_tint = mix(skin_shadow_tint.rgb, skin_mid, band_mid);
			band_tint = mix(band_tint, vec3(1.0), band_hi);

			float sss_dist = (shade - shadow_threshold) / max(sss_width, 0.01);
			float sss_term = exp(-(sss_dist * sss_dist));
			band_tint += sss_color.rgb * (sss_term * sss_strength * (1.0 - band_hi * 0.62));

			float lit_floor = LIGHT_IS_DIRECTIONAL ? max(shadow_lift, 0.40) : 0.0;
			float intensity = mix(lit_floor, 1.0, max(band_mid * 0.80, band_hi));
			DIFFUSE_LIGHT += light_radiance * band_tint * intensity;
		} else if (surface_type == 1) {
			// 1 = CLOTH: clean crisp 2-band anime cel shading
			float cloth_feather = band_feather * 0.85;
			float band_lit = smoothstep(shadow_threshold - cloth_feather, shadow_threshold + cloth_feather, shade);
			float band_accent = smoothstep(mid_threshold - cloth_feather, mid_threshold + cloth_feather, shade);

			vec3 lit_tone = mix(mid_tint.rgb, vec3(1.0), 0.78 + 0.22 * band_accent);
			vec3 band_tint = mix(shadow_tint.rgb, lit_tone, band_lit);

			float lit_floor = LIGHT_IS_DIRECTIONAL ? max(shadow_lift, 0.24) : 0.0;
			float intensity = mix(lit_floor, 1.0, band_lit);
			DIFFUSE_LIGHT += light_radiance * band_tint * intensity;
		} else {
			// 2 = ANIME_HAIR & 3 = METAL: 3-band crisp stylized anime diffuse
			float feather = band_feather * (surface_type == 3 ? 0.75 : 1.0);
			float band_mid = smoothstep(shadow_threshold - feather, shadow_threshold + feather, shade);
			float band_hi = smoothstep(mid_threshold - feather, mid_threshold + feather, shade);

			vec3 base_shadow = (surface_type == 3) ? (shadow_tint.rgb * 0.78) : shadow_tint.rgb;
			vec3 band_tint = mix(base_shadow, mid_tint.rgb, band_mid);
			band_tint = mix(band_tint, vec3(1.0), band_hi);

			float lit_floor = LIGHT_IS_DIRECTIONAL ? shadow_lift : 0.0;
			float intensity = mix(lit_floor, 1.0, max(band_mid * 0.74, band_hi));
			DIFFUSE_LIGHT += light_radiance * band_tint * intensity;
		}

		vec3 half_vec = normalize(LIGHT + VIEW);
		float light_vis = smoothstep(-0.12, 0.38, ndl_biased) * max(atten, 0.15);

		// 2 = ANIME_HAIR: Kajiya-Kay dual-lobe anime angel-ring specular highlight band
		if (surface_type == 2) {
			vec3 raw_t = v_char_up_view - NORMAL * dot(v_char_up_view, NORMAL);
			float raw_t_len = length(raw_t);
			// Fade smoothly at the exact top zenith singularity so hair gets a sleek halo band, not a white cap
			float crown_fade = smoothstep(0.18, 0.58, raw_t_len);
			vec3 tangent_hair = raw_t_len > 0.0001 ? (raw_t / raw_t_len) : vec3(0.0, 1.0, 0.0);

			vec3 shifted_t1 = normalize(tangent_hair + NORMAL * hair_ring_shift);
			float t_dot_h1 = dot(shifted_t1, half_vec);
			float sin_th1 = sqrt(max(0.0, 1.0 - t_dot_h1 * t_dot_h1));
			float ring_raw1 = pow(sin_th1, hair_ring_power);
			float ring_primary = smoothstep(hair_ring_threshold - 0.05, hair_ring_threshold + 0.05, ring_raw1);

			vec3 shifted_t2 = normalize(tangent_hair + NORMAL * (hair_ring_shift - 0.22));
			float t_dot_h2 = dot(shifted_t2, half_vec);
			float sin_th2 = sqrt(max(0.0, 1.0 - t_dot_h2 * t_dot_h2));
			float ring_raw2 = pow(sin_th2, max(hair_ring_power * 0.55, 6.0));
			float ring_secondary = smoothstep(hair_ring_threshold - 0.10, hair_ring_threshold + 0.06, ring_raw2) * 0.24;

			float hair_vis = smoothstep(0.05, 0.48, ndl) * max(atten, 0.15) * crown_fade;
			vec3 ring_col = hair_ring_color.rgb * mix(ALBEDO * 1.45 + vec3(0.12), vec3(1.0), 0.42);
			SPECULAR_LIGHT += light_radiance * ring_col * ((ring_primary + ring_secondary) * hair_ring_strength * hair_vis);
		}

		// 3 = METAL: sharp stepped steel/brass specular highlights (Gryphon blade, Lee Sin gold buckle)
		if (surface_type == 3) {
			float ndh = max(dot(NORMAL, half_vec), 0.0);
			float spec_raw = pow(ndh, metal_shininess);
			float spec_hi = smoothstep(0.45, 0.50, spec_raw);
			float spec_mid = smoothstep(0.16, 0.22, spec_raw) * 0.40;
			vec3 metal_tint = mix(metal_spec_color.rgb, ALBEDO * 1.35 + vec3(0.15), 0.32);
			SPECULAR_LIGHT += light_radiance * metal_tint * ((spec_hi + spec_mid) * metal_spec_strength * max(atten, 0.20));
		}

		// Crisp Fresnel rim light tailored per material class (subtle on cloth/face, bold on metal)
		float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), rim_power);
		float rim_step = smoothstep(rim_threshold - 0.07, rim_threshold + 0.07, fresnel);
		float rim_scale = 0.72;
		if (surface_type == 3) {
			rim_scale = 1.32;
		} else if (surface_type == 2) {
			rim_scale = 0.92;
		} else if (surface_type == 0) {
			rim_scale = 0.68 * (1.0 - face_smooth_bias * 0.55);
		}
		SPECULAR_LIGHT += light_radiance * rim_color.rgb * (rim_step * rim_strength * rim_scale * light_vis);
	}
}
