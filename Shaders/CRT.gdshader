shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;

// Barrido CRT
uniform float roll_strength : hint_range(0.0, 0.2) = 0.03;

// ---- CONTROLES DE HALATION / LUZ SUTIL ----
group_uniforms Soft_Light_Glow;
uniform bool glow_enabled = true;
uniform float glow_intensity : hint_range(0.0, 0.5, 0.002) = 0.06;
uniform float glow_threshold : hint_range(0.0, 1.0, 0.01) = 0.45;
uniform float glow_soft_knee : hint_range(0.01, 0.5, 0.01) = 0.2;
uniform float glow_radius : hint_range(1.0, 30.0, 0.5) = 12.0;
uniform float glow_falloff : hint_range(0.5, 4.0, 0.1) = 1.8;
uniform float glow_saturation : hint_range(0.0, 2.0, 0.05) = 1.1;
uniform vec3 glow_tint : source_color = vec3(1.0, 1.0, 1.0);
group_uniforms;

// Grano animado (cambia en el sitio, no se desplaza)
uniform float grain_strength : hint_range(0.0, 0.5) = 0.07;
uniform float grain_size : hint_range(1.0, 6.0, 1.0) = 2.0;
uniform float grain_fps : hint_range(1.0, 60.0) = 24.0;
uniform float grain_color : hint_range(0.0, 1.0) = 0.1;
uniform float grain_midtone_bias : hint_range(0.0, 1.0) = 0.6;

// Color y efectos
uniform int aberration_px : hint_range(0, 4) = 0;
uniform float vignette : hint_range(0.0, 2.0) = 0.9;
uniform float noise_strength : hint_range(0.0, 0.2) = 0.0;
uniform float flicker : hint_range(0.0, 0.1) = 0.01;
uniform vec3 tint : source_color = vec3(0.95, 1.0, 1.05);
uniform float contrast : hint_range(0.5, 1.5) = 1.1;

// Hash 3D estable: (x, y, cuadro) -> valor aleatorio
float hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

// Extrae solo la luz de los píxeles brillantes
vec3 extract_bright(vec2 sample_uv) {
	vec3 c = texture(screen_tex, clamp(sample_uv, vec2(0.0), vec2(1.0))).rgb;
	float lum = max(c.r, max(c.g, c.b));
	float mask = smoothstep(glow_threshold - glow_soft_knee, glow_threshold + glow_soft_knee, lum);
	vec3 sat_c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, glow_saturation);
	return sat_c * mask;
}

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 res = 1.0 / px;
	vec2 offs = SCREEN_UV - 0.5;
	vec2 uv = SCREEN_UV;

	// Lectura exacta de píxeles (mantiene la nitidez total del pixel art)
	ivec2 ip = ivec2(FRAGCOORD.xy);
	ivec2 maxp = ivec2(res) - ivec2(1);

	vec3 col;
	col.r = texelFetch(screen_tex, clamp(ip + ivec2(aberration_px, 0), ivec2(0), maxp), 0).r;
	col.g = texelFetch(screen_tex, ip, 0).g;
	col.b = texelFetch(screen_tex, clamp(ip - ivec2(aberration_px, 0), ivec2(0), maxp), 0).b;

	// ---- SOFT LIGHT GLOW / HALATION (3 anillos difusos) ----
	if (glow_enabled && glow_intensity > 0.0) {
		vec3 halo = vec3(0.0);
		float total_weight = 0.0;

		// 8 direcciones rotadas ligeramente por anillo para evitar bandas cuadradas
		const vec2 dirs[8] = vec2[](
			vec2(1.0, 0.0), vec2(0.7071, 0.7071), vec2(0.0, 1.0), vec2(-0.7071, 0.7071),
			vec2(-1.0, 0.0), vec2(-0.7071, -0.7071), vec2(0.0, -1.0), vec2(0.7071, -0.7071)
		);

		for (int ring = 1; ring <= 3; ring++) {
			float t = float(ring) / 3.0;
			float dist = glow_radius * t;
			float weight = pow(1.0 - t * 0.75, glow_falloff);
			float angle_offset = float(ring) * 0.3927; // rotación de 22.5° por anillo
			float ca = cos(angle_offset);
			float sa = sin(angle_offset);

			for (int i = 0; i < 8; i++) {
				vec2 d = dirs[i];
				vec2 rot_d = vec2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
				halo += extract_bright(uv + rot_d * px * dist) * weight;
				total_weight += weight;
			}
		}

		halo /= total_weight;
		// Suma suave en modo Screen para iluminar el fondo oscuro sin quemar el objeto
		vec3 light_bleed = halo * glow_tint * glow_intensity;
		col += light_bleed * (1.0 - col * 0.85);
	}

	// Banda lenta que recorre la pantalla
	float roll = sin(uv.y * 4.0 - TIME * 0.6);
	col *= 1.0 + roll * roll_strength;

	// ---- GRANO ANIMADO SIN DESPLAZAMIENTO ----
	vec2 gp = floor(FRAGCOORD.xy / grain_size);
	float frame = mod(floor(TIME * grain_fps), 512.0) * 7.13;

	float g = (hash13(vec3(gp, frame)) + hash13(vec3(gp + 37.7, frame + 3.1))) * 0.5 - 0.5;
	vec3 gc = vec3(g) + (vec3(
		hash13(vec3(gp + 11.3, frame + 1.7)),
		hash13(vec3(gp + 53.1, frame + 5.3)),
		hash13(vec3(gp + 97.9, frame + 9.1))) - 0.5) * grain_color;
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	float mask = mix(1.0, 1.0 - abs(lum - 0.5) * 2.0, grain_midtone_bias);
	col += gc * grain_strength * mask * 2.0;

	// Ruido fino
	float n = hash13(vec3(FRAGCOORD.xy + 191.7, frame + 2.9)) - 0.5;
	col += n * noise_strength;

	// Parpadeo global de brillo
	col *= 1.0 + sin(TIME * 60.0) * flicker;

	// Contraste y tinte
	col = (col - 0.5) * contrast + 0.5;
	col *= tint;

	// Viñeta
	float vig = 1.0 - dot(offs, offs) * vignette * 2.5;
	col *= clamp(vig, 0.0, 1.0);

	COLOR = vec4(clamp(col, 0.0, 1.0), 1.0);
}