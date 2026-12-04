extends Screen
## Start of the flow: take or choose a photo, or skip straight to the design list.

const SAMPLE_PHOTO := "res://assets/sample_garment.jpg"

var _error: Label
var _photo_source := "library"
var _balance: VBoxContainer
## One out_of_patterns_shown per visit at zero, the first time this screen is actually visible.
var _reported_out := false


func enter(_params: Dictionary) -> void:
	var page := build_page()
	page.add_child(SlideArt.new("photo", 168.0))
	var tagline := UI.label(tr("app_tagline"), "SectionLabel")
	tagline.uppercase = true
	tagline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(tagline)
	var heading := UI.heading(tr("home_heading"))
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(heading)
	var body := UI.label(tr("home_body"), "CaptionLabel")
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(body)
	_balance = VBoxContainer.new()
	_balance.name = "PatternBalance"
	_balance.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_balance.add_theme_constant_override("separation", 14)
	page.add_child(_balance)
	_rebuild_pattern_balance()
	if not Billing.updated.is_connected(_rebuild_pattern_balance):
		Billing.updated.connect(_rebuild_pattern_balance)
	if not Profile.changed.is_connected(_rebuild_pattern_balance):
		Profile.changed.connect(_rebuild_pattern_balance)
	_error = UI.error_label()
	page.add_child(_error)
	if NativeBridge.can_use_camera():
		var camera := UI.icon_button(tr("btn_take_photo"), "camera", true)
		camera.name = "CameraButton"
		camera.pressed.connect(_pick.bind("camera"))
		page.add_child(camera)
	var library := UI.icon_button(tr("btn_choose_photo"), "image", not NativeBridge.can_use_camera())
	library.name = "LibraryButton"
	library.pressed.connect(_pick.bind("library"))
	page.add_child(library)
	var sample := UI.icon_button(tr("btn_sample_photo"), "sparkle")
	sample.name = "SampleButton"
	sample.pressed.connect(_use_photo.bind(SAMPLE_PHOTO))
	page.add_child(sample)
	page.add_child(UI.spacer(4))
	var manual := UI.list_row(tr("btn_pick_design_manual"), "grid")
	manual.name = "ManualButton"
	manual.pressed.connect(_choose_manually)
	var profile := UI.list_row(tr("btn_my_measurements"), "tape")
	profile.name = "MeasurementsButton"
	profile.pressed.connect(func() -> void: router.go("measurements"))
	var saved := UI.list_row(tr("btn_my_patterns"), "page")
	saved.name = "MyPatternsButton"
	saved.pressed.connect(func() -> void: router.go("patterns"))
	page.add_child(UI.group([manual, profile, saved]))
	var privacy := UI.bullet(tr("onb_privacy"), "lock")
	(privacy.get_child(1) as Label).theme_type_variation = "CaptionLabel"
	page.add_child(privacy)
	if not NativeBridge.photo_finished.is_connected(_on_photo):
		NativeBridge.photo_finished.connect(_on_photo)


func resumed() -> void:
	_rebuild_pattern_balance()


## Remaining patterns. Hidden with Unlimited. Rebuilt when a purchase, a spent credit, or a finished pattern lands.
func _rebuild_pattern_balance() -> void:
	if _balance == null or not is_instance_valid(_balance):
		return
	for child in _balance.get_children():
		_balance.remove_child(child)
		child.queue_free()
	if Billing.has_unlimited():
		_balance.visible = false
		return
	var left := Profile.patterns_left()
	var text := tr("home_left_free")
	if Profile.successful_patterns >= 1:
		if left <= 0:
			text = tr("home_left_zero")
		elif left == 1:
			text = tr("home_left_one")
		else:
			text = tr("home_left_many") % left
	var line := UI.caption(text)
	line.name = "PatternsLeft"
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_balance.add_child(line)
	_balance.visible = true
	if Profile.successful_patterns < 1:
		return
	if left <= 0:
		_balance.add_child(_patterns_card())
		if is_visible_in_tree() and not _reported_out:
			_reported_out = true
			NativeBridge.log_event("out_of_patterns_shown", {"surface": "home"})
		return
	_reported_out = false
	var buy := UI.button(tr("btn_buy_more"), true)
	buy.name = "BuyMoreButton"
	buy.pressed.connect(_buy_more)
	_balance.add_child(buy)


func _buy_more() -> void:
	NativeBridge.log_event("buy_more_tapped", {"surface": "home"})
	router.go("paywall", {"source": "home"})


## Shown when nothing is left to draft. SeeOptionsButton keeps its name for the tests.
func _patterns_card() -> Control:
	var card := UI.card()
	var top := UI.row(12)
	var glyph := LineIcon.new("tag", UI.GOLD, 26.0)
	glyph.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	top.add_child(glyph)
	top.add_child(UI.label(tr("home_out_title"), "TitleLabel"))
	card.add_child(top)
	card.add_child(UI.label(tr("home_out_body")))
	var options := UI.button(tr("btn_buy_more"), true)
	options.name = "SeeOptionsButton"
	options.pressed.connect(_buy_more)
	card.add_child(options)
	var panel := UI.card_panel(card)
	panel.name = "PatternsCard"
	return panel


func _exit_tree() -> void:
	if Billing.updated.is_connected(_rebuild_pattern_balance):
		Billing.updated.disconnect(_rebuild_pattern_balance)
	if Profile.changed.is_connected(_rebuild_pattern_balance):
		Profile.changed.disconnect(_rebuild_pattern_balance)
	if NativeBridge.photo_finished.is_connected(_on_photo):
		NativeBridge.photo_finished.disconnect(_on_photo)


func _pick(source: String) -> void:
	show_error(_error, "")
	_photo_source = source
	NativeBridge.pick_photo(source)


func _on_photo(status: String, path: String) -> void:
	if not visible:
		return
	match status:
		"ok":
			_use_photo(path)
		"cancelled":
			pass
		"unavailable":
			show_error(_error, "photo_unavailable")
		_:
			show_error(_error, "photo_failed")


func _use_photo(path: String) -> void:
	var source := "sample" if path.begins_with("res://") else _photo_source
	session().clear()
	session().photo_path = path
	session().photo_source = source
	if Profile.photo_consent:
		_send_photo()
	else:
		router.go("consent")


func _send_photo() -> void:
	NativeBridge.log_pattern_started(session())
	NativeBridge.log_event("photo_submitted", {"source": str(session().get("photo_source", ""))})
	router.go("analyze")


func _choose_manually() -> void:
	session().clear()
	router.go("designs")
