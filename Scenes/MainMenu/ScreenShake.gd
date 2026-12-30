extends Camera2D
## Tiembla la pantalla con un vaivén suave: la imagen se mueve de un lado a otro
## siguiendo una curva (sin saltos de un frame a otro) y el temblor se va apagando
## poco a poco hasta desaparecer, sin cortes.
## La cámara se ancla arriba a la izquierda en (0, 0), así que cuando no tiembla
## la pantalla se ve igual que sin cámara.

## Píxeles del canvas que se mueve la pantalla al empezar el temblor. En una
## ventana de 1920x1080 (el canvas mide 480x270) cada píxel son 4 de pantalla.
@export var shake_strength := 2.2
## Segundos que dura el temblor.
@export var shake_duration := 0.35
## Velocidad del vaivén, en radianes por segundo: X = horizontal, Y = vertical.
## Más bajo = vaivén más lento y tranquilo.
@export var shake_frequency := Vector2(38.0, 52.0)

## Segundos que quedan de temblor.
var _remaining := 0.0
## Duración y fuerza del temblor que está en curso.
var _duration := 0.0
var _strength := 0.0


func _ready() -> void:
	anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
	process_callback = Camera2D.CAMERA2D_PROCESS_IDLE


## Hace temblar la pantalla. Con -1 en un argumento se usa el valor exportado.
func shake(strength := -1.0, duration := -1.0) -> void:
	_strength = strength if strength >= 0.0 else shake_strength
	_duration = maxf(duration if duration >= 0.0 else shake_duration, 0.001)
	_remaining = _duration


func _process(delta: float) -> void:
	if _remaining <= 0.0:
		if not offset.is_zero_approx():
			offset = Vector2.ZERO
		return
	_remaining = maxf(_remaining - delta, 0.0)
	if _remaining <= 0.0:
		offset = Vector2.ZERO
		return
	# El vaivén empieza en el centro y se va apagando: al empezar y al acabar la
	# sacudida es casi cero, así que no da tirones ni al arrancar ni al parar.
	var elapsed := _duration - _remaining
	var fade := (_remaining / _duration) * (_remaining / _duration)
	offset = Vector2(
		sin(elapsed * shake_frequency.x),
		sin(elapsed * shake_frequency.y)) * _strength * fade
