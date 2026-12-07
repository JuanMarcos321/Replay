shader_type canvas_item;

uniform sampler2D SCREEN_TEXTURE : hint_screen_texture, filter_linear_mipmap;

// ─── Control del efecto (animado externamente) ───────────────────────────
uniform float death_intensity : hint_range(0.0, 1.0) = 0.0;  // 0 = normal, 1 = máximo glitch+blur

// ─── Parámetros editables desde el inspector ────────────────────────────
uniform float shake_intensity : hint_range(0.0, 1.0) = 0.15;
uniform float chroma_strength : hint_range(0.0, 0.5) = 0.08;
uniform float blur_radius : hint_range(0.0, 30.0) = 10.0;
uniform float blur_mix : hint_range(0.0, 1.0) = 0.85;
uniform float grain_strength : hint_range(0.0, 2.0) = 0.6;
uniform float band_shift : hint_range(0.0, 1.0) = 0.25;
uniform float block_probability : hint_range(0.0, 1.0) = 0.7;
uniform float scanline_thickness : hint_range(0.0, 1.0) = 0.25;

// ─── Apoyo: ruido ───────────────────────────────────────────────────────
float rand(vec2 co) {
    return fract(sin(dot(co.xy, vec2(12.9898, 78.233))) * 43758.5453);
}

float hash(float x) {
    return fract(sin(x * 127.1) * 43758.5453);
}

// ─── Box Blur 5×5 ───────────────────────────────────────────────────────
vec3 box_blur(vec2 uv, float radius) {
    vec2 texel = radius / vec2(textureSize(SCREEN_TEXTURE, 0));
    vec3 col = vec3(0.0);
    int samples = 0;
    for (int x = -2; x <= 2; x++) {
        for (int y = -2; y <= 2; y++) {
            col += texture(SCREEN_TEXTURE, uv + vec2(float(x), float(y)) * texel).rgb;
            samples++;
        }
    }
    return col / float(samples);
}

void fragment() {
    float d = death_intensity;
    vec2 uv = SCREEN_UV;

    // ─── Color base (sin efecto) o con efecto aumentado ──────────────
    vec3 col;

    if (d < 0.001) {
        // Sin efecto: pasamos la imagen limpia
        col = texture(SCREEN_TEXTURE, uv).rgb;
    } else {
        // ─── 1. Shake violento ───────────────────────────────────────
        float shake_amt = d * shake_intensity;
        uv.x += rand(vec2(TIME * 50.0, floor(uv.y * 10.0))) * shake_amt * 2.0 - shake_amt;
        uv.y += rand(vec2(floor(uv.y * 10.0), TIME * 50.0)) * shake_amt * 0.5;

        // ─── 2. Bandas horizontales desplazadas ──────────────────────
        float band_count = mix(20.0, 50.0, d);
        float band = floor(uv.y * band_count);
        float band_rand = hash(band + d * 100.0 + floor(TIME * 5.0) * 31.7);
        if (band_rand < d * 0.85 + 0.05) {
            float shift_amt = d * band_shift;
            float shift = (hash(band * 3.7 + TIME * 3.0 + d * 50.0) - 0.5) * 2.0 * shift_amt;
            uv.x += shift;
            uv.x += d * 0.04 * sin(TIME * 200.0 + band * 10.0);
        }

        // ─── 3. Aberración cromática ─────────────────────────────────
        float chroma = d * chroma_strength;
        float r = texture(SCREEN_TEXTURE, uv + vec2(chroma, 0.0)).r;
        float g = texture(SCREEN_TEXTURE, uv).g;
        float b = texture(SCREEN_TEXTURE, uv - vec2(chroma, 0.0)).b;
        col = vec3(r, g, b);

        // ─── 4. Bloques corruptos con tinte rojizo ───────────────────
        float block_y = floor(uv.y * 25.0 + d * 60.0);
        float block_rand = hash(block_y * 13.3 + TIME * 3.0);
        if (block_rand < d * block_probability) {
            vec2 glitch_uv = uv + vec2((hash(block_y * 7.1 + TIME) - 0.5) * d * 0.5, 0.0);
            vec3 gc = texture(SCREEN_TEXTURE, glitch_uv).rgb;
            float grey = dot(gc, vec3(0.299, 0.587, 0.114));
            float red_tint = 0.5 + hash(block_y * 3.1 + TIME) * 0.5;
            col = mix(vec3(grey * red_tint, grey * 0.2, grey * 0.2), gc, 0.4);
        }

        // ─── 5. Líneas de escaneo blancas ────────────────────────────
        float scanline_y = fract(uv.y * 5.0 + TIME * d * 12.0);
        if (scanline_y < d * scanline_thickness) {
            col = mix(col, vec3(1.0), d * 0.6);
        }

        // ─── 6. Blur progresivo ──────────────────────────────────────
        float blur_r = d * blur_radius + 1.0;
        vec3 blurred = box_blur(SCREEN_UV, blur_r);
        col = mix(col, blurred, clamp(d * blur_mix, 0.0, 1.0));

        // ─── 7. Grano extra ──────────────────────────────────────────
        float grain = (rand(uv + fract(TIME * 73.7)) - 0.5) * d * grain_strength;
        col += grain;
    }

    col = clamp(col, 0.0, 1.0);
    COLOR = vec4(col, 1.0);
}
