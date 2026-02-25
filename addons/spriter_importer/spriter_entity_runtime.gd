extends Node2D

var _audio_player: AudioStreamPlayer

func _play_spriter_sound(sound_id: String) -> void:
	_audio_player = get_node_or_null("AudioPlayer")
	var data = get_meta("data")
	if data == null:
		return

	var stream = SpriterBuilder._get_or_load_sound(data, sound_id)
	if stream == null:
		return

	if _audio_player == null:
		return

	_audio_player.stream = stream
	_audio_player.play()
