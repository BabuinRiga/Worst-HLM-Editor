extends BaseSprite
class_name ElevatorSprite

const SPRITE_ID := 1512
const HM_OFFSET := Vector2(-16, 0)
const FALLBACK_SIZE := Vector2(105, 72)
const SILHOUETTE_FILL := Color(0.0, 0.8, 1.0, 0.35)
const PLAYER_SILHOUETTE_COLOR := Color(0.0, 0.8, 1.0, 0.7)

var target_floor:      int
var transition_offset: Vector2i

func _init(_target_floor: int, _transition_offset: Vector2i) -> void:
	z_index           = 999
	target_floor      = _target_floor
	transition_offset = _transition_offset
	mode              = LevelTab.Modes.MAIN

func _ready() -> void:
	super._ready()
	var def := Defs.get_sprite_def(SPRITE_ID)
	if def and not def.frames.is_empty():
		texture = def.frames[-1]
		offset  = HM_OFFSET # не ебу как по другому фиксить
	flip_v = true

func _draw() -> void:
	super._draw()
	if mode != level_tab.current_mode:
		return
	if View.show_outline: draw_rect(get_rect(), Color.WHITE, false)
	if self in Selection.selected:
		if transition_offset == Vector2i.ZERO: return
		var local_offset := Vector2(transition_offset).rotated(-rotation)
		var cabin_center := get_cabin_center()
		var player_def := Defs.get_sprite_def(TransitionSprite.PLAYER_SPRITE_ID)
		if player_def and not player_def.frames.is_empty():
			var p_tex = player_def.frames[0]
			var p_offset = p_tex.get_size() / 2.0
			var exact_angle = (-local_offset).angle() if local_offset != Vector2.ZERO else 0.0
			var look_angle = snapped(exact_angle, PI / 2.0)
			draw_set_transform(local_offset + cabin_center, look_angle, Vector2.ONE)
			draw_texture(p_tex, -p_offset, PLAYER_SILHOUETTE_COLOR)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

static func get_sprite_texture() -> Texture2D:
	var def := Defs.get_sprite_def(SPRITE_ID)
	if def and not def.frames.is_empty():
		return def.frames[-1]
	return null

static func get_cabin_center() -> Vector2:
	var tex := get_sprite_texture()
	var sz := tex.get_size() if tex else FALLBACK_SIZE
	return HM_OFFSET + sz / 2.0

static func draw_silhouette(
	canvas: CanvasItem,
	pos: Vector2,
	rot: float,
	fill_color: Color = SILHOUETTE_FILL
) -> void:
	var tex := get_sprite_texture()
	var sz := tex.get_size() if tex else FALLBACK_SIZE
	if tex:
		canvas.draw_set_transform(pos, rot, Vector2(1.0, -1.0))
		canvas.draw_texture(tex, Vector2(HM_OFFSET.x, -HM_OFFSET.y - sz.y), fill_color)
	else:
		canvas.draw_set_transform(pos, rot, Vector2.ONE)
		canvas.draw_rect(Rect2(HM_OFFSET, sz), fill_color)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
