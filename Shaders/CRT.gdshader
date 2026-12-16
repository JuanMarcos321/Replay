shader_type canvas_item;

// filter_linear_mipmap: necesario para textureLod (glow liso, sin ruido)
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;

// Barrido CRT
uniform float roll_strength : hint_range(0.0, 0.2) = 0.03;

// ---- CONTROLES DE HALATION / LUZ SUTIL ----
group_uniforms Soft_Light_Glow;
uniform bool glow_enabled = true;
uniform float glow_intensity : hint_range(0.0, 1.0, 0.002) = 0.5;
uniform float glow_threshold : hint_range(0.0, 1.0, 0.01) = 0.45;
uniform float glow_soft_knee : hint_range(0.01, 0.5, 0.01) = 0.2;
uniform float glow_radius : hint_range(1.0, 100.0, 0.5) = 100.0;   // en píxeles, igual que antes
uniform float glow_falloff : hint_range(0.5, 4.0, 0.1) = 1.8;
uniform float glow_saturation : hint_range(0.0, 2.5, 0.05) = 1.1;
uniform float glow_blur : hint_range(0.3, 1.5, 0.05) = 0.7;        // mayor = más fundido (más borroso)
uniform vec3 glow_tint : source_color = vec3(1.0, 1.0, 1.0);
group_uniforms;

// Grano animado (cambia en el sitio, no se desplaza)
uniform float grain_strength : hint_range(0.0, 0.5) = 0.03;
uniform float grain_size : hint_range(1.0, 6.0, 1.0) = 6.0;
uniform float grain_fps : hint_range(1.0, 60.0) = 24.0;
uniform float grain_color : hint_range(0.0, 1.0) = 0.1;
uniform float grain_midtone_bias : hint_range(0.0, 1.0) = 0.6;

// ---- VIÑETA ----
group_uniforms Vignette;
uniform float vignette_edge : hint_range(0.0, 1.0) = 0.735;
uniform float vignette_edge_width : hint_range(0.01, 0.5) = 0.027;
uniform float vignette_edge_curve : hint_range(0.5, 4.0) = 0.6;
uniform float vignette_corner : hint_range(0.0, 1.0) = 1.0;
uniform float vignette_corner_curve : hint_range(0.5, 6.0) = 4.5;
group_uniforms;

// Color y efectos
uniform int aberration_px : hint_range(0, 4) = 0;
uniform float noise_strength : hint_range(0.0, 0.2) = 0.0;
uniform float flicker : hint_range(0.0, 0.1) = 0.005;
uniform vec3 tint : source_color = vec3(0.95, 1.0, 1.05);
uniform float contrast : hint_range(0.5, 1.5) = 1.0;

// Hash 3D estable: (x, y, cuadro) -> valor aleatorio
float hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

// Extrae la luz conservando el color real, leyendo un mip ya desenfocado
vec3 extract_bright(vec2 sample_uv, float lod) {
	vec3 c = textureLod(screen_tex, clamp(sample_uv, vec2(0.0), vec2(1.0)), lod).rgb;
	float peak = max(c.r, max(c.g, c.b));
	float mask = smoothstep(glow_threshold - glow_soft_knee, glow_threshold + glow_soft_knee, peak);

	float min_ch = min(c.r, min(c.g, c.b));
	vec3 chroma = max(c - min_ch * 0.65, vec3(0.0));
	float gray = dot(c, vec3(0.299, 0.587, 0.114));

	vec3 colored_light = mix(vec3(gray), chroma + vec3(gray) * 0.25, glow_saturation);
	return max(colored_light, vec3(0.0)) * mask;
}

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 res = 1.0 / px;
	vec2 offs = SCREEN_UV - 0.5;
	vec2 uv = SCREEN_UV;

	// Lectura exacta de píxeles (nitidez total del pixel art)
	ivec2 ip = ivec2(FRAGCOORD.xy);
	ivec2 maxp = ivec2(res) - ivec2(1);

	vec3 col;
	col.r = texelFetch(screen_tex, clamp(ip + ivec2(aberration_px, 0), ivec2(0), maxp), 0).r;
	col.g = texelFetch(screen_tex, ip, 0).g;
	col.b = texelFetch(screen_tex, clamp(ip - ivec2(aberration_px, 0), ivec2(0), maxp), 0).b;

	// ---- GLOW CON MIPMAPS (sin jitter, sin granulado) ----
	if (glow_enabled && glow_intensity > 0.0) {
		// Muestra central, ligeramente suavizada
		vec3 halo = extract_bright(uv, log2(max(glow_radius * 0.1 * glow_blur, 1.0)));
		float total_weight = 1.0;

		const vec2 dirs[8] = vec2[](
			vec2(1.0, 0.0), vec2(0.7071, 0.7071), vec2(0.0, 1.0), vec2(-0.7071, 0.7071),
			vec2(-1.0, 0.0), vec2(-0.7071, -0.7071), vec2(0.0, -1.0), vec2(0.7071, -0.7071)
		);

		for (int ring = 1; ring <= 4; ring++) {
			float t = float(ring) / 4.0;
			float dist = glow_radius * t;
			// Más lejos = mip más borroso, así las muestras se solapan y se funden
			float lod = log2(max(dist * glow_blur, 1.0));
			float weight = pow(1.0 - t * 0.8, glow_falloff);

			float angle_offset = float(ring) * 0.3927;   // rotación fija por anillo, sin ruido
			float ca = cos(angle_offset);
			float sa = sin(angle_offset);

			for (int i = 0; i < 8; i++) {
				vec2 d = dirs[i];
				vec2 rot_d = vec2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
				halo += extract_bright(uv + rot_d * px * dist, lod) * weight;
				total_weight += weight;
			}
		}

		halo /= total_weight;
		vec3 light_bleed = halo * glow_tint * glow_intensity;
		col += light_bleed * max(1.0 - col * 0.4, vec3(0.0));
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

	// ---- VIÑETA: marco cuadrado + esquinas redondeadas ----
	float edge_px = min(
		min(uv.x * res.x, (1.0 - uv.x) * res.x),
		min(uv.y * res.y, (1.0 - uv.y) * res.y)
	);
	float edge_dist = edge_px / res.y;
	float edge_t = pow(smoothstep(0.0, vignette_edge_width, edge_dist), vignette_edge_curve);
	float edge_dark = vignette_edge * (1.0 - edge_t);

	float corner_t = clamp(dot(offs, offs) * 2.0, 0.0, 1.0);
	float corner_dark = vignette_corner * pow(corner_t, vignette_corner_curve);

	col *= (1.0 - edge_dark) * (1.0 - corner_dark);

	COLOR = vec4(clamp(col, 0.0, 1.0), 1.0);
}
