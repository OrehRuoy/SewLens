extends Node
const AppInfo := preload("res://scripts/core/app_info.gd")
## Share sheet, camera / photo library, and analytics on each platform.
## Android: the SewLensNative and SewLensAnalytics plugins (addons/sewlens_android).
## iOS: ios/native/SewLensNative.m polls for REQUEST_FILE in the user folder.
## Desktop: a file dialog for photos and the system viewer for PDFs.

signal photo_finished(status: String, path: String)
signal share_finished(status: String)
signal print_finished(status: String)
signal save_finished(status: String)
signal open_finished(status: String)
signal billing_finished(payload: Dictionary)

const REQUEST_FILE := "sewlens_native_request.json"
const RESULT_FILE := "sewlens_native_result.json"
const PHOTO_FILE := "user://photo.jpg"
const IOS_POLL_SECONDS := 0.25
## A price query gives up after this. Photo, share, and the store sheet use the longer wait.
const IOS_TIMEOUT_SECONDS := 15.0
const IOS_USER_TIMEOUT_SECONDS := 600.0

var _android: Object
var _analytics: Object
var _request_id := 0
var _pending_action := ""
## Latest Play Billing or StoreKit payload, including a stage update that is still in progress.
var billing_trace: Dictionary = {}
## Recent events, including locale, so tests can read the funnel without Firebase.
var events: Array = []
var _poll_elapsed := 0.0
var _poll_timer: Timer
var _ios_action := ""
## Tests set this so a simulated StoreKit result can finish the wait. Production leaves it off.
var hold_billing_for_test := false
## When set, print, share, save, and open finish at once with this status.
var export_result_for_test := ""
## A billing error, a failed draft, or a purchase in this session.
var review_blocked := false
## Times the native store review prompt was requested.
var review_requests := 0
## URLs opened with open_url, including headless runs that do not launch a browser.
var opened_urls: Array[String] = []
## Tests set this to true or false to simulate native review availability. Null follows the device.
var review_available_for_test = null
var _review_pending := false
## Tests set this to force the Android review rules. Null follows the device.
var android_for_test = null
## A fit-feedback result's print, share, or save must not ask or count.
var export_counts_for_review := true


func _ready() -> void:
	if Engine.has_singleton("SewLensNative"):
		_android = Engine.get_singleton("SewLensNative")
		_android.connect("photo_finished", _on_android_photo)
		_android.connect("share_finished", _on_android_share)
		if _android.has_signal("print_finished"):
			_android.connect("print_finished", _on_android_print)
		if _android.has_signal("save_finished"):
			_android.connect("save_finished", _on_android_save)
		if _android.has_signal("open_finished"):
			_android.connect("open_finished", _on_android_open)
		_ensure_billing_signal()
	if OS.has_feature("android") or OS.get_name() == "Android":
		print("SewLens billing plugin %s" % android_billing_plugin())
	if Engine.has_singleton("SewLensAnalytics"):
		_analytics = Engine.get_singleton("SewLensAnalytics")
	_poll_timer = Timer.new()
	_poll_timer.wait_time = IOS_POLL_SECONDS
	_poll_timer.timeout.connect(_poll_ios_result)
	add_child(_poll_timer)


func is_busy() -> bool:
	return _pending_action != ""


## Set only by the debug screenshot capture, so store shots show the phone camera button.
var screenshot_camera := false
## Set only by the debug screenshot capture, so Android store shots include Save to device.
var screenshot_android := false


func can_use_camera() -> bool:
	var demo_camera := screenshot_camera and OS.is_debug_build() and not OS.has_feature("template")
	return demo_camera or _android != null or OS.has_feature("ios")


## One pattern_started per new pattern: a submitted photo, or the first
## measurement pass that will draft a pattern. Editing saved measurements does not count.
func log_pattern_started(session: Dictionary) -> void:
	if bool(session.get("pattern_started", false)):
		return
	session["pattern_started"] = true
	log_event("pattern_started", {})


func analytics_platform() -> String:
	if OS.has_feature("ios") or OS.get_name() == "iOS":
		return "ios"
	if OS.has_feature("android") or OS.get_name() == "Android":
		return "android"
	return OS.get_name().to_lower()


func log_event(event_name: String, params: Dictionary) -> void:
	var payload := params.duplicate()
	if not payload.has("locale"):
		payload["locale"] = ApiClient.request_locale()
	events.append({"name": event_name, "params": payload})
	if events.size() > 40:
		events.pop_front()
	print("SewLens analytics %s %s" % [event_name, JSON.stringify(payload)])
	if _analytics:
		_analytics.logEvent(event_name, payload)
		if plugin_method_exists(_analytics, "setCustomKey"):
			_analytics.setCustomKey("locale", str(payload.get("locale", "")))
	if OS.has_feature("ios"):
		_append_ios_event(event_name, payload)


func block_review() -> void:
	review_blocked = true


## Whether this device can request the native in-app review prompt.
func can_request_review() -> bool:
	if review_available_for_test != null:
		return bool(review_available_for_test)
	if _android and plugin_method_exists(_android, "requestReview"):
		return true
	if OS.has_feature("ios"):
		return true
	return false


## Requests the OS in-app review prompt directly. Returns false when unavailable;
## never falls back to the external store.
func request_review(source: String = "") -> bool:
	if not can_request_review():
		return false
	if _android and plugin_method_exists(_android, "requestReview"):
		_android.requestReview()
	elif OS.has_feature("ios"):
		_send_ios_request({"action": "review"})
	review_requests += 1
	if source != "":
		log_event("review_prompt_requested", {
			"source": source,
			"platform": analytics_platform(),
		})
	return true


func _review_on_android() -> bool:
	if android_for_test != null:
		return bool(android_for_test)
	return OS.has_feature("android") or OS.get_name() == "Android"


## Eligible confirmed print, share, or save. Opening a chooser is not a success.
## Android share and print never ask, because completion cannot be confirmed.
func note_pattern_export(kind: String, status: String) -> void:
	var success := false
	var android := _review_on_android()
	if kind == "share":
		if status == "error":
			block_review()
		elif not android and status == "ok":
			success = true
	elif kind == "print":
		if status == "error" or status == "unavailable":
			block_review()
		elif not android and status == "ok":
			success = true
	elif kind == "save":
		if status == "error":
			block_review()
		elif status == "ok":
			success = true
	if not export_counts_for_review:
		return
	if success and not review_blocked and not _review_pending and can_request_review() and Profile.may_ask_review():
		_review_pending = true
		call_deferred("_dispatch_export_review", kind)


func _dispatch_export_review(kind: String) -> void:
	_review_pending = false
	if review_blocked or not export_counts_for_review or is_busy() or not Profile.may_ask_review():
		return
	if request_review(kind):
		Profile.note_review_asked()


## Debug builds only. Five taps on the version line call this.
func test_crash() -> void:
	if not OS.is_debug_build():
		return
	if _analytics and plugin_method_exists(_analytics, "testCrash"):
		_analytics.testCrash()
	elif OS.has_feature("ios"):
		_send_ios_request({"action": "crash"})
	else:
		push_error("SewLens test crash")


func _append_ios_event(event_name: String, payload: Dictionary) -> void:
	var path := OS.get_user_data_dir().path_join("sewlens_events.jsonl")
	var file := FileAccess.open(path, FileAccess.READ_WRITE)
	if file == null:
		file = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.seek_end()
	file.store_line(JSON.stringify({"name": event_name, "params": payload}))
	file.close()


## source is "camera" or "library". Emits photo_finished(status, path) with
## status ok, cancelled, unavailable or error; path is a user:// JPEG on ok.
func pick_photo(source: String) -> void:
	if is_busy():
		return
	_pending_action = "photo"
	var output := ProjectSettings.globalize_path(PHOTO_FILE)
	if FileAccess.file_exists(PHOTO_FILE):
		DirAccess.remove_absolute(output)
	if _android and plugin_method_exists(_android, "pickPhoto"):
		_android.pickPhoto(source, output)
	elif OS.has_feature("ios"):
		_send_ios_request({"action": "photo", "source": source, "output": output})
	elif DisplayServer.get_name() != "headless" and source == "library":
		_desktop_pick_photo()
	else:
		_finish_photo("unavailable", "")


## Emits share_finished. Android reports "opened" when the chooser appears, not "ok".
func share_file(path: String, mime: String, title: String) -> void:
	_start_export("share", path, func() -> void:
		if _android and plugin_method_exists(_android, "shareFile"):
			_android.shareFile(ProjectSettings.globalize_path(path), mime, title)
		elif OS.has_feature("ios"):
			_send_ios_request({"action": "share", "path": ProjectSettings.globalize_path(path), "title": title})
		else:
			var opened := OS.shell_open(ProjectSettings.globalize_path(path))
			_finish_export("share", "ok" if opened == OK else "error")
	)


## iOS completes with ok, cancelled, or error. Android reports started when the job is queued.
func print_file(path: String, title: String) -> void:
	_start_export("print", path, func() -> void:
		if _android and plugin_method_exists(_android, "printPdf"):
			_android.printPdf(ProjectSettings.globalize_path(path), title)
		elif OS.has_feature("ios"):
			_send_ios_request({"action": "print", "path": ProjectSettings.globalize_path(path), "title": title})
		else:
			_finish_export("print", "unavailable")
	)


## Android Save As. ok, cancelled, or error.
func save_file(path: String, suggested_name: String) -> void:
	_start_export("save", path, func() -> void:
		if _android and plugin_method_exists(_android, "savePdf"):
			_android.savePdf(ProjectSettings.globalize_path(path), suggested_name)
		else:
			_finish_export("save", "unavailable")
	)


## System preview of a PDF that is already on the phone.
func open_file(path: String) -> void:
	_start_export("open", path, func() -> void:
		var absolute := ProjectSettings.globalize_path(path)
		if _android and plugin_method_exists(_android, "openPdf"):
			_android.openPdf(absolute)
		elif OS.has_feature("ios"):
			_send_ios_request({"action": "open", "path": absolute})
		else:
			_finish_export("open", "ok" if OS.shell_open(absolute) == OK else "error")
	)


func open_url(url: String) -> void:
	opened_urls.append(url)
	if opened_urls.size() > 12:
		opened_urls.pop_front()
	if DisplayServer.get_name() == "headless":
		return
	OS.shell_open(url)


## StoreKit 2 on iOS and Play Billing on Android. Emits billing_finished.
## Desktop and a plugin without billing methods finish as unavailable.
func billing_request(action: String, extra: Dictionary = {}) -> void:
	if hold_billing_for_test:
		_pending_action = "billing"
		billing_trace = {}
		return
	if is_busy():
		# Billing.NativeStore queues store requests, so this is a photo, share or print still open.
		billing_finished.emit({
			"status": "error",
			"action": action,
			"stage": "busy",
			"platform": analytics_platform(),
			"responseCode": "busy",
			"message": "another native request is still open: %s" % _pending_action,
		})
		return
	_pending_action = "billing"
	billing_trace = {}
	if OS.has_feature("android") or OS.get_name() == "Android":
		var plugin := android_billing_plugin()
		if plugin != "ok":
			_finish_billing(_plugin_missing(plugin))
			return
		if plugin_method_exists(_android, "billingPluginInfo"):
			print("SewLens billing %s" % str(_android.billingPluginInfo()))
		billing_trace = {
			"status": "progress",
			"stage": "connecting",
			"platform": "android",
			"message": "calling startConnection",
		}
		match action:
			"products":
				_android.queryProducts()
			"purchase":
				_android.purchase(str(extra.get("productId", "")))
			"restore":
				_android.restorePurchases()
			"finish":
				_android.finishPurchase(str(extra.get("transactionId", "")))
			_:
				_finish_billing({"status": "unavailable", "action": action, "stage": "connecting", "platform": "android"})
		return
	if _android and plugin_method_exists(_android, "queryProducts"):
		match action:
			"products":
				_android.queryProducts()
			"purchase":
				_android.purchase(str(extra.get("productId", "")))
			"restore":
				_android.restorePurchases()
			"finish":
				_android.finishPurchase(str(extra.get("transactionId", "")))
			_:
				_finish_billing({"status": "unavailable", "action": action})
		return
	if OS.has_feature("ios"):
		var request := {"action": action}
		request.merge(extra)
		if action == "products":
			var boot := _ios_boot()
			billing_trace = {
				"status": "progress",
				"stage": "native_missing",
				"platform": "ios",
				"responseCode": "native_missing",
				"message": "waiting for SewLensStore" if boot.is_empty() else "poller booted, waiting for the request to be read",
				"bundleId": str(boot.get("bundleId", "")),
				"productIds": Billing.ALL_PRODUCTS.duplicate(),
				"productCount": 0,
			}
			print("SewLens billing ios %s" % JSON.stringify(billing_trace))
			if Billing.has_method("note_billing_progress"):
				Billing.note_billing_progress(billing_trace)
		_send_ios_request(request)
		return
	_finish_billing({"status": "unavailable", "action": action})


## Drops a store request that did not answer, so a retry can start a new one.
func abandon_billing() -> void:
	if _pending_action != "billing":
		return
	_pending_action = ""
	_request_id += 1
	if _poll_timer:
		_poll_timer.stop()


## Android exposes SewLensNative as a JNISingleton. has_method only lists Object
## methods plus has_java_method, so Java plugin methods are checked the other way.
## iOS and desktop objects do not have has_java_method and still use has_method.
func plugin_method_exists(target: Object, method_name: String) -> bool:
	if target == null:
		return false
	if target.has_method("has_java_method"):
		return bool(target.call("has_java_method", method_name))
	return target.has_method(method_name)


func missing_plugin_method(target: Object, method_name: String) -> String:
	var names: PackedStringArray = []
	for method in target.get_method_list():
		var found := str(method.get("name", ""))
		if found == "" or names.has(found):
			continue
		names.append(found)
	names.sort()
	return "SewLensNative has no %s method. methods: %s" % [method_name, ",".join(names)]


func android_billing_plugin() -> String:
	if _android == null and Engine.has_singleton("SewLensNative"):
		_android = Engine.get_singleton("SewLensNative")
	if _android == null:
		return "SewLensNative singleton is not loaded"
	if not plugin_method_exists(_android, "queryProducts"):
		return missing_plugin_method(_android, "queryProducts")
	if not _ensure_billing_signal():
		return "billing_finished signal is not registered"
	return "ok"


func _ensure_billing_signal() -> bool:
	if _android == null or not _android.has_signal("billing_finished"):
		return false
	if _android.is_connected("billing_finished", _on_android_billing):
		return true
	return _android.connect("billing_finished", _on_android_billing) == OK


func _plugin_missing(reason: String) -> Dictionary:
	return {
		"status": "unavailable",
		"stage": "plugin_missing",
		"platform": "android",
		"responseCode": "plugin_missing",
		"message": reason,
		"productIds": Billing.ALL_PRODUCTS.duplicate(),
		"productCount": 0,
	}


func _on_android_billing(payload_json: String) -> void:
	print("SewLens billing %s" % payload_json)
	var json := JSON.new()
	var parsed = json.data if json.parse(payload_json) == OK else null
	if typeof(parsed) != TYPE_DICTIONARY:
		if _pending_action != "billing":
			return
		_finish_billing({"status": "error", "stage": "connecting", "platform": "android", "message": "billing signal was not JSON"})
		return
	billing_trace = parsed
	if str(parsed.get("status", "")) == "progress":
		if Billing.has_method("note_billing_progress"):
			Billing.note_billing_progress(parsed)
		return
	if _pending_action != "billing":
		return
	_finish_billing(parsed)


func _finish_billing(payload: Dictionary) -> void:
	_pending_action = ""
	billing_trace = payload
	billing_finished.emit(payload)


func _finish_photo(status: String, path: String) -> void:
	_pending_action = ""
	photo_finished.emit(status, path)


func _on_android_photo(status: String, _absolute_path: String) -> void:
	_finish_photo(status, PHOTO_FILE if status == "ok" else "")


func _on_android_share(status: String) -> void:
	_finish_export("share", status)


func _on_android_print(status: String) -> void:
	_finish_export("print", status)


func _on_android_save(status: String) -> void:
	_finish_export("save", status)


func _on_android_open(status: String) -> void:
	_finish_export("open", status)


func _start_export(action: String, path: String, native: Callable) -> void:
	if is_busy():
		return
	_log_pdf_event(action)
	_pending_action = action
	if not FileAccess.file_exists(path):
		_finish_export(action, "error")
		return
	if export_result_for_test != "":
		_finish_export(action, export_result_for_test)
		return
	native.call()


func _log_pdf_event(action: String) -> void:
	var event_name := ""
	match action:
		"share":
			event_name = "pdf_share"
		"print":
			event_name = "pdf_print"
		"save":
			event_name = "pdf_save"
		_:
			return
	log_event(event_name, {"platform": analytics_platform()})


func _finish_export(action: String, status: String) -> void:
	if _pending_action == action:
		_pending_action = ""
	if action == "share" or action == "print" or action == "save":
		note_pattern_export(action, status)
	match action:
		"print":
			print_finished.emit(status)
		"save":
			save_finished.emit(status)
		"open":
			open_finished.emit(status)
		_:
			share_finished.emit(status)


func _desktop_pick_photo() -> void:
	var filters := PackedStringArray(["*.jpg, *.jpeg, *.png, *.webp ; Images"])
	var callback := func(status: bool, paths: PackedStringArray, _filter: int) -> void:
		if not status or paths.is_empty():
			_finish_photo("cancelled", "")
			return
		var image := Image.load_from_file(paths[0])
		if image == null or image.is_empty():
			_finish_photo("error", "")
			return
		_finish_photo("ok", save_photo(image))
	var error := DisplayServer.file_dialog_show("", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters, callback)
	if error != OK:
		_finish_photo("unavailable", "")


## Downscales to at most 1600 px and writes PHOTO_FILE. Returns the path or "".
static func save_photo(image: Image) -> String:
	var longest := maxi(image.get_width(), image.get_height())
	if longest > 1600:
		var scale := 1600.0 / float(longest)
		image.resize(int(image.get_width() * scale), int(image.get_height() * scale), Image.INTERPOLATE_LANCZOS)
	return PHOTO_FILE if image.save_jpg(PHOTO_FILE, 0.85) == OK else ""


func _ios_dir() -> String:
	return OS.get_user_data_dir()


func _send_ios_request(request: Dictionary) -> void:
	_request_id += 1
	_ios_action = str(request.get("action", ""))
	request.id = _request_id
	request.result = _ios_dir().path_join(RESULT_FILE)
	if FileAccess.file_exists(request.result):
		DirAccess.remove_absolute(request.result)
	var target := _ios_dir().path_join(REQUEST_FILE)
	var file := FileAccess.open(target + ".tmp", FileAccess.WRITE)
	if file == null:
		_fail_ios_request()
		return
	file.store_string(JSON.stringify(request))
	file.close()
	if DirAccess.rename_absolute(target + ".tmp", target) != OK:
		_fail_ios_request()
		return
	_poll_elapsed = 0.0
	_poll_timer.start()


func _ios_needs_short_timeout() -> bool:
	return _ios_action == "products" or _ios_action == "review"


func _ios_boot() -> Dictionary:
	var path := _ios_dir().path_join("sewlens_native_boot.json")
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	var parsed = json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func _poll_ios_result() -> void:
	_poll_elapsed += IOS_POLL_SECONDS
	var path := _ios_dir().path_join(RESULT_FILE)
	if not FileAccess.file_exists(path):
		if _ios_needs_short_timeout() and _pending_action == "billing" and _poll_elapsed >= 2.0 and str(billing_trace.get("stage", "")) == "native_missing":
			_fail_ios_request()
			return
		var limit := IOS_TIMEOUT_SECONDS if _ios_needs_short_timeout() else IOS_USER_TIMEOUT_SECONDS
		if _poll_elapsed > limit:
			_fail_ios_request()
		return
	var text := FileAccess.get_file_as_string(path)
	print("SewLens billing ios %s" % text)
	var json := JSON.new()
	var parsed = json.data if json.parse(text) == OK else null
	if typeof(parsed) != TYPE_DICTIONARY or int(parsed.get("id", -1)) != _request_id:
		return
	DirAccess.remove_absolute(path)
	if str(parsed.get("status", "")) == "progress":
		billing_trace = parsed
		if Billing.has_method("note_billing_progress"):
			Billing.note_billing_progress(parsed)
		return
	_poll_timer.stop()
	var status := str(parsed.get("status", "error"))
	if _pending_action == "photo":
		_finish_photo(status, PHOTO_FILE if status == "ok" else "")
	elif _pending_action == "billing":
		billing_trace = parsed
		_finish_billing(parsed)
	elif _ios_action == "review":
		_poll_timer.stop()
		_ios_action = ""
		_pending_action = ""
	else:
		_poll_timer.stop()
		var action := _pending_action if _pending_action != "" else "share"
		_finish_export(action, status)


func _fail_ios_request() -> void:
	_poll_timer.stop()
	if _pending_action == "photo":
		_finish_photo("error", "")
	elif _pending_action == "billing":
		var payload: Dictionary = billing_trace.duplicate()
		payload["status"] = "error"
		payload["platform"] = "ios"
		var stage := str(payload.get("stage", ""))
		if stage == "":
			stage = "native_missing" if _ios_action == "products" else "timeout"
			payload["stage"] = stage
		if _ios_action == "products":
			payload["productIds"] = payload.get("productIds", Billing.ALL_PRODUCTS.duplicate())
			payload["productCount"] = int(payload.get("productCount", 0))
			if stage == "native_missing":
				var boot := _ios_boot()
				payload["responseCode"] = "native_missing"
				if boot.is_empty():
					payload["message"] = "SewLensStore poller never started"
				else:
					payload["message"] = "poller booted but did not read the product request"
					payload["bundleId"] = str(boot.get("bundleId", payload.get("bundleId", "")))
			elif stage == "requesting":
				payload["message"] = "StoreKit Product.products did not return"
				payload["responseCode"] = "timeout"
			elif stage == "response_received":
				payload["message"] = "StoreKit responded but the result was not parsed"
				payload["responseCode"] = "timeout"
		print("SewLens billing ios %s" % JSON.stringify(payload))
		_finish_billing(payload)
	elif _ios_action == "review":
		_ios_action = ""
		_pending_action = ""
	else:
		var action := _pending_action if _pending_action != "" else "share"
		_finish_export(action, "error")
