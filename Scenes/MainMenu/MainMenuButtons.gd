extends Control
## Mantiene la fila de botones centrada a cualquier resolución.
## La fila va escalada x2 (los sprites vienen a media resolución), y una Control
## escalada sigue midiendo lo mismo para el layout, así que se centra a mano.

## Altura del centro de la fila como parte de la pantalla.
## 0.5 = justo en el medio. 0.75 = mitad de la parte de abajo.
@export_range(0.4, 1.0, 0.005) var vertical_center := 0.78

@onready var _buttons: HBoxContainer = $HBoxContainer


func _ready() -> void:
	resized.connect(_center_buttons)
	_buttons.resized.connect(_center_buttons)
	_buttons.child_entered_tree.connect(func(_node: Node) -> void: _center_buttons())
	_center_buttons()


func _center_buttons() -> void:
	# Tamaño sin escalar de la fila (lo que ocupan los botones a escala 1).
	_buttons.size = _buttons.get_combined_minimum_size()
	# Con el pivote en el centro, la escala x2 crece igual hacia los dos lados.
	_buttons.pivot_offset = _buttons.size * 0.5
	_buttons.position = Vector2(
		(size.x - _buttons.size.x) * 0.5,
		size.y * vertical_center - _buttons.size.y * 0.5)
