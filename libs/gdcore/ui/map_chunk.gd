class_name MapChunk
extends Node2D
## A cached block of the map (MapRenderer.CHUNK x CHUNK cells): the ground and
## everything fixed on it is drawn once into this node's draw list and replayed
## every frame until the renderer marks the chunk dirty (queue_redraw).
## Chunks sit behind the renderer, which draws the parts that change every
## frame (fog, borders, cities, units) on top.

var renderer: MapRenderer
var key: Vector2i            # chunk coordinates in unwrapped cells
var layer: int = 0           # 0 ground, 1 what stands on it


func _draw() -> void:
	if renderer != null:
		renderer.draw_chunk(self, key)
