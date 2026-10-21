extends Node
## Makes sure a model file is on disk and intact: downloads it on first use, then
## checks its SHA-256 before it's ever loaded. A file that fails the check is
## deleted and never used. Once a file has passed, a small ".verified" note next
## to it (its size and hash) skips re-hashing gigabytes on every start.

## Emitted while working: "Downloading Qwen3-4B... 42% (1.0 of 2.5 GB)".
signal progress(message: String)

## How often download progress is reported, in seconds.
const PROGRESS_INTERVAL_SEC := 0.5

var timeout_sec := 0.0  # 0 = no limit; big downloads take a while


## Ensures `path` holds the file with this SHA-256, downloading it from `url` if
## needed. `label` names it in progress messages. Returns {ok, error}.
func ensure(url: String, path: String, sha256: String, label: String) -> Dictionary:
	sha256 = sha256.strip_edges().to_lower()
	if sha256.is_empty():
		return _fail("No SHA-256 is set for %s, so it can't be checked. Set it before shipping." % label)
	if FileAccess.file_exists(path):
		if _already_verified(path, sha256):
			return {"ok": true, "error": ""}
		progress.emit("Checking %s..." % label)
		if await _hash(path) == sha256:
			_mark_verified(path, sha256)
			return {"ok": true, "error": ""}
		DirAccess.remove_absolute(path)  # damaged or a different file: fetch it again
	if url.is_empty():
		return _fail("%s is missing and no download address is set." % label)

	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var part := path + ".part"
	var downloaded := await _download(url, part, label)
	if not downloaded.ok:
		DirAccess.remove_absolute(part)
		return downloaded
	progress.emit("Checking %s..." % label)
	var actual := await _hash(part)
	if actual != sha256:
		DirAccess.remove_absolute(part)
		return _fail("%s failed its checksum (expected %s, got %s). The download was deleted." % [label, sha256.left(12), actual.left(12)])
	var err := DirAccess.rename_absolute(part, path)
	if err != OK:
		return _fail("Couldn't move %s into place (error %d)." % [label, err])
	_mark_verified(path, sha256)
	return {"ok": true, "error": ""}


## Downloads `url` into `path`, reporting progress. Returns {ok, error}.
func _download(url: String, path: String, label: String) -> Dictionary:
	var http := HTTPRequest.new()
	http.download_file = path
	http.use_threads = true
	http.timeout = timeout_sec
	add_child(http)
	var state := {"done": false, "result": []}
	http.request_completed.connect(func(result, code, headers, body):
		state.result = [result, code]
		state.done = true)
	var err := http.request(url)
	if err != OK:
		http.queue_free()
		return _fail("Couldn't start downloading %s (error %d)." % [label, err])
	var next_report := 0.0
	while not state.done:
		await get_tree().process_frame
		var now := Time.get_ticks_msec() / 1000.0
		if now >= next_report:
			next_report = now + PROGRESS_INTERVAL_SEC
			progress.emit(_progress_text(label, http.get_downloaded_bytes(), http.get_body_size()))
	http.queue_free()
	if state.result[0] != HTTPRequest.RESULT_SUCCESS:
		return _fail("Downloading %s failed (result %d). Check the internet connection." % [label, state.result[0]])
	if state.result[1] != 200:
		return _fail("Downloading %s failed: the server answered HTTP %d." % [label, state.result[1]])
	return {"ok": true, "error": ""}


## SHA-256 of a file as lowercase hex, computed on a thread so the game keeps running.
func _hash(path: String) -> String:
	var thread := Thread.new()
	thread.start(func(): return FileAccess.get_sha256(path))
	while thread.is_alive():
		await get_tree().process_frame
	return str(thread.wait_to_finish()).to_lower()


## Whether the ".verified" note matches this file's size and expected hash.
static func _already_verified(path: String, sha256: String) -> bool:
	var note := path + ".verified"
	if not FileAccess.file_exists(note):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var expected := "%s %d" % [sha256, file.get_length()]
	return FileAccess.get_file_as_string(note).strip_edges() == expected


## Writes the ".verified" note for a file that passed its check.
static func _mark_verified(path: String, sha256: String) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	var size := file.get_length() if file != null else 0
	file = null
	var note := FileAccess.open(path + ".verified", FileAccess.WRITE)
	if note != null:
		note.store_string("%s %d" % [sha256, size])


## "Downloading model... 42% (1.0 of 2.5 GB)", or just the size when the total is unknown.
static func _progress_text(label: String, done_bytes: int, total_bytes: int) -> String:
	if total_bytes <= 0:
		return "Downloading %s... %.1f MB" % [label, done_bytes / 1e6]
	return "Downloading %s... %d%% (%.1f of %.1f GB)" % [label, 100 * done_bytes / total_bytes, done_bytes / 1e9, total_bytes / 1e9]


## A failed result.
static func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}
