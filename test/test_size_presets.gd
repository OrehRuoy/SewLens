extends GutTest
## Fast US standard size presets (XS-2XL, Women's/Men's), Settings toggle,
## and ResultScreen switching between standard-size flow and exact measurements.

const Fixture := preload("res://test/support/screen_fixture.gd")
const PATH := "user://test_size_presets_profile.json"


func before_each() -> void:
	Profile.path = PATH
	Profile.load_profile()
	TranslationServer.set_locale("en")


func after_each() -> void:
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	Profile.path = Profile.DEFAULT_PATH
	Profile.load_profile()
	TranslationServer.set_locale("en")


func test_every_preset_has_all_catalog_keys_and_passes_validation() -> void:
	var all_keys := DesignCatalog.measurement_keys()
	assert_eq(all_keys.size(), 35)
	for fit in SizePresets.FITS:
		for size_label in SizePresets.SIZES:
			var preset := SizePresets.measurements(fit, size_label)
			assert_eq(preset.size(), all_keys.size(), "%s %s key count" % [fit, size_label])
			for key in all_keys:
				assert_true(preset.has(key), "%s %s missing %s" % [fit, size_label, key])
			var errors := DesignCatalog.validate_all(preset)
			assert_eq(errors, {}, "%s %s validation" % [fit, size_label])
			for pair in DesignCatalog.ORDERED_PAIRS:
				var small := str(pair[0])
				var large := str(pair[1])
				assert_lt(float(preset[small]), float(preset[large]), "%s %s %s < %s" % [fit, size_label, small, large])
			for design in DesignCatalog.design_names():
				assert_eq(DesignCatalog.missing(design, preset), [], "%s %s missing for %s" % [fit, size_label, design])


func test_profile_persists_size_preferences_with_default_off() -> void:
	assert_false(Profile.use_exact_measurements)
	assert_eq(Profile.size_fit, "women")
	assert_eq(Profile.size_label, "M")
	Profile.set_use_exact_measurements(true)
	Profile.set_size_preset("men", "XL")
	assert_true(Profile.save())
	Profile.load_profile()
	assert_true(Profile.use_exact_measurements)
	assert_eq(Profile.size_fit, "men")
	assert_eq(Profile.size_label, "XL")
	Profile.set_size_preset("invalid", "9XL")
	assert_eq(Profile.size_fit, "women")
	assert_eq(Profile.size_label, "M")


func test_settings_exact_measurements_switch_defaults_off_and_saves() -> void:
	var main := Fixture.make_main(self)
	Fixture.open(main, ["settings", {}])
	await _frames(2)
	var toggle := main.find_child("ExactMeasurementsButton", true, false) as Button
	assert_not_null(toggle)
	assert_false(toggle.button_pressed)
	var note := main.find_child("ExactMeasurementsNote", true, false) as Label
	assert_not_null(note)
	assert_true(note.text.contains("US standard sizes"))
	toggle.button_pressed = true
	await _frames(2)
	assert_true(Profile.use_exact_measurements)
	main.queue_free()


func test_result_screen_uses_fast_us_standard_sizes_by_default() -> void:
	Profile.measurements = {}
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.go("result", {}, true)
	await _frames(2)
	assert_not_null(main.find_child("SizeCard", true, false))
	var us_note := main.find_child("UsSizeNote", true, false) as Label
	assert_not_null(us_note)
	assert_eq(us_note.text, "US standard sizes")
	assert_not_null(main.find_child("Fit_women", true, false))
	assert_not_null(main.find_child("Fit_men", true, false))
	(main.find_child("Fit_men", true, false) as Button).pressed.emit()
	(main.find_child("Size_L", true, false) as Button).pressed.emit()
	await _frames(2)
	assert_eq(Profile.size_fit, "men")
	assert_eq(Profile.size_label, "L")
	var go_on := main.find_child("ContinueButton", true, false) as Button
	assert_eq(go_on.text, "Make my pattern")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	go_on.pressed.emit()
	await _frames(4)
	assert_eq(main.current().name, "draft")
	assert_eq(DesignCatalog.validate_all(Profile.measurements), {})
	assert_almost_eq(float(Profile.measurements.chest), 1090.0, 0.01)
	main.queue_free()


func test_result_screen_hides_fit_selector_for_accessories_and_womens_only_designs() -> void:
	var main := Fixture.make_main(self)
	for design in ["florent", "trayvon", "sasha", "penelope"]:
		main.session = Fixture.session()
		main.session.design = design
		main.go("result", {}, true)
		await _frames(2)
		assert_null(main.find_child("Fit_women", true, false), design)
		assert_null(main.find_child("Fit_men", true, false), design)
		assert_not_null(main.find_child("Size_M", true, false), design)
	main.queue_free()


func test_result_screen_preserves_exact_measurement_flow_when_enabled() -> void:
	Profile.use_exact_measurements = true
	Profile.measurements = {}
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	main.go("result", {}, true)
	await _frames(2)
	assert_null(main.find_child("SizeCard", true, false))
	var go_on := main.find_child("ContinueButton", true, false) as Button
	assert_eq(go_on.text, "Next: measurements")
	go_on.pressed.emit()
	await _frames(2)
	assert_eq(main.current().name, "measure")
	main.queue_free()


func test_settings_default_size_and_fit_persist_and_preselect() -> void:
	Profile.measurements = {"chest": 960.0}
	Profile.use_exact_measurements = false
	var main := Fixture.make_main(self)
	Fixture.open(main, ["settings", {}])
	await _frames(2)
	var size_opt := main.find_child("DefaultSizeOption", true, false) as OptionButton
	var fit_opt := main.find_child("DefaultFitOption", true, false) as OptionButton
	assert_not_null(size_opt)
	assert_not_null(fit_opt)
	assert_eq(str(size_opt.get_item_metadata(size_opt.selected)), "M")
	assert_eq(str(fit_opt.get_item_metadata(fit_opt.selected)), "women")
	# Select XL and Men's in Settings.
	size_opt.select(4)
	size_opt.item_selected.emit(4)
	fit_opt.select(1)
	fit_opt.item_selected.emit(1)
	await _frames(2)
	assert_eq(Profile.size_label, "XL")
	assert_eq(Profile.size_fit, "men")
	assert_false(Profile.use_exact_measurements)
	assert_eq(Profile.measurements, {"chest": 960.0}, "Settings defaults must not clear saved measurements")
	# Reload profile from disk and verify persistence.
	Profile.size_fit = "women"
	Profile.size_label = "S"
	Profile.load_profile()
	assert_eq(Profile.size_label, "XL")
	assert_eq(Profile.size_fit, "men")
	# Result screen preselects saved defaults.
	main.session = Fixture.session()
	main.go("result", {}, true)
	await _frames(2)
	assert_eq((main.find_child("Size_XL", true, false) as Button).theme_type_variation, "PrimaryButton")
	assert_eq((main.find_child("Fit_men", true, false) as Button).theme_type_variation, "PrimaryButton")
	# Women's-only design uses women's sizing without overwriting saved preference.
	main.session = Fixture.session()
	main.session.design = "sasha"
	main.go("result", {}, true)
	await _frames(2)
	assert_eq(SizePresets.effective_fit("sasha", Profile.size_fit), "women")
	assert_eq(Profile.size_fit, "men")
	# Men's-only design uses men's sizing without overwriting saved preference.
	assert_eq(SizePresets.effective_fit("trayvon", "women"), "men")
	main.queue_free()


func test_old_profile_missing_size_keys_migrates_and_preserves_data() -> void:
	var legacy := {
		"version": 1,
		"measurements": {"chest": 980.0},
		"onboarded": true,
		"reviewVersion": "1.0.27",
		"reviewAskedAt": 1700000000,
	}
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(legacy))
	file.close()
	Profile.load_profile()
	assert_eq(Profile.size_fit, "women")
	assert_eq(Profile.size_label, "M")
	assert_eq(Profile.measurements, {"chest": 980.0})
	assert_true(Profile.onboarded)
	assert_eq(Profile.review_version, "1.0.27")
	assert_eq(Profile.review_asked_at, 1700000000)
	var saved = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	assert_eq(saved.sizeFit, "women")
	assert_eq(saved.sizeLabel, "M")
	assert_eq(saved.reviewVersion, "1.0.27")
	# Existing valid saved values are not overwritten on reload.
	Profile.set_size_preset("men", "2XL")
	Profile.save()
	Profile.load_profile()
	assert_eq(Profile.size_fit, "men")
	assert_eq(Profile.size_label, "2XL")


func _frames(count: int) -> void:
	for _index in count:
		await get_tree().process_frame
