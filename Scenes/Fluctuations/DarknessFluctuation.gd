extends Node2D
## El nivel está casi a oscuras: el cursor ilumina solo su entorno.
##
## Pinta un [ColorRect] negro a pantalla completa con el shader
## [code]Darkness[/code], que deja transparente un círculo alrededor del cursor.
## El overlay va en su propio [CanvasLayer], por encima del CRT, para que la
## oscuridad cubra el nivel entero.

const SHADER := preload("res://Shaders/Darkness.gdshader")
## Capa del overlay: por encima del CRT (MainMode usa la 2).
const CAPA := 3

## Radio visible del glow, en fracción de la altura de la pantalla.
@export var glow_radius := 0.1
## Suavizado del borde del glow.
@export var softness := 0.03
## Corrimiento del glow respecto al cursor.
@export var offset_uv := Vector2(0.0, -0.01)

var _juego = null
var _capa: CanvasLayer = null
var _overlay: ColorRect = null
var _material: ShaderMaterial = null


func apply(juego) -> void:
	_juego = juego
	_capa = CanvasLayer.new()
	_capa.name = "DarknessLayer"
	_capa.layer = CAPA
	# El CanvasLayer cuelga de un autoload (raíz), así que dibuja en todo el
	# viewport sin que le afecte la cámara del nivel.
	_capa.visible = false
	add_child(_capa)

	_overlay = ColorRect.new()
	_overlay.name = "DarknessOverlay"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_capa.add_child(_overlay)

	_material = ShaderMaterial.new()
	_material.shader = SHADER
	_material.set_shader_parameter("glow_radius", glow_radius)
	_material.set_shader_parameter("softness", softness)
	_material.set_shader_parameter("offset_uv", offset_uv)
	_material.set_shader_parameter("screen_size", get_viewport().get_visible_rect().size)
	_overlay.material = _material


func remove() -> void:
	if _capa != null and is_instance_valid(_capa):
		_capa.queue_free()
	_capa = null
	_overlay = null
	_material = null
	_juego = null


func toggle(on: bool) -> void:
	if _capa != null and is_instance_valid(_capa):
		_capa.visible = on


func _process(_delta: float) -> void:
	if _capa == null or not _capa.visible or _juego == null:
		return
	var cursor = _juego.cursor_artificial()
	if cursor == null:
		return
	var vista := get_viewport().get_visible_rect().size
	if vista.x <= 0.0 or vista.y <= 0.0:
		return
	_material.set_shader_parameter("screen_size", vista)
	_material.set_shader_parameter("cursor_uv", _centro_del_puntero(cursor) / vista)


## Centro (en píxeles del canvas) del sprite del puntero. El nodo del cursor
## tiene su origen en la punta del sprite, así que el centro está media textura
## más abajo y a la derecha. El glow se corre un poco hacia la punta, que es
## donde el jugador apunta.
func _centro_del_puntero(cursor: Node2D) -> Vector2:
	var xform := cursor.get_global_transform_with_canvas()
	var sprite := cursor.get_node_or_null("CursorNormal") as Sprite2D
	if sprite == null or sprite.texture == null:
		return xform.origin
	var mitad: Vector2 = Vector2(sprite.texture.get_size()) * 0.5
	# Hacia la izquierda del centro del sprite: la punta queda a ese lado.
	var centro: Vector2 = sprite.position + mitad - Vector2(mitad.x * 0.5, 0.0)
	return xform * centro
