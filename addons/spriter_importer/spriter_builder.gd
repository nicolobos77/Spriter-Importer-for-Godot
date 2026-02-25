class_name SpriterBuilder

static func build_scene(data: Dictionary) -> Array[PackedScene]:
	var scenes: Array[PackedScene] = []
	for entity in data.get("entities", []):
		var root = _create_entity_root(entity)
		root.set_meta("data",data)
		_build_static_pose(data, entity, root)

		var packed = PackedScene.new()
		packed.pack(root)
		scenes.append(packed)
	return scenes
	
static func _create_entity_root(entity: Dictionary) -> Node2D:
	#var root = CharacterBody2D.new()
	var root = Node2D.new()
	root.name = entity.get("name", "Entity")
	root.z_as_relative = false
	root.y_sort_enabled = false
	
	root.set_script(load("res://addons/spriter_importer/spriter_entity_runtime.gd"))
	
	var skeleton = Node2D.new()
	skeleton.name = "Skeleton"
	skeleton.set_meta("path",NodePath("Skeleton"))
	
	var slots = Node2D.new()
	slots.z_as_relative = false
	slots.y_sort_enabled = false
	slots.name = "Slots"
	root.add_child(slots)

	root.set_meta("skeleton", skeleton)
	root.set_meta("slots", slots)
	
	return root

static func spriter_curve_to_godot(curves: String) -> Animation.InterpolationType:
	if "instant" in curves:
		return Animation.INTERPOLATION_NEAREST
	if "bezier" in curves:
		return Animation.INTERPOLATION_CUBIC
	if "cubic" in curves or "quadratic" in curves:
		return Animation.INTERPOLATION_CUBIC
	return Animation.INTERPOLATION_LINEAR

static func _build_static_pose(
	data: Dictionary,
	entity: Dictionary,
	root: Node2D
) -> void:
	var audio_player = AudioStreamPlayer.new()
	audio_player.name = "AudioPlayer"
	root.add_child(audio_player)
	audio_player.owner = root
	
	var anim_player = AnimationPlayer.new()
	anim_player.name = "AnimationPlayer"
	root.add_child(anim_player)
	anim_player.owner = root

	var animations = entity.get("animations", [])
	if animations.is_empty():
		return

	var obj_info = entity.get("obj_info",[])
	var anim = animations[0]
	var mainline = anim.get("mainline", {})
	var timeline = anim.get("timeline", {})
	var keys = mainline.get("key", [])
	if keys.is_empty():
		return

	var first_key = keys[0]
	
	var skeleton: Node2D = root.get_meta("skeleton")
	var slots : Node2D = root.get_meta("slots")
	
	var bone_nodes = {}
	var box_nodes = {}
	for name in obj_info.keys():
		var info = obj_info[name]
		var type = info.get("type","sprite")
		match(type):
			"bone":
				var base_length = info.get("length",1)
				var bone = Node2D.new()
				var spr = Sprite2D.new()
				spr.texture = load("res://assets/sprites/spr_bone.png")
				spr.offset = Vector2(16,0)
				spr.scale = Vector2(base_length/32,1)
				bone.add_child(spr)
				bone.name = name
				skeleton.add_child(bone)
				bone_nodes[name] = bone
				bone.position = Vector2.ZERO
				bone.set_meta("base_length",base_length)
			"box":
				var piv_x = info.get("pivot_x",0.0)
				var piv_y = info.get("pivot_y",0.0)
				var box = CollisionShape2D.new()
				box.name = name
				box.shape = RectangleShape2D.new()
				box.shape.size = info.get("size",Vector2(1.0,1.0))
				box_nodes[name] = box
				root.add_child(box)
	root.add_child(skeleton)
	
	var slot_nodes = {}
	
	_build_sprites(animations,slots,slot_nodes,data)
	
	root.set_meta("bone_nodes", bone_nodes)
	root.set_meta("box_nodes",box_nodes)
	root.set_meta("bones_data", entity.get("bones", {}))
	
	for bone in bone_nodes:
		var bone_node : Node2D = bone_nodes[bone]
		for child in bone_node.get_children():
			child.owner = root
		bone_node.owner = root
	for box in box_nodes:
		box_nodes[box].owner = root
	for spr in slot_nodes:
		slot_nodes[spr].owner = root
	slots.owner = root
	skeleton.owner = root
	
	var library = AnimationLibrary.new()
	anim_player.add_animation_library("", library)

	for animat in animations:
		var tracks = {
			"bone": {},
			"obj": {}
		}
		var animation = Animation.new()
		animation.length = float(animat.get("length", 0.0))
		animation.step = 0.0
		
		var looping = animat.get("looping",true)
		animation.loop_mode = Animation.LOOP_LINEAR if looping else Animation.LOOP_NONE
		var mainlines = animat.get("mainline",{})
		var timelines = animat.get("timeline",[])
		
		var method_track = animation.add_track(Animation.TYPE_METHOD)
		var sound_path = NodePath(".")
		animation.track_set_path(method_track, sound_path)
				
		for soundline in animat.get("soundline", []):
			for key in soundline.get("keys", []):
				var sound_id = key.get("sound_id", "")
				
				var stream = _get_or_load_sound(data, sound_id)
				if stream == null:
					continue

				animation.track_insert_key(
					method_track,
					key.get("time", 0.0),
					{
						"method": "_play_spriter_sound",
						"args": [ sound_id ]
					}
				)

				
		var m_keys = mainlines.get("key",[])
		var first_keys = {
			"bone": {},
			"obj": {}
		}

		var last_keys = {
			"bone": {},
			"obj": {}
		}
		var last_rot = {
			"bone": {},
			"obj": {}
		}
		for main_kindex in m_keys.size():
			var main_key = m_keys[main_kindex]
			var key_time = float(main_key.get("time",0))
			var bone_refs = main_key.get("bone_ref",[])
			var obj_refs = main_key.get("object_ref",[])
			for bone_ref in bone_refs:
				var bone_key = int(bone_ref.get("key",0))
				var timeline_id = int(bone_ref.get("timeline",0))
				var tl = timelines[timeline_id]
				var ttype = tl.get("object_type","sprite")
				var bone_name = tl.get("name")
				var obj_id = int(tl.get("obj",0))
				var tkeys = tl.get("key",[])
				if ttype == "bone" and tkeys.size() > bone_key:
					var tkey = tkeys[bone_key]
					var is_first = not last_rot["bone"].has(bone_name)
					
					var curve = tkey.get("curve_type", "linear")
					var interpolation : Animation.InterpolationType = spriter_curve_to_godot(curve)
					var bone = tkey.get("bone",{})
					var spin =  int(tkey.get("spin",1))
					var angle = float(bone.get("angle",0.0))
					var target_rot = -deg_to_rad(angle)
					var prev_rot = last_rot["bone"].get(bone_name, target_rot)
					var obx = float(bone.get("x",0.0))
					var oby = float(bone.get("y",0.0))
					var sx = float(bone.get("scale_x",1.0))
					var sy = float(bone.get("scale_y",1.0))
					
					var time = float(tkey.get("time",0)) / 1000.0
					var rbone = bone_nodes.get(str(bone_name))
					if rbone == null:
						continue
					var base_length = rbone.get_meta("base_length")
					var parent_sx = 1.0
					var parent_sy = 1.0
					
					var parent_bref_id = int(bone_ref.get("parent",-1))
					var parent = null
					if parent_bref_id != -1:
						var par_bref = bone_refs[parent_bref_id]
						var par_tl_id = int(par_bref.get("timeline",0))
						var par_tl = timelines[par_tl_id]
						var par_name = par_tl.get("name")
						parent = bone_nodes.get(par_name)
						if(rbone.get_parent() != parent):
							parent_sx = parent.get_meta("scale_x",1.0)
							parent_sy = parent.get_meta("scale_y",1.0)
							rbone.owner = null
							rbone.get_parent().remove_child(rbone)
							parent.add_child(rbone)
							rbone.owner = root
					
					var xscale = sx * abs(parent_sx)
					
					#var length = base_length * abs(parent_sx)
					rbone.set_meta("scale_x",abs(parent_sx) * sx)
					rbone.set_meta("scale_y",abs(parent_sy) * sy)
					rbone.scale = Vector2(xscale,xscale)
					
					var btrack = _ensure_bone_tracks(animation, tracks["bone"], bone_name, rbone)
					var fixed_rot: float
					
					if is_first:
						fixed_rot = target_rot
					else:
						fixed_rot = spriter_fix_angle(
							prev_rot,
							target_rot,
							spin
						)
					var fixed_pos = Vector2(
						obx * parent_sx,
						-oby * parent_sx
					)
					
					#rbone.scale = Vector2.ONE
					
					if sx < 0:
						rbone.rotation += PI
					
					last_rot["bone"][bone_name] = fixed_rot
					animation.track_insert_key(btrack.rot, time, fixed_rot)
					animation.track_insert_key(btrack.pos,time,fixed_pos)
					animation.track_set_interpolation_type(btrack.pos,interpolation)
					animation.track_set_interpolation_type(btrack.rot,interpolation)

					if not first_keys["bone"].has(bone_name):
						first_keys["bone"][bone_name] = {
							"pos" : fixed_pos,
							"rot": fixed_rot,
							"spin": spin
						}

					last_keys["bone"][bone_name] = {
						"pos": fixed_pos,
						"rot": fixed_rot,
						"spin": spin
					}
			for obj_ref in obj_refs:
				var obj_id = int(obj_ref.get("id",0))
				var obj_key = int(obj_ref.get("key",0))
				var timeline_id = int(obj_ref.get("timeline",0))
				var z_index = int(obj_ref.get("z_index",0))
				var tl = timelines[timeline_id]
				var ttype = tl.get("object_type","sprite")
				var tname = tl.get("name")
				var tkeys = tl.get("key",[])
				if ttype == "sprite" and tkeys.size() > obj_key:
					var tkey = tkeys[obj_key]
					var obj = tkey.get("object",{})
					var spin =  int(tkey.get("spin",1))
					var angle = float(obj.get("angle",0.0))
					var target_rot = -deg_to_rad(angle)
					var prev_rot = last_rot["obj"].get(timeline_id, target_rot)
					var alpha = obj.get("a",1.0)
					var obx = float(obj.get("x",0.0))
					var oby = float(obj.get("y",0.0))
					var sx = float(obj.get("scale_x",1.0))
					var sy = float(obj.get("scale_y",1.0))
					
					var flip_h = sx < 0.0
					var flip_v = sy < 0.0

					sx = abs(sx)
					sy = abs(sy)
					
					var file = int(obj.get("file",-1))
					var folder = int(obj.get("folder",-1))
					var sprite_data = _get_sprite_data(data, folder, file)
					var pivot = sprite_data.get("pivot",Vector2.ZERO)
					var size = sprite_data.get("size",Vector2.ZERO)
					
					var time = float(main_key.get("time",0)) / 1000.0
					var robj : Node2D = slot_nodes.get(str(tname))
					if robj == null:
						continue
					
					var px = pivot.x
					var py = pivot.y
					var w = size.x
					var h = size.y

					var offset = Vector2(
						-px * w,
						-(1.0 - py) * h
					)
					robj.offset = offset
					robj.visible = true
					var parent_bref_id = int(obj_ref.get("parent",-1))
					var parent = null
					var parent_sx = 1.0
					var parent_sy = 1.0
					if parent_bref_id != -1:
						var par_bref = bone_refs[parent_bref_id]
						var par_tl_id = int(par_bref.get("timeline",0))
						var par_tl = timelines[par_tl_id]
						var par_name = par_tl.get("name")
						
						parent = bone_nodes.get(par_name)
						if(robj.get_parent() != parent):
							parent_sx = parent.get_meta("scale_x",1.0)
							parent_sy = parent.get_meta("scale_y",1.0)
							robj.owner = null
							robj.get_parent().remove_child(robj)
							parent.add_child(robj)
							robj.owner = root
					robj.z_as_relative = false
					robj.y_sort_enabled = false

					var fixed_obj_pos = Vector2(
						obx * parent_sx,
						-oby * parent_sx
					)
					
					var xscale = sx * abs(parent_sx)
					var yscale = sy * abs(parent_sy)
					
					var otrack = _ensure_obj_tracks(animation, tracks["obj"], timeline_id, robj)
					animation.track_insert_key(otrack.pos,time,fixed_obj_pos)
					animation.track_insert_key(otrack.z_index,time,z_index)
					animation.track_insert_key(otrack.flip_h, time, flip_h)
					animation.track_insert_key(otrack.flip_v, time, flip_v)
					animation.track_insert_key(otrack.scale, time, Vector2(xscale,yscale))
					
					if not sprite_data.is_empty():
						var tex = _get_or_load_texture(data, sprite_data)
						if tex != null:
							animation.track_insert_key(otrack.tex, time, tex)
					var fixed_rot = spriter_fix_angle(
						prev_rot,
						target_rot,
						spin
					)
					last_rot["obj"][timeline_id] = fixed_rot
					animation.track_insert_key(otrack.rot, time, fixed_rot)
					
					if not first_keys["obj"].has(timeline_id):
						first_keys["obj"][timeline_id] = {
							"pos": fixed_obj_pos,
							"rot": fixed_rot,
							"scale": Vector2(xscale,yscale),
							"spin": spin
						}

					last_keys["obj"][timeline_id] = {
						"pos": fixed_obj_pos,
						"rot": fixed_rot,
						"scale": Vector2(xscale,yscale),
						"spin": spin
					}
		if looping:
			var end_time = animation.length
			
			for bone_id in first_keys["bone"].keys():
				var btrack = tracks["bone"][bone_id]
				var first = first_keys["bone"][bone_id]
				if first  == null:
					continue
				
				var last = last_keys["bone"][bone_id]
				var loop_rot = spriter_fix_angle(
					last.rot,
					first.rot,
					last.get("spin",1)
				)
				
				animation.track_insert_key(btrack.pos, end_time, first.pos)
				animation.track_insert_key(btrack.rot, end_time, first.rot)
				
			for obj_id in first_keys["obj"].keys():
				var otrack = tracks["obj"].get(obj_id)
				if otrack == null:
					continue

				var first = first_keys["obj"][obj_id]
				var last = last_keys["obj"][obj_id]
				var loop_rot = spriter_fix_angle(
					last.rot,
					first.rot,
					last.get("spin",1)
				)

				animation.track_insert_key(otrack.pos, end_time, first.pos)
				animation.track_insert_key(otrack.rot, end_time, first.rot)
				animation.track_insert_key(otrack.scale, end_time, first.scale)
		library.add_animation(animat.get("name", "anim"), animation)

static func spriter_fix_angle(prev: float, raw: float, spin: int) -> float:
	var delta = wrapf(raw - prev, -PI, PI)

	if spin > 0 and delta < 0.0:
		pass
	elif spin < 0 and delta > 0.0:
		pass

	return prev + delta

static func _get_sprite_data(data: Dictionary, folder: int, file: int) -> Dictionary:
	var sprite_id = "%d:%d" % [folder, file]
	var sprites = data.get("sprites", {})

	if not sprites.has(sprite_id):
		push_warning("Sprite no encontrado: " + sprite_id)
		return {}

	return sprites[sprite_id]

static func _get_or_load_sound(data: Dictionary, sound_id: String) -> AudioStream:
	if not data.has("sound_streams"):
		data["sound_streams"] = {}

	if data["sound_streams"].has(sound_id):
		return data["sound_streams"][sound_id]

	var sounds = data.get("sounds", {})
	if not sounds.has(sound_id):
		push_warning("Sound not found: " + sound_id)
		return null

	var sound_info = sounds[sound_id]
	var base_path: String = data.get("base_path", "res://")
	var full_path = base_path.path_join(sound_info.path)

	if not ResourceLoader.exists(full_path):
		push_warning("Sound file not found: " + full_path)
		return null

	var stream: AudioStream = load(full_path)
	if stream == null:
		return null

	data["sound_streams"][sound_id] = stream
	return stream

static func _get_or_load_texture(data: Dictionary, sprite_data: Dictionary) -> Texture2D:
	if not data.has("textures"):
		data["textures"] = {}

	var path: String = sprite_data.path
	if data["textures"].has(path):
		return data["textures"][path]

	var base_path: String = data.get("base_path", "res://")
	var full_path = base_path.path_join(path)

	if not ResourceLoader.exists(full_path):
		push_warning("No existe textura: " + full_path)
		return null

	var tex: Texture2D = load(full_path)
	if tex == null:
		return null

	data["textures"][path] = tex
	return tex

static func _ensure_bone_tracks(
	animation: Animation,
	tracks : Dictionary,
	bone_name: String,
	bone: Node2D
) -> Dictionary:

	if not tracks.has(bone_name):
		tracks.set(bone_name, {})
		var parent = bone.get_parent()
		var path = NodePath(str(parent.get_meta("path","Skeleton/%s" % bone.name),"/",bone.name))
		bone.set_meta("path",path)
		var pos = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_path(pos, str(path, ":position"))

		var rot = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_path(rot, str(path, ":rotation"))
				
		tracks[bone_name] = {
			"pos": pos,
			"rot": rot
		}
	return tracks.get(bone_name,{})

static func _ensure_obj_tracks(
	animation: Animation,
	tracks : Dictionary,
	obj_id: int,
	obj: Node2D
) -> Dictionary:

	if not tracks.has(obj_id):
		tracks.set(obj_id, {})
		var parent = obj.get_parent()
		
		var path : NodePath
		if parent.has_meta("path"):
			path = NodePath("%s/%s" % [parent.get_meta("path"), obj.name])
		else:
			path = NodePath("Slots/%s" % obj.name)
			
		obj.set_meta("path",path)
		var pos = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_path(pos, str(path, ":position"))

		var rot = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_path(rot, str(path, ":rotation"))
		
		var scale = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_path(scale, str(path, ":scale"))
		
		var ztrack = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_interpolation_type(ztrack,Animation.INTERPOLATION_NEAREST)
		animation.value_track_set_update_mode(ztrack,Animation.UPDATE_DISCRETE)
		animation.track_set_path(ztrack, str(path, ":z_index"))
		
		var tex_track = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_interpolation_type(tex_track,Animation.INTERPOLATION_NEAREST)
		animation.value_track_set_update_mode(tex_track,Animation.UPDATE_DISCRETE)
		animation.track_set_path(tex_track, "%s:texture" % path)
		
		var flip_h_track = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_path(flip_h_track, str(path, ":flip_h"))
		animation.track_set_interpolation_type(flip_h_track, Animation.INTERPOLATION_NEAREST)
		animation.value_track_set_update_mode(flip_h_track, Animation.UPDATE_DISCRETE)

		var flip_v_track = animation.add_track(Animation.TYPE_VALUE)
		animation.track_set_path(flip_v_track, str(path, ":flip_v"))
		animation.track_set_interpolation_type(flip_v_track, Animation.INTERPOLATION_NEAREST)
		animation.value_track_set_update_mode(flip_v_track, Animation.UPDATE_DISCRETE)

		tracks[obj_id] = {
			"pos": pos,
			"rot": rot,
			"scale": scale,
			"z_index" : ztrack,
			"tex": tex_track,
			"flip_h": flip_h_track,
			"flip_v": flip_v_track
		}

	return tracks.get(obj_id,{})
	
static func _build_sprites(animations,slots,slot_nodes,data):
	for animat in animations:
		var timelines = animat.get("timeline", [])
		for timeline in timelines:
			if timeline.get("object_type","sprite") == "sprite":
				var name = timeline.get("name")
				if not slot_nodes.has(name):
					var sprite = Sprite2D.new()
					sprite.name = name
					sprite.texture = null
					sprite.centered = false
					sprite.visible = false
					sprite.z_as_relative = false
					sprite.y_sort_enabled = false
					var keys = timeline.get("key",[])
					for key in keys:
						var folder = key.get("folder",-1)
						var file = key.get("file",-1)
						if folder != -1 and file != -1:
							var sprite_data = _get_sprite_data(data,folder,file)
							var pivot = sprite_data.get("pivot",Vector2.ZERO)
							var size = sprite_data.get("size",Vector2.ZERO)
							var offset = Vector2(
								-pivot.x * size.x,
								-(1.0 - pivot.y) * size.y
							)
							sprite.offset = offset
							break
					slots.add_child(sprite)
					slot_nodes[name] = sprite
