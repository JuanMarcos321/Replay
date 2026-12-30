extends Control
## Mantiene la fila de botones centrada a cualquier resolución.
## La fila va escalada x2 (los sprites vienen a media resolución), y una Control
## escalada sigue midiendo lo mismo para el layout, así que se centra a mano.

## Altura del centro de la fila como parte de la pantalla.
## 0.5 = justo en el medio. 0.75 = mitad de la parte de abajo.
@export_range(0.4, 1.0, 0.005) var vertical_center := 0.78
## Escala de la fila. Si a esta escala no cabe en el ancho de la pantalla, se achica.
@export_range(0.5, 4.0, 0.05) var buttons_scale := 2.0

@onready var _buttons: HBoxContainer = $HBoxContainer


func _ready() -> void:
	resized.connect(_layout_buttons)
	_buttons.resized.connect(_layout_buttons)
	_buttons.child_entered_tree.connect(func(_node: Node) -> void: _layout_buttons())
	_layout_buttons()


func _layout_buttons() -> void:
	# Tamaño sin escalar de la fila: lo que ocupan los botones a escala 1.
	var row_size: Vector2 = _buttons.get_combined_minimum_size()
	_buttons.size = row_size
	# Nunca se sale de la pantalla: si a escala x2 no cabe a lo ancho, se achica lo justo.
	_buttons.scale = Vector2.ONE * minf(buttons_scale, size.x / maxf(row_size.x, 1.0))
	# Con el pivote en el centro, la escala crece igual hacia todos los lados.
	_buttons.pivot_offset = row_size * 0.5
	_buttons.position = Vector2(
		(size.x - row_size.x) * 0.5,
		size.y * vertical_center - row_size.y * 0.5)
