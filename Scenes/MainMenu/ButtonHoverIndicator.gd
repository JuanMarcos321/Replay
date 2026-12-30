extends Label
## Muestra "- Nombre -" del botón que está debajo del ratón.
## Ejemplo: el botón "Play Button" muestra "- Play -". Sin ningún botón debajo,
## el texto queda vacío. El texto aparece y desaparece con un fundido.

## Fila de botones que se vigila. Por defecto, la del menú principal.
@export var buttons_path: NodePath = ^"../ButtonsContainer/HBoxContainer"

## Duración del fundido al aparecer, en segundos.
@export var fade_in_duration := 0.15

## Duración del fundido al desaparecer, en segundos.
@export var fade_out_duration := 0.2

## Botón que está debajo del ratón ahora mismo.
var _hovered: BaseButton

## Fundido en curso, si hay alguno.
var _fade: Tween

## Si es true, el label ya no vuelve a mostrar ningún botón (fin del menú).
var _dismissed := false


func _ready() -> void:
	text = ""
	modulate.a = 0.0
	var row := get_node_or_null(buttons_path)
	if row == null:
		return
	for child in row.get_children():
		if child is BaseButton:
			child.mouse_entered.connect(_on_button_hovered.bind(child))
			child.mouse_exited.connect(_on_button_unhovered.bind(child))


## Oculta el texto con un fundido y deja de vigilar los botones.
## Se usa cuando el menú empieza a salir de la pantalla.
func dismiss() -> void:
	_dismissed = true
	_hovered = null
	_fade_to(0.0, fade_out_duration)


## Vuelve a vigilar los botones después de [method dismiss].
## Se usa cuando el menú vuelve a su sitio con ESC.
func resume() -> void:
	_dismissed = false


func _on_button_hovered(button: BaseButton) -> void:
	if _dismissed:
		return
	_hovered = button
	text = "- %s -" % _button_title(button)
	_fade_to(1.0, fade_in_duration)


func _on_button_unhovered(button: BaseButton) -> void:
	# Si el ratón ya está sobre otro botón, el texto es de ese otro.
	if _hovered != button:
		return
	_hovered = null
	_fade_to(0.0, fade_out_duration)


## "Play Button" -> "Play". Si el nombre no termina en " Button", se usa tal cual.
func _button_title(button: BaseButton) -> String:
	var title := String(button.name)
	if title.ends_with(" Button"):
		title = title.trim_suffix(" Button")
	return title


## Funde la opacidad hasta `target_alpha` en `duration` segundos.
## Si había otro fundido en curso, lo corta y empieza de la opacidad actual.
func _fade_to(target_alpha: float, duration: float) -> void:
	if _fade != null:
		_fade.kill()
	if duration <= 0.0:
		modulate.a = target_alpha
		_clear_text_if_idle()
		return
	_fade = create_tween()
	_fade.tween_property(self, "modulate:a", target_alpha, duration)
	if target_alpha == 0.0:
		_fade.tween_callback(_clear_text_if_idle)


## Vacía el texto cuando el fundido de salida termina y no hay botón debajo.
func _clear_text_if_idle() -> void:
	if _hovered == null:
		text = ""
