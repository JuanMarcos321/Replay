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

@onready var _normal: Sprite2D = $CursorNormal
@onready var _pressed: Sprite2D = $CursorPressed

## Imagen transparente de 1x1 usada como puntero del sistema. Windows redibuja la
## flecha al mover el ratón, al recuperar foco o al cambiar de ventana; tenerla
## sustituida por una textura vacía evita que reaparezca.
var _blank_cursor: ImageTexture
var _blank_cursor_installed := false

## Última posición (en píxeles de pantalla) donde se dejó una copia del rastro.
var _last_trail_position := Vector2.INF

var is_pressed := false:
	set(value):
		if is_pressed == value:
			return
		is_pressed = value
		_refresh()


func _ready() -> void:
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


func _process(_delta: float) -> void:
	if hide_player_cursor:
		if not _blank_cursor_installed:
			_hide_player_cursor()
		elif _system_cursor_is_shown():
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	if follow_mouse:
		_follow_mouse()
	is_pressed = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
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
