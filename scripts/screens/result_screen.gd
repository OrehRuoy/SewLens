extends Screen
## The picked design, fit sliders, and the way on to measuring and drafting.

var _sliders := {}
var _value_labels := {}


func title_key() -> String:
	return "title_result"


func enter(_params: Dictionary) -> void:
	_note_design_shown()
	_render()


func resumed() -> void:
	_note_design_shown()
	_render()


## Once per design for this photo or manual pick. reload() calls enter again,
## and a design change comes back through resumed(), so the session remembers it.
func _note_design_shown() -> void:
	var design := str(session().get("design", ""))
	if design == "":
		return
	var shown: Dictionary = session().get("shown_designs", {})
	if shown.has(design):
		return
	shown[design] = true
	session()["shown_designs"] = shown
	var source := str(session().get("design_source", ""))
	if source != "photo" and source != "manual":
		source = "photo" if str(session().get("photo_path", "")) != "" else "manual"
	NativeBridge.log_event("design_shown", {"design": design, "source": source})


func _render() -> void:
	_sliders.clear()
	_value_labels.clear()
	var page := build_page()
	var pick: Dictionary = session().get("pick", {})
	var design := str(session().get("design", ""))
	var photo := str(session().get("photo_path", ""))
	if photo != "":
		page.add_child(UI.photo_rect(photo, 180))
	if design == "":
		var unsupported := str(pick.get("unsupported", ""))
		var key := "result_unsupported_polo" if unsupported == "polo" else "result_unsupported_shorts" if unsupported == "shorts" else "result_none"
		page.add_child(UI.label(tr(key)))
		var choose := UI.button(tr("btn_choose_other"), true)
		choose.name = "ChooseButton"
		choose.pressed.connect(func() -> void: router.go("designs"))
		page.add_child(choose)
		return
	var card := UI.card()
	page.add_child(UI.card_panel(card))
	card.add_child(UI.badge(tr("cat_" + str(DesignCatalog.design(design).get("category", "tops")))))
	card.add_child(UI.heading(DesignCatalog.display_name(design)))
	var preview_tex := DesignCatalog.preview_texture(design)
	if preview_tex != null:
		var preview_frame := UI.preview_frame(preview_tex, Vector2(165, 220), 12, "DesignPreview")
		preview_frame.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		card.add_child(preview_frame)
		var preview_caption := UI.caption(tr("result_preview_caption"))
		preview_caption.name = "DesignPreviewCaption"
		preview_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		card.add_child(preview_caption)
	if pick.get("closest", false) and str(pick.get("design", "")) == design:
		card.add_child(UI.label(tr("result_closest")))
	var explanation := str(pick.get("explanation", ""))
	if explanation != "" and str(pick.get("design", "")) == design:
		card.add_child(UI.caption(explanation))
	var other := UI.flat_button(tr("btn_choose_other"), "TextLink")
	other.name = "ChooseButton"
	other.pressed.connect(func() -> void: router.go("designs"))
	card.add_child(other)
	var sliders := DesignCatalog.sliders(design)
	if not sliders.is_empty():
		var fit := UI.card()
		fit.add_theme_constant_override("separation", 10)
		fit.add_child(UI.label(tr("result_fit_heading"), "TitleLabel"))
		fit.add_child(UI.caption(tr("result_fit_body")))
		for slider in sliders:
			fit.add_child(_slider_row(design, slider))
		var reset := UI.flat_button(tr("btn_reset_fit"), "TextLink")
		reset.name = "ResetButton"
		reset.pressed.connect(_reset_fit.bind(design))
		fit.add_child(reset)
		page.add_child(UI.card_panel(fit))
	var use_standard := not Profile.use_exact_measurements or bool(session().get("use_standard_size", false))
	if not use_standard:
		var progress := _core_progress(design)
		page.add_child(UI.bullet(tr("fmt_measurements_saved") % [progress.saved, progress.total], "tape"))
		var go_on := UI.button(tr("btn_continue_measure") if not progress.missing.is_empty() else tr("btn_draft"), true)
		go_on.name = "ContinueButton"
		go_on.pressed.connect(_continue.bind(design))
		page.add_child(go_on)
	else:
		page.add_child(_size_picker(design))
		var go_on := UI.button(tr("btn_draft"), true)
		go_on.name = "ContinueButton"
		go_on.pressed.connect(_continue_preset.bind(design))
		page.add_child(go_on)


func _slider_row(design: String, slider: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var top := UI.row()
	var name_label := UI.label(tr("opt_" + str(slider.key)))
	top.add_child(name_label)
	var options: Dictionary = session().get("options", {})
	var fraction := float(options.get(slider.key, float(slider.default) / 100.0))
	var value := UI.label(ResultFit.percent_text(fraction))
	value.add_theme_color_override("font_color", UI.GOLD)
	value.size_flags_horizontal = Control.SIZE_SHRINK_END
	value.autowrap_mode = TextServer.AUTOWRAP_OFF
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(value)
	box.add_child(top)
	var control := HSlider.new()
	control.name = "Slider_" + str(slider.key)
	control.min_value = float(slider.min)
	control.max_value = float(slider.max)
	control.step = 0.5
	control.value = fraction * 100.0
	control.custom_minimum_size = Vector2(0, 40)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.value_changed.connect(_on_slider.bind(design, str(slider.key)))
	box.add_child(control)
	_sliders[slider.key] = control
	_value_labels[slider.key] = value
	return box


func _on_slider(points: float, design: String, key: String) -> void:
	var options: Dictionary = session().get("options", {})
	options[key] = points / 100.0
	session().options = ResultFit.clamp_sliders(design, options)
	_value_labels[key].text = ResultFit.percent_text(session().options[key])


func _reset_fit(design: String) -> void:
	session().options = ResultFit.defaults_with(design, {})
	for key in _sliders:
		_sliders[key].set_value_no_signal(float(session().options[key]) * 100.0)
		_value_labels[key].text = ResultFit.percent_text(session().options[key])


func _core_progress(design: String) -> Dictionary:
	var missing: Array = []
	var saved := 0
	for key in DesignCatalog.core_keys(design):
		var measurement_key := str(key)
		var stored = Profile.measurements.get(measurement_key, null)
		if stored != null and DesignCatalog.validate(measurement_key, float(stored)) == "":
			saved += 1
		else:
			missing.append(measurement_key)
	return {"missing": missing, "saved": saved, "total": saved + missing.size()}


func _size_picker(design: String) -> Control:
	var card := UI.card()
	card.name = "SizeCard"
	card.add_theme_constant_override("separation", 10)
	card.add_child(UI.label(tr("size_heading"), "TitleLabel"))
	var us_note := UI.caption(tr("size_us_note"))
	us_note.name = "UsSizeNote"
	card.add_child(us_note)
	var fit := SizePresets.effective_fit(design, Profile.size_fit)
	if SizePresets.shows_fit_selector(design):
		var fit_row := UI.row(8)
		for choice in SizePresets.FITS:
			var label_key := "size_fit_women" if choice == "women" else "size_fit_men"
			var btn := UI.button(tr(label_key), choice == fit)
			btn.name = "Fit_" + choice
			btn.pressed.connect(_select_fit.bind(choice))
			fit_row.add_child(btn)
		card.add_child(fit_row)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for size_label in SizePresets.SIZES:
		var btn := UI.button(size_label, size_label == Profile.size_label)
		btn.name = "Size_" + size_label
		btn.autowrap_mode = TextServer.AUTOWRAP_OFF
		btn.pressed.connect(_select_size.bind(size_label))
		grid.add_child(btn)
	card.add_child(grid)
	var preview := UI.caption(_size_preview_text(design, fit, Profile.size_label))
	preview.name = "SizePreview"
	card.add_child(preview)
	return UI.card_panel(card)


func _size_preview_text(design: String, fit: String, size_label: String) -> String:
	var preset := SizePresets.measurements(fit, size_label)
	var unit := LocaleService.units()
	var parts: PackedStringArray = []
	for key in SizePresets.preview_keys(design):
		var meas_key := str(key)
		parts.append("%s %s" % [DesignCatalog.measurement_name(meas_key), Units.format(float(preset[meas_key]), unit, DesignCatalog.kind(meas_key))])
	return tr("fmt_size_preview") % [size_label, " · ".join(parts)]


func _select_fit(fit: String) -> void:
	Profile.set_size_preset(fit, Profile.size_label)
	Profile.save()
	_render()


func _select_size(size_label: String) -> void:
	Profile.set_size_preset(Profile.size_fit, size_label)
	Profile.save()
	_render()


func _continue_preset(design: String) -> void:
	var fit := SizePresets.effective_fit(design, Profile.size_fit)
	var preset := SizePresets.measurements(fit, Profile.size_label)
	if Profile.use_exact_measurements:
		session()["draft_measurements"] = preset
	else:
		session().erase("draft_measurements")
		for key in preset:
			Profile.measurements[key] = float(preset[key])
		Profile.save()
	NativeBridge.log_pattern_started(session())
	NativeBridge.log_event("design_continue_tapped", {
		"design": design,
		"missing": 0,
		"size_fit": fit,
		"size_label": Profile.size_label,
	})
	router.go("draft")


func _continue(design: String) -> void:
	session().erase("draft_measurements")
	var missing: Array = _core_progress(design).missing
	NativeBridge.log_event("design_continue_tapped", {"design": design, "missing": missing.size()})
	if missing.is_empty():
		router.go("draft")
	else:
		router.go("measure", {"keys": missing, "then": "draft"})
