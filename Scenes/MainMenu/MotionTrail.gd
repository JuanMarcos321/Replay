extends Node2D
## Rastro escalonado para todo lo que se mueve: un solo nodo vigila a todos los
## objetos que estén en el grupo [code]motion_trail[/code] y cada vez que uno
## avanza [member spacing] píxeles deja una copia suya en el sitio donde estaba.
## La copia se desvanece poco a poco, igual que el rastro del ratón.
## Para dar el efecto a cualquier objeto basta con añadirlo a ese grupo (en el
## panel Nodos: Nodo > Grupos, o en código con [code]add_to_group("motion_trail")[/code]).
## No hace falta ningún nodo por objeto: este nodo se coloca una vez en la escena,
## antes de lo que se mueve, para que las copias se dibujen por debajo.
## Mientras un objeto está quieto no deja ninguna copia.

## Nombre del grupo de los objetos que dejan rastro.
const GROUP := &"motion_trail"

## Píxeles de canvas que hay que recorrer para dejar una copia nueva.
@export var spacing := 6.0
## Segundos que tarda una copia en desvanecerse.
@export var lifetime := 0.15
## Opacidad inicial de cada copia.
@export_range(0.0, 1.0) var alpha := 0.3

## Último sitio (en píxeles de canvas) donde se dejó una copia, por objeto.
var _last_positions := {}


func _process(_delta: float) -> void:
	for node in get_tree().get_nodes_in_group(GROUP):
		var target := node as CanvasItem
		if target == null or not target.is_inside_tree():
			_last_positions.erase(node.get_instance_id())
			continue
		if not target.is_visible_in_tree():
			continue
		var id := target.get_instance_id()
		var screen_position := target.get_global_transform_with_canvas().origin
		if not _last_positions.has(id):
			_last_positions[id] = screen_position
			continue
		if screen_position.distance_to(_last_positions[id]) < spacing:
			continue
		_last_positions[id] = screen_position
		_spawn_ghost(target)


## Crea una copia de la imagen actual del objeto, la coloca en el mismo sitio
## que él y la desvanece hasta borrarla.
func _spawn_ghost(target: CanvasItem) -> void:
	var ghost: CanvasItem = null
	if target is Node2D:
		ghost = _make_node2d_ghost(target as Node2D)
	elif target is Control:
		ghost = _make_control_ghost(target as Control)
	if ghost == null:
		return
	# Marca para reconocer las copias del rastro.
	ghost.set_meta("motion_trail", true)
	add_child(ghost)
	ghost.modulate = Color(ghost.modulate.r, ghost.modulate.g, ghost.modulate.b, alpha)
	var tween := ghost.create_tween()
	tween.tween_property(ghost, "modulate:a", 0.0, lifetime)
	tween.tween_callback(ghost.queue_free)


## Copia de un elemento hecho de sprites (el logo): se copian los sprites
## visibles con su fotograma de animación, tamaño y sitio actuales.
func _make_node2d_ghost(source: Node2D) -> Node2D:
	var ghost := Node2D.new()
	ghost.transform = get_global_transform().affine_inverse() * source.get_global_transform()
	ghost.z_index = source.z_index
	ghost.z_as_relative = source.z_as_relative
	for child in source.get_children():
		var sprite := child as Sprite2D
		if sprite == null or not sprite.visible or sprite.texture == null:
			continue
		var copy := Sprite2D.new()
		copy.texture = sprite.texture
		copy.hframes = sprite.hframes
		copy.vframes = sprite.vframes
		copy.frame = sprite.frame
		copy.frame_coords = sprite.frame_coords
		copy.centered = sprite.centered
		copy.offset = sprite.offset
		copy.flip_h = sprite.flip_h
		copy.flip_v = sprite.flip_v
		copy.modulate = sprite.modulate
		copy.transform = sprite.transform
		ghost.add_child(copy)
	return ghost


## Copia de un elemento con Controles (la fila de botones): se duplica tal cual
## en su sitio actual y se le quita la entrada para que la copia no reciba
## clics ni foco.
func _make_control_ghost(source: Control) -> Control:
	var ghost := source.duplicate() as Control
	if ghost == null:
		return null
	ghost.name = "TrailGhost"
	# El original se ve escalado alrededor de su pivote. La copia conserva ese
	# pivote y la misma escala, así que su esquina se calcula quitando el giro
	# del pivote para que caiga justo encima del original.
	var target := get_global_transform().affine_inverse() * source.get_global_transform()
	ghost.position = target.origin - source.pivot_offset + target.basis_xform(source.pivot_offset)
	_disable_input(ghost)
	return ghost


func _disable_input(node: Node) -> void:
	if node is Control:
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	if node is BaseButton:
		(node as BaseButton).focus_mode = Control.FOCUS_NONE
	for child in node.get_children():
		_disable_input(child)
