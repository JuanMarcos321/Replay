shader_type canvas_item;

// Oscurece toda la pantalla menos un círculo alrededor del cursor.
// El ColorRect que lo usa va por encima del CRT, así que la oscuridad
// cubre también el nivel, los botones y el propio CRT.

// Centro del glow, en UV (0..1) de la pantalla.
uniform vec2 cursor_uv = vec2(0.5, 0.5);
// Tamaño del viewport en píxeles: sirve para que el círculo sea redondo.
uniform vec2 screen_size = vec2(480.0, 270.0);
// Radio visible del glow, en fracción de la altura de la pantalla.
uniform float glow_radius : hint_range(0.0, 1.0) = 0.12;
// Suavizado del borde del glow.
uniform float softness : hint_range(0.001, 0.5) = 0.04;
// Corrimiento del glow respecto al cursor (negativo = izquierda/arriba).
uniform vec2 offset_uv = vec2(0.0, -0.01);

void fragment() {
	vec2 d = UV - (cursor_uv + offset_uv);
	d.x *= screen_size.x / max(screen_size.y, 1.0);
	float dist = length(d);
	float alpha = smoothstep(glow_radius - softness, glow_radius + softness, dist);
	COLOR = vec4(0.0, 0.0, 0.0, alpha);
}
