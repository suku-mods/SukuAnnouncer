extends Node
## SukuAnnouncer: arena-shooter announcer for power-up stuns in races.
##
## RaceManager emits attack_landed(attacker, target, kind) for every power-up
## hit; online the host broadcasts it and every guest's game emits it again
## (game_network.gd "attack"). So each player with the mod counts the same
## hits and hears the same announcements, without packets of its own.
##
## Per attacker:
##   multi kill  stuns less than MULTI_WINDOW seconds apart: 2 stuns call the
##               first line of MULTI_ORDER, 3 the second, and so on; past the
##               end the last one repeats
##   streak      stuns since it was last stunned itself: 3, 5, 7... call the
##               lines of STREAK_ORDER in turn, then ownage every 2 more
##   first blood the first stun of the race
## Only lines with a sound file in assets/ take part, so adding or removing a
## file changes the calls. With no sound files at all (assets/ is not in the
## repository), the DEFAULT_LINES are called as text only. A stun plays one line: the
## multi kill over a streak line over first blood. A new call cuts off the one
## still playing; there is no queue.
## The watch (time domain) is ignored: it hits everyone.
##
## Your current streak is shown above the speed on the race HUD (a label added
## to the HUD's "SpeedPanel"; each split-screen HUD shows its own kart).

const ID := "suku_announcer"
const MULTI_WINDOW := 4.0
const DUPLICATE_WINDOW_MS := 250
const SOUND_FORMATS := ["ogg", "wav", "mp3"]
## Streak counter, in the HUD speed panel's coordinates (the speed number is
## at (12, -3)).
const COUNTER_POSITION := Vector2(14, -30)
const COUNTER_ON := Color(1.0, 0.73, 0.35)
const COUNTER_OFF := Color(0.85, 0.81, 0.72, 0.7)

## The lines called when assets/ has no sound files.
const DEFAULT_LINES := ["first_blood", "double_kill", "triple_kill", "mega_kill", "monster_kill",
	"rampage", "killing_spree", "dominating", "godlike", "ownage"]
const MULTI_ORDER := ["double_kill", "triple_kill", "mega_kill", "monster_kill", "mayhem", "rampage", "carnage"]
const STREAK_ORDER := ["killing_spree", "dominating", "massacre", "godlike"]
const TEXT := {
	"first_blood": "FIRST BLOOD", "double_kill": "DOUBLE KILL", "triple_kill": "TRIPLE KILL",
	"mega_kill": "MEGA KILL", "mayhem": "MAYHEM", "carnage": "CARNAGE",
	"killing_spree": "KILLING SPREE", "rampage": "RAMPAGE", "dominating": "DOMINATING",
	"massacre": "MASSACRE", "godlike": "GODLIKE", "ownage": "OWNAGE",
	"monster_kill": "MONSTER KILL",
}

var mod_dir: String
var loader: Node

var _sounds := {}
var _lines := {}  # name -> true: the lines that take part
var _player: AudioStreamPlayer
var _multi_lines: Array[String] = []
var _streak_lines: Array[String] = []
var _race: Node
var _no_stun_kinds: Array[int] = []
var _characters: GDScript

var _streak := {}      # kart instance id -> stuns since last stunned
var _multi := {}       # kart instance id -> {count, time}
var _first_done := false
var _recent := {}      # "attacker|target|kind" -> msec

var _layer: CanvasLayer
var _counters := {}  # SpeedPanel instance id -> {label, hud, shown}
var _panel_search := 0.0
var _center: Label
var _center_tween: Tween


func _mod_init() -> void:
	_load_sounds()
	var item_db := load("res://items/item_db.gd") as GDScript
	if item_db != null:
		var kinds: Dictionary = item_db.get_script_constant_map().get("Kind", {})
		if kinds.has("FROG_HAT"):
			_no_stun_kinds.append(int(kinds.FROG_HAT))  # puts a hat on, no stun
		if kinds.has("WATCH"):
			_no_stun_kinds.append(int(kinds.WATCH))  # time domain: hits everyone
	_characters = load("res://kart/characters/character_db.gd") as GDScript


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_player = AudioStreamPlayer.new()
	_player.bus = "SFX"
	add_child(_player)
	_build_ui()
	loader.race_loaded.connect(_on_race_loaded)
	loader.race_started.connect(func(_race_node: Node) -> void: _reset())
	loader.race_left.connect(_on_race_left)


# --- Sounds -----------------------------------------------------------------------

## assets/<name>.ogg|wav|mp3 for every line in TEXT.
func _load_sounds() -> void:
	for name in TEXT:
		var stream := _find_stream(mod_dir.path_join("assets"), name)
		if stream != null:
			_sounds[name] = stream
			_lines[name] = true
	if _sounds.is_empty():
		for name in DEFAULT_LINES:
			_lines[name] = true
	for name in MULTI_ORDER:
		if _lines.has(name):
			_multi_lines.append(name)
	for name in STREAK_ORDER:
		if _lines.has(name):
			_streak_lines.append(name)
	if _sounds.is_empty():
		loader.log_info("%s: no sounds in assets/, announcements as text only" % ID)
	else:
		loader.log_info("%s: %d announcements (%s)" % [ID, _sounds.size(), ", ".join(PackedStringArray(_sounds.keys()))])


## The first of <name>.ogg|wav|mp3 in `dir` that decodes, or null.
func _find_stream(dir: String, name: String) -> AudioStream:
	for ext in SOUND_FORMATS:
		var path := dir.path_join("%s.%s" % [name, ext])
		if FileAccess.file_exists(path):
			var stream: AudioStream = loader.load_audio(path)
			if stream != null:
				return stream
	return null


## Plays at once, cutting off any line still playing.
func _announce(name: String) -> void:
	if not _sounds.has(name):
		return  # text only
	_player.stop()
	_player.stream = _sounds[name]
	_player.volume_db = float(loader.get_setting(ID, "volume"))
	_player.play()


# --- Race -------------------------------------------------------------------------

func _process(delta: float) -> void:
	_update_counters(delta)


## Also after a restart: the loader reports the new race manager.
func _on_race_loaded(race: Node) -> void:
	_race = race if race.has_signal("attack_landed") else null
	_reset()
	if _race != null and not _race.attack_landed.is_connected(_on_attack):
		_race.attack_landed.connect(_on_attack)
		loader.log_info("%s: listening to the race" % ID)


func _on_race_left() -> void:
	_race = null
	_reset()


func _reset() -> void:
	_streak.clear()
	_multi.clear()
	_recent.clear()
	_first_done = false
	_player.stop()
	for entry in _counters.values():
		if is_instance_valid(entry.label):
			entry.label.queue_free()
	_counters.clear()


func _on_attack(attacker: Node, target: Node, kind: int) -> void:
	if not is_instance_valid(attacker) or not is_instance_valid(target) or attacker == target:
		return
	if kind in _no_stun_kinds:
		return
	# The same hit can reach a guest twice (own simulation and the host's broadcast).
	var key := "%d|%d|%d" % [attacker.get_instance_id(), target.get_instance_id(), kind]
	var now := Time.get_ticks_msec()
	if now - int(_recent.get(key, -100000)) < DUPLICATE_WINDOW_MS:
		return
	_recent[key] = now

	var a := attacker.get_instance_id()
	_streak[target.get_instance_id()] = 0  # being stunned ends your streak
	_streak[a] = int(_streak.get(a, 0)) + 1
	var multi: Dictionary = _multi.get(a, {"count": 0, "time": -100.0})
	var seconds := now / 1000.0
	multi.count = int(multi.count) + 1 if seconds - float(multi.time) <= MULTI_WINDOW else 1
	multi.time = seconds
	_multi[a] = multi

	if not bool(attacker.get_meta("human_player", true)) and not bool(loader.get_setting(ID, "announce_ai")):
		_first_done = true  # an AI took first blood; nobody else gets it
		return

	var line := ""
	if not _first_done:
		_first_done = true
		if _lines.has("first_blood"):
			line = "first_blood"
	var streak: int = _streak[a]
	var step := (streak - 3) / 2  # streak 3 -> 0, 5 -> 1, 7 -> 2...
	if int(multi.count) >= 2 and not _multi_lines.is_empty():
		line = _multi_lines[mini(int(multi.count) - 2, _multi_lines.size() - 1)]
	elif streak >= 3 and streak % 2 == 1:
		if step < _streak_lines.size():
			line = _streak_lines[step]
		elif _lines.has("ownage"):
			line = "ownage"

	if line.is_empty():
		return
	loader.log_info("%s: %s for %s" % [ID, line, loader.describe_kart(attacker)])
	_announce(line)
	if bool(loader.get_setting(ID, "center_text")):
		_show_center("%s\n%s" % [TEXT[line], _name(attacker)])


## Online: the player's name. Offline (P1, CPU3...): the character's name.
func _name(kart: Node) -> String:
	var raw: Variant = kart.get("racer_name")
	var name := str(kart.name) if raw == null else str(raw)
	var generic := name.is_empty() or name.begins_with("CPU") or (name.length() <= 3 and name.begins_with("P"))
	if generic and _characters != null and "character_id" in kart:
		var character := str(_characters.call("display_name", str(kart.character_id)))
		if not character.is_empty():
			return character
	return name


# --- On screen ----------------------------------------------------------------------

func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 60
	add_child(_layer)
	_center = Label.new()
	_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center.add_theme_font_size_override("font_size", 44)
	_center.add_theme_color_override("font_color", Color(1.0, 0.36, 0.22))
	_center.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_center.add_theme_constant_override("outline_size", 12)
	_center.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_center.position = Vector2(-400, 120)
	_center.size = Vector2(800, 120)
	_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center.modulate.a = 0.0
	_layer.add_child(_center)


func _show_center(text: String) -> void:
	_center.text = text
	if _center_tween != null:
		_center_tween.kill()
	_center.modulate.a = 1.0
	_center.scale = Vector2.ONE * 1.25
	_center.pivot_offset = _center.size * 0.5
	_center_tween = _center.create_tween()
	_center_tween.tween_property(_center, "scale", Vector2.ONE, 0.15)
	_center_tween.tween_interval(1.6)
	_center_tween.tween_property(_center, "modulate:a", 0.0, 0.5)


# --- Streak counter on the HUD -------------------------------------------------------

## Find each HUD's speed panel (the race HUD builds it after the race scene
## loads) and keep a "STREAK n" label above the speed number.
func _update_counters(delta: float) -> void:
	if _race == null:
		return
	_panel_search -= delta
	if _panel_search <= 0.0:
		_panel_search = 1.0
		for panel in get_tree().root.find_children("SpeedPanel", "", true, false):
			if not _counters.has(panel.get_instance_id()):
				_add_counter(panel)
	for id in _counters.keys():
		var entry: Dictionary = _counters[id]
		var label: Label = entry.label
		if not is_instance_valid(label):
			_counters.erase(id)
			continue
		var kart: Node = entry.hud.get("player") if is_instance_valid(entry.hud) else null
		label.visible = bool(loader.get_setting(ID, "show_counter")) and is_instance_valid(kart)
		if not label.visible:
			continue
		var streak := int(_streak.get(kart.get_instance_id(), 0))
		if streak != int(entry.shown):
			entry.shown = streak
			label.text = "STREAK  %d" % streak
			label.add_theme_color_override("font_color", COUNTER_ON if streak > 0 else COUNTER_OFF)
			if streak > 0:
				label.scale = Vector2.ONE * 1.35
				label.create_tween().tween_property(label, "scale", Vector2.ONE, 0.25)


func _add_counter(panel: Node) -> void:
	var hud := panel.get_parent()
	while hud != null and not ("_speed_label" in hud and "player" in hud):
		hud = hud.get_parent()
	if hud == null:
		return
	var label := Label.new()
	label.name = "KillstreakCounter"
	label.text = "STREAK  0"
	label.position = COUNTER_POSITION
	label.size = Vector2(200, 30)
	label.pivot_offset = Vector2(0, 15)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Same look as the HUD's "km/h" text next to the speed.
	var unit := panel.get_node_or_null("SpeedUnit") as Label
	if unit != null and unit.has_theme_font_override("font"):
		label.add_theme_font_override("font", unit.get_theme_font("font"))
	label.add_theme_font_size_override("font_size", 22)
	label.add_theme_color_override("font_color", COUNTER_OFF)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	label.add_theme_constant_override("outline_size", 4)
	panel.add_child(label)
	_counters[panel.get_instance_id()] = {"label": label, "hud": hud, "shown": -1}
