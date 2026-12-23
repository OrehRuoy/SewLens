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


func _frames(count: int) -> void:
	for _index in count:
		await get_tree().process_frame
