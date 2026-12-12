extends Node2D
## Ratón artificial del juego.
## Oculta el puntero real del jugador, sigue al ratón moviéndose píxel a píxel
## dejando un rastro que se desvanece y muestra el sprite de "presionado" al hacer clic.
## Pon [member follow_mouse] en false para controlarlo tú (moviendo [code]global_position[/code]
## o llamando a [method move_to_screen_position]).

## Formas del puntero del sistema que se dejan invisibles mientras el cursor
## artificial está activo.
const CURSOR_SHAPES := [
	Input.CURSOR_ARROW,
	Input.CURSOR_IBEAM,
	Input.CURSOR_POINTING_HAND,
	Input.CURSOR_CROSS,
	Input.CURSOR_WAIT,
	Input.CURSOR_BUSY,
	Input.CURSOR_DRAG,
	Input.CURSOR_CAN_DROP,
	Input.CURSOR_FORBIDDEN,
	Input.CURSOR_VSIZE,
	Input.CURSOR_HSIZE,
	Input.CURSOR_BDIAGSIZE,
	Input.CURSOR_FDIAGSIZE,
	Input.CURSOR_MOVE,
	Input.CURSOR_VSPLIT,
	Input.CURSOR_HSPLIT,
	Input.CURSOR_HELP,
]

## Si es true, el cursor se coloca cada frame donde está el puntero real.
@export var follow_mouse := true
## Oculta el puntero real del jugador (el del sistema) mientras la escena está activa.
@export var hide_player_cursor := true
## Redondea la posición a la rejilla de píxeles del juego (movimiento píxel a píxel).
@export var pixel_snap := true


## Deja un rastro de copias del cursor al moverse.
@export var trail_enabled := true
## Píxeles de pantalla que hay que recorrer para dejar una copia nueva del rastro.
@export var trail_spacing := 9.0
## Segundos que tarda una copia del rastro en desvanecerse.
@export var trail_lifetime := 0.12
## Opacidad inicial de cada copia del rastro.
@export_range(0.0, 1.0) var trail_alpha := 0.35

## Inclina el cursor según su velocidad: más rápido se mueve, más se gira.
## No hay un ángulo fijo, el giro crece con el movimiento.
@export var tilt_enabled := true
## Inclinación en grados por cada [member tilt_full_speed]. No es un tope: si el
## cursor va al doble de esa velocidad, se inclina el doble.
@export var tilt_max_degrees := 34.0
## Velocidad del cursor (píxeles de pantalla por segundo) que da
## [member tilt_max_degrees] de inclinación. Sirve de escala.
@export var tilt_full_speed := 900.0
## Qué tan rápido la inclinación sigue al movimiento del cursor.
@export var tilt_response := 14.0
## Suavidad del giro al empezar a moverse. Más bajo = gira más despacio.
@export var tilt_smoothing := 8.0
## Cuánto más rápido vuelve el cursor a su ángulo normal que el que tarda en
## girar. Con 2 el regreso es el doble de rápido que el giro.
@export var tilt_release_speed := 1.8
## Cuánto más rápido se olvida la velocidad cuando el ratón se para. Alto = el
## cursor empieza a devolverse en el acto, aunque el viaje de vuelta sea suave.
@export var tilt_velocity_release := 5.0
## Cuánto se pasa de largo al volver (0 = nada, 1 = se pasa bastante). El cursor
## pasa un poco del ángulo normal y luego se devuelve. El rebote crece con la
## velocidad: si te moviste poco, rebota poco.
@export_range(0.0, 0.9) var tilt_release_bounce := 0.6
## Por debajo de estos grados el regreso se va frenando poco a poco, para que el
## giro no termine de golpe. Más alto = el cursor se posa más despacio.
@export var tilt_release_soft_degrees := 4.0
## Grados de inclinación a partir de los cuales el rebote ya es el máximo. Más
## bajo = rebota con movimientos más suaves.
@export var tilt_bounce_full_degrees := 4.0

@onready var _normal: Sprite2D = $CursorNormal
@onready var _pressed: Sprite2D = $CursorPressed

## Imagen transparente de 1x1 usada como puntero del sistema. Windows redibuja la
## flecha al mover el ratón, al recuperar foco o al cambiar de ventana; tenerla
## sustituida por una textura vacía evita que reaparezca.
var _blank_cursor: ImageTexture
var _blank_cursor_installed := false

## Última posición (en píxeles de pantalla) donde se dejó una copia del rastro.
var _last_trail_position := Vector2.INF

## Última posición (en píxeles de pantalla) usada para calcular la velocidad.
var _last_tilt_position := Vector2.INF
## Velocidad suavizada del cursor, en píxeles de pantalla por segundo.
var _smoothed_velocity := Vector2.ZERO
## Velocidad de giro actual, en radianes por segundo.
var _angle_velocity := 0.0
## Inclinación más grande de los últimos instantes, en radianes. Sirve para que
## el rebote sea más fuerte si el cursor venía muy rápido.
var _lean_peak := 0.0
## Signo de la inclinación cuando empezó a volver a cero. Sirve para saber si ya
## se pasó de largo y no dejar que se pase una segunda vez.
var _release_sign := 0.0

var is_pressed := false:
	set(value):
		if is_pressed == value:
			return
		is_pressed = value
		_refresh()


func _ready() -> void:
	add_to_group("Cursor")
	if hide_player_cursor:
		_hide_player_cursor()
	# Arranca ya en la posición del puntero para no aparecer un frame en el origen.
	if follow_mouse:
		_follow_mouse()
	_refresh()


func _exit_tree() -> void:
	if hide_player_cursor:
		_restore_player_cursor()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_WINDOW_FOCUS_IN, NOTIFICATION_APPLICATION_FOCUS_IN:
			# Al recuperar el foco, Windows puede volver a dibujar el puntero real.
			if hide_player_cursor:
				_hide_player_cursor()


func _process(delta: float) -> void:
	if hide_player_cursor:
		if not _blank_cursor_installed:
			_hide_player_cursor()
		elif _system_cursor_is_shown():
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	if follow_mouse:
		_follow_mouse()
	is_pressed = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	_update_tilt(delta)
	_update_trail()


## Coloca el cursor en una posición de pantalla (en píxeles del viewport).
func move_to_screen_position(screen_position: Vector2) -> void:
	global_position = _screen_to_canvas(screen_position)


## Fuerza el estado visual de pulsado (útil si controlas el cursor por código).
func set_pressed(value: bool) -> void:
	is_pressed = value


func _follow_mouse() -> void:
	global_position = _screen_to_canvas(get_viewport().get_mouse_position())


## Pasa una posición de pantalla al canvas del juego, ajustándola a la rejilla
## de píxeles para que el sprite nunca caiga entre dos píxeles.
func _screen_to_canvas(screen_position: Vector2) -> Vector2:
	var snapped := screen_position.floor() if pixel_snap else screen_position
	return get_viewport().get_canvas_transform().affine_inverse() * snapped


## Inclina el cursor según su velocidad: se echa hacia el lado del movimiento y
## vuelve solo al pararse. La inclinación no salta, se acerca al objetivo poco a
## poco, así que se siente como inercia/fricción.
func _update_tilt(delta: float) -> void:
	if not tilt_enabled:
		rotation = 0.0
		_angle_velocity = 0.0
		_lean_peak = 0.0
		_release_sign = 0.0
		_last_tilt_position = Vector2.INF
		_smoothed_velocity = Vector2.ZERO
		return
	var screen_position := get_global_transform_with_canvas().origin
	if _last_tilt_position == Vector2.INF or delta <= 0.0:
		_last_tilt_position = screen_position
		return
	# Un frame muy largo (carga, pausa) rompería el muelle: se recorta.
	var step := minf(delta, 1.0 / 30.0)
	var velocity := (screen_position - _last_tilt_position) / delta
	_last_tilt_position = screen_position
	# Fricción: cada frame se avanza una parte del camino hacia la velocidad real.
	# Al frenar se avanza más rápido, para que la velocidad baje pronto a cero.
	var filter := tilt_response
	if velocity.length() < _smoothed_velocity.length():
		filter *= tilt_velocity_release
	var weight := 1.0 - exp(-filter * delta)
	_smoothed_velocity = _smoothed_velocity.lerp(velocity, weight)
	# El cursor va "tirado" por el movimiento: cuanto más rápido se desplaza,
	# más se gira. Sin tope: el giro crece con la velocidad.
	var ratio := _smoothed_velocity.x / tilt_full_speed
	var target := deg_to_rad(tilt_max_degrees) * ratio
	# Se guarda el pico de inclinación y baja despacio: así el rebote depende de
	# lo rápido que venía el cursor, no del ángulo que le queda ahora.
	_lean_peak = maxf(absf(target), _lean_peak * exp(-1.5 * delta))
	# Muelle críticamente amortiguado: el giro acelera y frena sin cortes y sin
	# quedarse oscilando cuando el cursor se para. El regreso a cero usa un
	# muelle más duro, para que no se quede inclinado un rato largo.
	var rate := tilt_smoothing
	# Amortiguamiento del muelle. 2.0 = llega justo al ángulo y se para.
	var damping := 2.0
	if absf(target) < absf(rotation):
		# Se guarda hacia qué lado estaba inclinado al empezar a volver.
		if _release_sign == 0.0:
			_release_sign = signf(rotation)
		# Lejos del ángulo normal el regreso es rápido; cerca de él se va
		# frenando, así el giro termina suave y no de golpe.
		var closeness := clampf(absf(rotation) / deg_to_rad(maxf(tilt_release_soft_degrees, 0.001)), 0.0, 1.0)
		rate *= lerpf(1.0, tilt_release_speed, closeness)
		var coming_home := _release_sign != 0.0 and signf(rotation) == -_release_sign \
				and rotation * _angle_velocity < 0.0
		if coming_home:
			# Ya dio el único rebote y ahora vuelve: el muelle se pone justo en el
			# punto en el que llega a cero sin pasarse, pero sin frenar de golpe.
			damping = 2.0
		else:
			# Al volver el muelle es más blando: se pasa un poco del ángulo normal
			# y luego se devuelve, que es lo que lo hace ver natural. Cuanto más
			# rápido venía el cursor, más blando es y más se pasa de largo.
			var speed_factor := clampf(_lean_peak / deg_to_rad(maxf(tilt_bounce_full_degrees, 0.001)), 0.0, 1.0)
			damping *= 1.0 - tilt_release_bounce * speed_factor
	else:
		_release_sign = 0.0
	var accel := (target - rotation) * rate * rate - _angle_velocity * damping * rate
	_angle_velocity += accel * step
	rotation += _angle_velocity * step


## Deja una copia del cursor cada [member trail_spacing] píxeles recorridos.
func _update_trail() -> void:
	if not trail_enabled:
		return
	# Se mide en píxeles de pantalla y no del mundo: la cámara del nivel encoge
	# el mundo, así que en píxeles de mundo el rastro saldría mucho más denso
	# (una copia por frame) que en escenas sin zoom.
	var screen_position := get_global_transform_with_canvas().origin
	if _last_trail_position != Vector2.INF \
			and screen_position.distance_to(_last_trail_position) < trail_spacing:
		return
	_last_trail_position = screen_position
	_spawn_trail_ghost()


func _spawn_trail_ghost() -> void:
	var source := _pressed if is_pressed else _normal
	var ghost := Sprite2D.new()
	ghost.texture = source.texture
	ghost.centered = false
	# La copia se queda quieta donde se creó (no hereda el movimiento del cursor)
	# y se dibuja por debajo de él.
	ghost.show_behind_parent = true
	ghost.modulate = Color(1.0, 1.0, 1.0, trail_alpha)
	add_child(ghost)
	ghost.top_level = true
	# Se copia el transform completo (posición Y escala): la copia tiene que
	# verse del mismo tamaño que el cursor aunque su padre esté escalado.
	ghost.global_transform = source.global_transform
	var tween := ghost.create_tween()
	tween.tween_property(ghost, "modulate:a", 0.0, trail_lifetime)
	tween.tween_callback(ghost.queue_free)


func _hide_player_cursor() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	if _blank_cursor_installed or DisplayServer.get_name() == "headless":
		return
	if _blank_cursor == null:
		var image := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
		_blank_cursor = ImageTexture.create_from_image(image)
	for shape in CURSOR_SHAPES:
		Input.set_custom_mouse_cursor(_blank_cursor, shape, Vector2.ZERO)
	_blank_cursor_installed = true


func _restore_player_cursor() -> void:
	if _blank_cursor_installed and DisplayServer.get_name() != "headless":
		for shape in CURSOR_SHAPES:
			Input.set_custom_mouse_cursor(null, shape, Vector2.ZERO)
	_blank_cursor_installed = false
	if Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## El puntero del sistema vuelve a verse solo en estos dos modos.
func _system_cursor_is_shown() -> bool:
	return Input.mouse_mode == Input.MOUSE_MODE_VISIBLE \
			or Input.mouse_mode == Input.MOUSE_MODE_CONFINED


func _refresh() -> void:
	if _normal != null:
		_normal.visible = not is_pressed
	if _pressed != null:
		_pressed.visible = is_pressed
