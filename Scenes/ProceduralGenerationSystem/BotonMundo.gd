extends Sprite2D
## Botón dibujado en el mundo, no es un Control.
##
## Vive sobre el mapa (en el centro de la sala) y se pinta como sprite para que
## la cámara lo encuadre junto con el nivel. Cambia a su textura de hover cuando
## el puntero real lo toca y emite [signal presionado] al hacer clic. El puntero
## visible es el [code]Cursor[/code] artificial, que sigue al ratón, así que el
## hover y el clic coinciden con lo que ve el jugador.

## Se emite al hacer clic izquierdo sobre el botón (solo si está visible).
signal presionado

## Textura que se muestra mientras el puntero está encima.
@export var textura_hover: Texture2D

var _textura_normal: Texture2D
var _encima := false


func _ready() -> void:
	_textura_normal = texture


func _process(_delta: float) -> void:
	var dentro := visible and _textura_normal != null \
			and _dentro(to_local(get_global_mouse_position()))
	if dentro == _encima:
		return
	_encima = dentro
	texture = textura_hover if _encima and textura_hover != null else _textura_normal


func _dentro(punto_local: Vector2) -> bool:
	var mitad := _textura_normal.get_size() * 0.5
	return Rect2(-mitad, _textura_normal.get_size()).has_point(punto_local)


func _unhandled_input(evento: InputEvent) -> void:
	if not visible or not _encima:
		return
	var clic := evento as InputEventMouseButton
	if clic != null and clic.pressed and clic.button_index == MOUSE_BUTTON_LEFT:
		presionado.emit()
