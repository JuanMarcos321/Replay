extends Node
## Controla el menú principal: la entrada, la transición al pulsar un botón y la
## vuelta con ESC. Al empezar la escena, los botones esperan fuera de la pantalla
## y suben solos tras una espera. Al pulsar un botón: tiembla la pantalla. Tras un
## pequeño retardo, el logo sube hasta salir de la pantalla, los botones bajan
## hasta salir, el fondo cambia de dirección y de color (sin tocar su
## transparencia). "Exit" cierra el juego en el acto. Estando dentro de un botón,
## ESC deshace la transición: el logo baja y los botones suben otra vez, y el
## fondo vuelve a su color inicial y a bajar recto, como en el menú.

const BackgroundScript = preload("res://Scenes/MainMenu/MainBackground.gd")
const HoverIndicatorScript = preload("res://Scenes/MainMenu/ButtonHoverIndicator.gd")
const ScreenShakeScript = preload("res://Scenes/MainMenu/ScreenShake.gd")

## Botón que cierra el juego.
const EXIT_BUTTON := "Exit Button"

## Color al que pasa el fondo con cada botón (el alfa no cambia).
const BUTTON_COLORS := {
	"Play Button": Color(0.05882353, 1.0, 0.24705882),
	"Options Button": Color(0.05882353, 0.24705882, 1.0),
	"Shop Button": Color(1.0, 0.8509804, 0.05882353),
	"Leaderboards Button": Color(0.6, 0.05882353, 1.0),
}

## Dirección nueva del fondo con cada botón. En el menú el fondo siempre baja
## recto; al pulsar un botón pasa a moverse en diagonal (las cuatro diagonales
## posibles, una por botón).
const BUTTON_DIRECTIONS := {
	"Play Button": Vector2(-1, -1),
	"Options Button": Vector2(1, -1),
	"Shop Button": Vector2(-1, 1),
	"Leaderboards Button": Vector2(1, 1),
}

## Momento del menú.
enum State {
	MENU,       ## Botones a la vista: se puede pulsar cualquiera.
	LEAVING,    ## El logo y los botones están saliendo de la pantalla.
	IN_SECTION, ## La salida terminó: el jugador está dentro de un botón.
	RETURNING,  ## ESC pulsado: el logo y los botones están volviendo a su sitio.
	INTRO,      ## Al arrancar: los botones esperan fuera de la pantalla y luego suben.
}

## Segundos que esperan los botones fuera de la pantalla al arrancar el menú.
@export var intro_delay := 2.0
## Segundos entre el clic y el comienzo de la salida del logo y los botones.
@export var transition_delay := 0.05
## Segundos que tardan el logo y los botones en salir de la pantalla.
@export var move_duration := 0.45
## Segundos que tarda el fondo en cambiar de color.
@export var color_duration := 0.6
## Píxeles de más que se mueven el logo y los botones para quedar fuera.
@export var offscreen_margin := 4.0

@onready var _background: BackgroundScript = $MainBackground as BackgroundScript
@onready var _logo: Node2D = $GambletLogo
@onready var _buttons_container: Control = $ButtonsContainer
@onready var _hover_indicator: HoverIndicatorScript = $ButtonHoverIndicator as HoverIndicatorScript
@onready var _screen_shake: ScreenShakeScript = $ScreenShake as ScreenShakeScript

## Momento actual del menú.
var _state: State = State.MENU
## Posición del logo y de los botones cuando el menú está en su sitio.
var _logo_home_y := 0.0
var _buttons_home_y := 0.0
## Color y velocidad del fondo cuando el menú está en su sitio.
var _background_home_color := Color.WHITE
var _background_home_speed := Vector2.ZERO
## Animaciones en curso.
var _move_tween: Tween
var _color_tween: Tween


func _ready() -> void:
	_logo_home_y = _logo.position.y
	_buttons_home_y = _buttons_container.position.y
	_background_home_color = _background.modulate
	_background_home_speed = _background.scroll_speed
	for child in _buttons_container.get_node("HBoxContainer").get_children():
		if child is BaseButton:
			child.pressed.connect(_on_button_pressed.bind(child))
	_play_intro()


## Arranque del menú: los botones empiezan fuera de la pantalla, esperan
## `intro_delay` segundos y suben hasta su sitio.
func _play_intro() -> void:
	_state = State.INTRO
	_hover_indicator.dismiss()
	# Se ocultan un frame mientras se calcula su sitio fuera de la pantalla.
	_buttons_container.visible = false
	await get_tree().process_frame
	_buttons_container.position.y = _buttons_offscreen_y()
	_buttons_container.visible = true
	await get_tree().create_timer(intro_delay).timeout
	if _state != State.INTRO:
		return
	_hover_indicator.resume()
	var tween := _move_menu(_logo_home_y, _buttons_home_y, move_duration, Tween.EASE_OUT)
	tween.finished.connect(func() -> void:
		if _state == State.INTRO:
			_state = State.MENU)


## ESC vuelve al menú desde dentro de cualquier botón.
func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if _state == State.LEAVING or _state == State.IN_SECTION:
		_return_to_menu()
		get_viewport().set_input_as_handled()


func _on_button_pressed(button: BaseButton) -> void:
	if _state != State.MENU:
		return
	var button_name := String(button.name)
	if button_name == EXIT_BUTTON:
		get_tree().quit()
		return
	_state = State.LEAVING
	_screen_shake.shake()
	await get_tree().create_timer(transition_delay).timeout
	# Si llegó un ESC durante el retardo, ya se está de vuelta en el menú.
	if _state != State.LEAVING:
		return
	_leave_menu(button_name)


## Saca el logo y los botones de la pantalla y cambia el fondo.
func _leave_menu(button_name: String) -> void:
	_hover_indicator.dismiss()
	_change_background(button_name)
	var tween := _move_menu(_logo_offscreen_y(), _buttons_offscreen_y(), move_duration, Tween.EASE_IN)
	tween.finished.connect(func() -> void:
		if _state == State.LEAVING:
			_state = State.IN_SECTION)


## Deja otra vez el logo y los botones en su sitio y el fondo como al principio.
func _return_to_menu() -> void:
	if _state == State.LEAVING and _move_tween == null:
		# El ESC llegó durante el retardo: todavía no se había movido nada.
		_state = State.MENU
		return
	# Si la salida estaba a medias, la vuelta dura solo lo que queda por recorrer.
	var out_distance := _logo_offscreen_y() - _logo_home_y
	var progress := 1.0
	if absf(out_distance) > 0.001:
		progress = clampf((_logo.position.y - _logo_home_y) / out_distance, 0.0, 1.0)
	_state = State.RETURNING
	_hover_indicator.resume()
	_restore_background()
	var tween := _move_menu(_logo_home_y, _buttons_home_y, maxf(move_duration * progress, 0.05), Tween.EASE_OUT)
	tween.finished.connect(func() -> void:
		if _state == State.RETURNING:
			_state = State.MENU)


## Mueve el logo y los botones a la vez hasta las alturas dadas.
func _move_menu(logo_y: float, buttons_y: float, duration: float, ease_type: Tween.EaseType) -> Tween:
	if _move_tween != null:
		_move_tween.kill()
	var tween := create_tween().set_parallel(true)
	tween.tween_property(_logo, "position:y", logo_y, duration) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(ease_type)
	tween.tween_property(_buttons_container, "position:y", buttons_y, duration) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(ease_type)
	_move_tween = tween
	return tween


## Pone al fondo la dirección y el color del botón pulsado.
func _change_background(button_name: String) -> void:
	if BUTTON_DIRECTIONS.has(button_name):
		_background.set_scroll_direction(BUTTON_DIRECTIONS[button_name])
	if BUTTON_COLORS.has(button_name):
		_tween_background_color(BUTTON_COLORS[button_name])


## Devuelve al fondo su dirección y su color originales.
func _restore_background() -> void:
	_background.scroll_speed = _background_home_speed
	_tween_background_color(_background_home_color)


## Funde el color del fondo hasta `target` sin tocar su transparencia.
func _tween_background_color(target: Color) -> void:
	if _color_tween != null:
		_color_tween.kill()
	# El alfa no cambia: el fondo mantiene su transparencia.
	target.a = _background.modulate.a
	_color_tween = create_tween()
	_color_tween.tween_property(_background, "modulate", target, color_duration) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


## Posición Y a la que sube el logo para quedar totalmente por encima de la
## pantalla: su borde de abajo queda en 0. Se mide desde su sitio en el menú,
## así que da el mismo valor esté donde esté el logo ahora.
func _logo_offscreen_y() -> float:
	var bottom := 0.0
	for child in _logo.get_children():
		var sprite := child as Sprite2D
		if sprite == null or sprite.texture == null:
			continue
		var frames := Vector2(maxi(sprite.hframes, 1), maxi(sprite.vframes, 1))
		var drawn: Vector2 = sprite.texture.get_size() / frames * sprite.scale
		var top_left: Vector2 = sprite.position - (drawn * 0.5 if sprite.centered else Vector2.ZERO)
		bottom = maxf(bottom, top_left.y + drawn.y)
	return _logo_home_y - bottom - offscreen_margin


## Posición Y a la que baja el contenedor para que los botones queden
## totalmente por debajo de la pantalla: su borde de arriba queda en el alto
## de la pantalla.
func _buttons_offscreen_y() -> float:
	var row: HBoxContainer = _buttons_container.get_node("HBoxContainer")
	# La fila está escalada con el pivote en su centro: su borde de arriba queda
	# en el centro menos medio alto escalado.
	var row_top := row.position.y - row.size.y * row.scale.y * 0.5
	return _buttons_container.size.y + offscreen_margin - row_top
