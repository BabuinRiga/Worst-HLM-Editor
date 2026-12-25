class_name SoundParser

const _WAV_FORMAT_PCM := 1
const _WAV_FORMAT_IEEE_FLOAT := 3
const _WAV_FORMAT_EXTENSIBLE := 0xFFFE

const _MAX_SAMPLE_RATE := 384000
const _SUPPORTED_EXTENSIONS: Array[String] = [".wav", ".ogg", ".mp3"]

const _EXTENSIBLE_GUID_TAIL := [
	0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
	0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71,
]

static func parse(
	raw: Dictionary, 
	emit_progress: bool = true
) -> Dictionary:
	var result: Dictionary = {}
	var keys := raw.keys().filter(func(k: String) -> bool:
		var lower := k.to_lower()
		return _SUPPORTED_EXTENSIONS.any(func(ext: String) -> bool: return lower.ends_with(ext))
	)
	var total := keys.size()
	var last_tick := Time.get_ticks_msec()
	
	if emit_progress:
		AppEvents.load_started.emit("LOADING_SOUNDS")
	
	for idx in range(total):
		var asset_name: String = keys[idx]
		var value: Variant = raw[asset_name]
		
		if value is PackedByteArray:
			var stream := _parse_audio(value, asset_name)
			if stream != null:
				var key := asset_name.get_file().get_basename()
				result[key] = stream
		
		var now := Time.get_ticks_msec()
		if emit_progress and now - last_tick >= 50:
			AppEvents.load_progress.emit(
				idx, 
				total,
				"%s" % [asset_name.get_file().get_basename()]
			)
			await Engine.get_main_loop().process_frame
			last_tick = Time.get_ticks_msec()
	
	if emit_progress:
		AppEvents.load_finished.emit()
	
	return result

# ----------------------------------------------

static func _parse_audio(data: PackedByteArray, asset_name: String = "") -> AudioStream:
	if data.size() < 4:
		return null
	
	if data.size() >= 12 \
			and data[0] == 0x52 and data[1] == 0x49 and data[2] == 0x46 and data[3] == 0x46 \
			and data[8] == 0x57 and data[9] == 0x41 and data[10] == 0x56 and data[11] == 0x45:
		return _parse_wav(data, asset_name)
	
	if data[0] == 0x4F and data[1] == 0x67 and data[2] == 0x67 and data[3] == 0x53:
		return _parse_ogg(data, asset_name)
	
	if _looks_like_mp3(data):
		return _parse_mp3(data, asset_name)
	
	if not asset_name.is_empty():
		push_warning("SoundParser: unsupported or invalid audio header in '%s'" % asset_name)
	return null

static func _parse_ogg(data: PackedByteArray, asset_name: String) -> AudioStreamOggVorbis:
	var stream := AudioStreamOggVorbis.load_from_buffer(data)
	if stream == null and not asset_name.is_empty():
		push_warning("SoundParser: failed to decode OGG audio '%s'" % asset_name)
	return stream

static func _parse_mp3(data: PackedByteArray, asset_name: String) -> AudioStreamMP3:
	if data.size() < 4:
		return null
	var stream := AudioStreamMP3.new()
	stream.data = data
	if stream.get_length() <= 0.0:
		if not asset_name.is_empty():
			push_warning("SoundParser: failed to decode MP3 audio '%s'" % asset_name)
		return null
	return stream

static func _looks_like_mp3(data: PackedByteArray) -> bool:
	if data.size() >= 3 and data[0] == 0x49 and data[1] == 0x44 and data[2] == 0x33:
		return true
	if data.size() >= 4 and data[0] == 0xFF and (data[1] & 0xE0) == 0xE0:
		var version_bits := (data[1] >> 3) & 0x03
		var layer_bits := (data[1] >> 1) & 0x03
		var bitrate_idx := (data[2] >> 4) & 0x0F
		var samplerate_idx := (data[2] >> 2) & 0x03
		return version_bits != 1 and layer_bits != 0 and bitrate_idx != 0 and bitrate_idx != 15 and samplerate_idx != 3
	return false

static func _parse_wav(data: PackedByteArray, asset_name: String = "") -> AudioStreamWAV:
	var size := data.size()
	if size < 12:
		return null
	
	if data[0] != 0x52 or data[1] != 0x49 or data[2] != 0x46 or data[3] != 0x46:
		return null
	if data[8] != 0x57 or data[9] != 0x41 or data[10] != 0x56 or data[11] != 0x45:
		return null
	
	var pos := 12
	var fmt_offset := -1
	var fmt_size := 0
	var data_offset := -1
	var data_len := 0
	
	while pos + 8 <= size:
		var tag := data.slice(pos, pos + 4).get_string_from_ascii()
		var chunk_size := data.decode_u32(pos + 4)
		var chunk_data_pos := pos + 8
		var remaining := size - chunk_data_pos
		
		if tag == "fmt " and fmt_offset == -1:
			if chunk_size > remaining or chunk_size < 16:
				push_warning("SoundParser: invalid fmt chunk in '%s'" % asset_name)
				return null
			fmt_offset = chunk_data_pos
			fmt_size = chunk_size
		elif tag == "data" and data_offset == -1:
			data_offset = chunk_data_pos
			data_len = mini(chunk_size, remaining)
		
		if chunk_size > remaining:
			break
		
		var step := chunk_size + (chunk_size & 1)
		if step > remaining:
			break
		pos = chunk_data_pos + step
	
	if fmt_offset == -1 or data_offset == -1 or data_len <= 0:
		push_warning("SoundParser: missing fmt/data chunk in '%s'" % asset_name)
		return null
	
	var audio_format := data.decode_u16(fmt_offset)
	var channels := data.decode_u16(fmt_offset + 2)
	var sample_rate := data.decode_u32(fmt_offset + 4)
	var bits_per_sample := data.decode_u16(fmt_offset + 14)
	
	if audio_format == _WAV_FORMAT_EXTENSIBLE:
		if fmt_size < 40:
			push_warning("SoundParser: truncated WAVE_FORMAT_EXTENSIBLE header in '%s'" % asset_name)
			return null
		audio_format = _resolve_extensible_format(data, fmt_offset + 24)
		if audio_format == -1:
			push_warning("SoundParser: unsupported WAVE_FORMAT_EXTENSIBLE subformat in '%s'" % asset_name)
			return null
	
	if channels < 1 or channels > 2:
		push_warning("SoundParser: unsupported channel count %d in '%s'" % [channels, asset_name])
		return null
	
	if sample_rate < 1 or sample_rate > _MAX_SAMPLE_RATE:
		push_warning("SoundParser: invalid sample rate %d in '%s'" % [sample_rate, asset_name])
		return null
	
	var stream := AudioStreamWAV.new()
	stream.stereo = (channels == 2)
	stream.mix_rate = sample_rate
	
	if audio_format == _WAV_FORMAT_PCM:
		match bits_per_sample:
			8:
				var frame_size := channels
				var aligned_len := data_len - (data_len % frame_size)
				if aligned_len <= 0:
					return null
				stream.format = AudioStreamWAV.FORMAT_8_BITS
				stream.data = _convert_u8_to_s8(data, data_offset, aligned_len)
			16:
				var frame_size := channels * 2
				var aligned_len := data_len - (data_len % frame_size)
				if aligned_len <= 0:
					return null
				stream.format = AudioStreamWAV.FORMAT_16_BITS
				stream.data = data.slice(data_offset, data_offset + aligned_len)
			24:
				var frame_size := channels * 3
				var aligned_len := data_len - (data_len % frame_size)
				if aligned_len <= 0:
					return null
				stream.format = AudioStreamWAV.FORMAT_16_BITS
				stream.data = _convert_s24_to_s16(data, data_offset, aligned_len)
			32:
				var frame_size := channels * 4
				var aligned_len := data_len - (data_len % frame_size)
				if aligned_len <= 0:
					return null
				stream.format = AudioStreamWAV.FORMAT_16_BITS
				stream.data = _convert_s32_to_s16(data, data_offset, aligned_len)
			_:
				push_warning("SoundParser: unsupported PCM bit depth %d in '%s'" % [bits_per_sample, asset_name])
				return null
	elif audio_format == _WAV_FORMAT_IEEE_FLOAT and bits_per_sample == 32:
		var frame_size := channels * 4
		var aligned_len := data_len - (data_len % frame_size)
		if aligned_len <= 0:
			return null
		stream.format = AudioStreamWAV.FORMAT_16_BITS
		stream.data = _convert_f32_to_s16(data, data_offset, aligned_len)
	else:
		push_warning("SoundParser: unsupported WAV format %d (%d-bit) in '%s'" % [audio_format, bits_per_sample, asset_name])
		return null
	
	return stream

static func _resolve_extensible_format(data: PackedByteArray, guid_offset: int) -> int:
	if guid_offset + 16 > data.size():
		return -1
	var sub_format := data.decode_u16(guid_offset)
	for i in range(_EXTENSIBLE_GUID_TAIL.size()):
		if data[guid_offset + 2 + i] != _EXTENSIBLE_GUID_TAIL[i]:
			return -1
	if sub_format == _WAV_FORMAT_PCM or sub_format == _WAV_FORMAT_IEEE_FLOAT:
		return sub_format
	return -1

static func _convert_u8_to_s8(data: PackedByteArray, offset: int, length: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(length)
	for i in range(length):
		out[i] = data[offset + i] ^ 0x80
	return out

static func _convert_s24_to_s16(data: PackedByteArray, offset: int, length: int) -> PackedByteArray:
	var sample_count := int(length / 3)
	var out := PackedByteArray()
	out.resize(sample_count * 2)
	for i in range(sample_count):
		var s := offset + i * 3
		var d := i * 2
		out[d] = data[s + 1]
		out[d + 1] = data[s + 2]
	return out

static func _convert_s32_to_s16(data: PackedByteArray, offset: int, length: int) -> PackedByteArray:
	var sample_count := int(length / 4)
	var out := PackedByteArray()
	out.resize(sample_count * 2)
	for i in range(sample_count):
		var s := offset + i * 4
		var d := i * 2
		out[d] = data[s + 2]
		out[d + 1] = data[s + 3]
	return out

static func _convert_f32_to_s16(data: PackedByteArray, offset: int, length: int) -> PackedByteArray:
	var sample_count := int(length / 4)
	var out := PackedByteArray()
	out.resize(sample_count * 2)
	for i in range(sample_count):
		var f := data.decode_float(offset + i * 4)
		if is_nan(f):
			f = 0.0
		var s := clampi(int(round(clampf(f, -1.0, 1.0) * 32767.0)), -32768, 32767)
		out.encode_s16(i * 2, s)
	return out
