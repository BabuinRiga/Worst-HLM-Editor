class_name WadLoader

static func load_wads(
	wad_paths: Array[String],
	filters: Array[String] = [],
	progress_target: Node = null
) -> Dictionary:
	var result: Dictionary = {}
	
	for i in range(wad_paths.size()):
		var path := wad_paths[i]
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			push_error("WadLoader: не удалось открыть файл: %s" % path)
			continue
		await _read_wad(file, result, path.get_file(), filters, progress_target)
		file.close()
	return result

# ------------------------------------------------------

static func _read_wad(
	file: FileAccess,
	result: Dictionary,
	wad_name: String,
	filters: Array[String],
	progress_target: Node
) -> void:
	var file_len := file.get_length()
	if file_len < 16:
		push_error("WadLoader: файл слишком мал: %s" % wad_name)
		return
	
	var magic := file.get_buffer(4).get_string_from_ascii()
	if magic != "AGAR":
		push_error("WadLoader: неверный заголовок AGAR: %s" % wad_name)
		return
	
	var major := file.get_32()
	var minor := file.get_32()
	var asset_count := 0
	
	if major > 1 or (major == 1 and minor >= 1):
		if file_len < 20:
			push_error("WadLoader: повреждён заголовок AGAR v%d.%d: %s" % [major, minor, wad_name])
			return
		var extra_len := file.get_32()
		asset_count = file.get_32()
		if extra_len > file_len - file.get_position():
			push_error("WadLoader: некорректный размер метаданных (%d): %s" % [extra_len, wad_name])
			return
		if extra_len > 0:
			file.seek(file.get_position() + extra_len)
	else:
		asset_count = file.get_32()
	
	var locations: Dictionary = {}
	
	for _i in range(asset_count):
		if file_len - file.get_position() < 4:
			push_error("WadLoader: обрезан список файлов: %s" % wad_name)
			return
		var name_len := file.get_32()
		if name_len > file_len - file.get_position():
			push_error("WadLoader: некорректная длина имени файла (%d): %s" % [name_len, wad_name])
			return
		var asset_name := file.get_buffer(name_len).get_string_from_ascii()
		if file_len - file.get_position() < 16:
			push_error("WadLoader: обрезаны метаданные файла '%s': %s" % [asset_name, wad_name])
			return
		var asset_len := file.get_64()
		var asset_start := file.get_64()
		
		if asset_len < 0 or asset_start < 0:
			push_warning("WadLoader: пропущена некорректная запись '%s': %s" % [asset_name, wad_name])
			continue
		
		if not _passes_filters(asset_name, filters):
			continue
		
		locations[asset_name] = {"len": asset_len, "start": asset_start}
	
	if not _skip_directories(file, file_len, wad_name):
		return
	
	var data_start := file.get_position()
	var keys       := locations.keys()
	var total      := keys.size()
	var last_tick  := Time.get_ticks_msec()
	
	if progress_target:
		AppEvents.load_started.emit("LOADING_WAD")
	
	for idx in range(total):
		var asset_name: String   = keys[idx]
		var info: Dictionary     = locations[asset_name]
		var asset_start: int     = info["start"]
		var asset_len: int       = info["len"]
		
		if asset_start > file_len - data_start or asset_len > file_len - data_start - asset_start:
			push_warning("WadLoader: запись '%s' выходит за границы файла: %s" % [asset_name, wad_name])
			continue
		
		file.seek(data_start + asset_start)
		result[asset_name] = file.get_buffer(asset_len)
		
		var now := Time.get_ticks_msec()
		if progress_target and now - last_tick >= 50:
			AppEvents.load_progress.emit(
				idx, total,
				"%s/%s" % [wad_name, asset_name]
			)
			await Engine.get_main_loop().process_frame
			last_tick = Time.get_ticks_msec()
	
	if progress_target:
		AppEvents.load_finished.emit()

static func _skip_directories(file: FileAccess, file_len: int, wad_name: String) -> bool:
	if file_len - file.get_position() < 4:
		push_error("WadLoader: обрезана таблица директорий: %s" % wad_name)
		return false
	var dir_count := file.get_32()
	for _i in range(dir_count):
		if file_len - file.get_position() < 4:
			push_error("WadLoader: повреждён заголовок директории: %s" % wad_name)
			return false
		var dir_name_len := file.get_32()
		if dir_name_len + 4 > file_len - file.get_position():
			push_error("WadLoader: некорректная длина имени директории (%d): %s" % [dir_name_len, wad_name])
			return false
		file.seek(file.get_position() + dir_name_len)
		var entry_count := file.get_32()
		for _j in range(entry_count):
			if file_len - file.get_position() < 4:
				push_error("WadLoader: обрезана запись директории: %s" % wad_name)
				return false
			var entry_name_len := file.get_32()
			if entry_name_len + 1 > file_len - file.get_position():
				push_error("WadLoader: некорректная длина имени записи (%d): %s" % [entry_name_len, wad_name])
				return false
			file.seek(file.get_position() + 1 + entry_name_len)
	return true

static func _passes_filters(name: String, filters: Array[String]) -> bool:
	if filters.is_empty():
		return true
	return filters.any(func(p: String) -> bool: return name.match(p))
