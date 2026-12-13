extends Control
## App shell and router: a header and a stack of screens from scenes/screens.

const SCREENS := {
	"onboarding": "res://scenes/screens/onboarding.tscn",
	"home": "res://scenes/screens/home.tscn",
	"analyze": "res://scenes/screens/analyze.tscn",
	"consent": "res://scenes/screens/consent.tscn",
	"result": "res://scenes/screens/result.tscn",
	"designs": "res://scenes/screens/designs.tscn",
	"measure": "res://scenes/screens/measure.tscn",
	"measurements": "res://scenes/screens/measurements.tscn",
	"draft": "res://scenes/screens/draft.tscn",
	"guide": "res://scenes/screens/guide.tscn",
	"fit": "res://scenes/screens/fit.tscn",
	"paywall": "res://scenes/screens/paywall.tscn",
	"licenses": "res://scenes/screens/licenses.tscn",
	"settings": "res://scenes/screens/settings.tscn",
	"patterns": "res://scenes/screens/patterns.tscn",
}
const HEADER_HEIGHT := 60.0
const ReviewCardScript := preload("res://scripts/ui/review_card.gd")
## The header title stays two lines tall with Larger text, so long German titles still fit.
const HEADER_LARGE_FONT := 24

## Flow state shared by the screens: photo_path, pick, design, options, draft.
var session: Dictionary = {}
var api: ApiClient
var _stack: Array[Screen] = []

## Safe-area insets in viewport units (top, right, bottom, left). Screenshots set these
## to preview notched phones on desktop; leave negative to read them from the device.
var simulated_insets := Vector4(-1, -1, -1, -1)

@onready var _title: Label = $Title
@onready var _logo: TextureRect = $Logo
@onready var _line: ColorRect = $HeaderLine
@onready var _back: Button = $BackButton
@onready var _settings: Button = $SettingsButton
@onready var _host: Control = $ScreenHost


func _ready() -> void:
	if not NativeBridge.review_offered.is_connected(_show_review_card):
		NativeBridge.review_offered.connect(_show_review_card)
	api = ApiClient.new()
	add_child(api)
	_back.pressed.connect(back)
	_settings.pressed.connect(_open_settings)
	get_viewport().size_changed.connect(_apply_safe_area)
	_apply_safe_area()
	apply_text_size()
	go("home" if Profile.onboarded else "onboarding", {}, true)
	# Both stores: re-check what this install owns at launch, quietly.
	if OS.has_feature("android") or OS.get_name() == "Android" or OS.has_feature("ios"):
		Billing.recover_owned(api)


func _exit_tree() -> void:
	if NativeBridge.review_offered.is_connected(_show_review_card):
		NativeBridge.review_offered.disconnect(_show_review_card)


func _show_review_card() -> void:
	if not is_inside_tree():
		return
	if get_node_or_null("ReviewCard") != null or get_node_or_null("FeedbackForm") != null:
		return
	var card := ReviewCardScript.new()
	card.name = "ReviewCard"
	add_child(card)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED and is_node_ready():
		Billing.check_store_updates(api)
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if _stack.size() > 1:
			back()
		else:
			get_tree().quit()
	elif what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_header()


## One Settings screen at most. A second tap goes back to the open one.
func _open_settings() -> void:
	if "settings" in _stack.map(func(screen: Screen) -> String: return screen_key(screen)):
		var steps := _stack.size()
		while screen_key(current()) != "settings" and steps > 0:
			steps -= 1
			back()
		return
	go("settings")


## The router name for analytics, even when Godot had to rename a node.
static func screen_key(screen: Node) -> String:
	if screen == null:
		return ""
	return str(screen.get_meta("screen_key", screen.name))


func current() -> Screen:
	return _stack.back() if not _stack.is_empty() else null


func screen_names() -> Array:
	return _stack.map(func(screen: Screen) -> String: return screen.name)


func go(screen_name: String, params: Dictionary = {}, reset: bool = false) -> Screen:
	if reset:
		for screen in _stack:
			# Drop the name now. queue_free keeps the node until the end of the frame,
			# and the next screen would be renamed off "home" or "paywall".
			if is_instance_valid(screen) and screen.get_parent():
				screen.get_parent().remove_child(screen)
			screen.queue_free()
		_stack.clear()
	elif current():
		current().visible = false
	var packed: PackedScene = load(SCREENS[screen_name])
	var screen: Screen = packed.instantiate()
	screen.name = screen_name
	screen.set_meta("screen_key", screen_name)
	screen.router = self
	screen.params = params.duplicate(true)
	_host.add_child(screen)
	_stack.append(screen)
	screen.enter(params)
	_refresh_header()
	_log_screen(screen_name)
	return screen


func replace(screen_name: String, params: Dictionary = {}) -> Screen:
	if not _stack.is_empty():
		var top: Screen = _stack.pop_back()
		if top.get_parent():
			top.get_parent().remove_child(top)
		top.queue_free()
	return go(screen_name, params)


func back() -> void:
	if _stack.size() <= 1:
		return
	var leaving := current()
	if leaving.has_method("offer_purchase_prompt") and leaving.offer_purchase_prompt():
		return
	if leaving.has_method("on_back") and leaving.on_back():
		return
	var top: Screen = _stack.pop_back()
	if top.get_parent():
		top.get_parent().remove_child(top)
	top.queue_free()
	current().visible = true
	current().resumed()
	_refresh_header()
	_log_screen(screen_key(current()))


## Pops screens until `screen_name` is on top. Returns false when it is not in the stack.
func back_to(screen_name: String) -> bool:
	if not screen_name in screen_names():
		return false
	while current().name != screen_name:
		back()
	return true


func reload_current() -> void:
	apply_text_size()
	_refresh_header()
	var screen := current()
	if screen:
		screen.reload()


func apply_text_size() -> void:
	var base: Theme = load("res://assets/theme/sewlens_theme.tres")
	if Profile.large_text:
		_title.add_theme_font_size_override("font_size", HEADER_LARGE_FONT)
	else:
		_title.remove_theme_font_size_override("font_size")
	if not Profile.large_text:
		theme = base
		return
	var bigger := base.duplicate(true) as Theme
	bigger.default_font_size = 24
	bigger.set_font_size("font_size", "CaptionLabel", 20)
	bigger.set_font_size("font_size", "ErrorLabel", 22)
	bigger.set_font_size("font_size", "HeadingLabel", 34)
	bigger.set_font_size("font_size", "TitleLabel", 28)
	bigger.set_font_size("font_size", "PrimaryButton", 26)
	bigger.set_font_size("font_size", "LineEdit", 28)
	bigger.set_font_size("font_size", "SectionLabel", 18)
	bigger.set_font_size("font_size", "NoticeLabel", 22)
	bigger.set_font_size("font_size", "BadgeLabel", 18)
	bigger.set_font_size("font_size", "PriceLabel", 30)
	bigger.set_font_size("font_size", "TextLink", 22)
	theme = bigger


func _log_screen(screen_name: String) -> void:
	NativeBridge.log_event("screen_view", {"screen_name": screen_name, "screen_class": "SewLens"})


func _refresh_header() -> void:
	var screen := current()
	_title.text = tr(screen.title_key()) if screen else tr("app_name")
	var branded := screen == null or screen.title_key() == "app_name"
	_logo.visible = branded
	_title.visible = not branded
	_back.visible = screen != null and screen.shows_back() and _stack.size() > 1
	_settings.visible = screen != null and screen.shows_settings()
	_back.tooltip_text = tr("nav_back")
	_settings.tooltip_text = tr("nav_settings")


## Previews a notched phone on desktop. Pass Vector4(-1, -1, -1, -1) to use the device again.
func simulate_insets(insets: Vector4) -> void:
	simulated_insets = insets
	_apply_safe_area()


func _apply_safe_area() -> void:
	var insets := Vector4.ZERO
	if simulated_insets.x >= 0.0:
		insets = simulated_insets
	elif OS.has_feature("mobile"):
		var window := DisplayServer.window_get_size()
		var safe := DisplayServer.get_display_safe_area()
		var ratio := get_viewport_rect().size.y / maxf(1.0, float(window.y))
		insets = Vector4(
			safe.position.y,
			maxf(0.0, float(window.x - safe.end.x)),
			maxf(0.0, float(window.y - safe.end.y)),
			safe.position.x
		) * ratio
	var top := insets.x
	var right := insets.y
	var left := insets.w
	_title.offset_top = top
	_title.offset_bottom = top + HEADER_HEIGHT
	_title.offset_left = left + 60.0
	_title.offset_right = -right - 60.0
	_logo.offset_top = top + 12.0
	_logo.offset_bottom = top + 48.0
	_line.offset_top = top + HEADER_HEIGHT - 1.0
	_line.offset_bottom = top + HEADER_HEIGHT
	_back.offset_top = top + 4.0
	_back.offset_bottom = top + 56.0
	_back.offset_left = left + 4.0
	_back.offset_right = left + 56.0
	_settings.offset_top = top + 4.0
	_settings.offset_bottom = top + 56.0
	_settings.offset_left = -right - 56.0
	_settings.offset_right = -right - 4.0
	_host.offset_top = top + HEADER_HEIGHT
	_host.offset_bottom = -insets.z
	_host.offset_left = left
	_host.offset_right = -right
