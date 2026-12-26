extends GutTest

const PATH := "user://test_measurements_profile.json"


func before_each() -> void:
	Profile.path = PATH
	Profile.load_profile()


func after_each() -> void:
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	Profile.path = Profile.DEFAULT_PATH
	Profile.load_profile()


func test_catalog_lists_every_design_with_measurements() -> void:
	var names := DesignCatalog.design_names()
	assert_eq(names.size(), 22)
	for name in names:
		assert_gt(DesignCatalog.required_measurements(name).size(), 0, name)
		assert_true(DesignCatalog.design(name).get("category", "") in DesignCatalog.categories(), name)
		for key in DesignCatalog.required_measurements(name):
			assert_false(DesignCatalog.measurement(key).is_empty(), "%s needs %s" % [name, key])
			assert_true(BodyDiagram.has_spec(key), "diagram for %s" % key)


func test_typical_values_pass_validation() -> void:
	for key in DesignCatalog.measurement_keys():
		var typical := float(DesignCatalog.measurement(key).typical)
		assert_eq(DesignCatalog.validate(key, typical), "", key)


func test_out_of_range_values_fail() -> void:
	assert_eq(DesignCatalog.validate("chest", 96.0), "err_too_small", "96 mm is a cm typo")
	assert_eq(DesignCatalog.validate("chest", 9600.0), "err_too_large")
	assert_eq(DesignCatalog.validate("chest", NAN), "err_not_number")
	assert_eq(DesignCatalog.validate("shoulderSlope", 45.0), "err_too_large")
	assert_eq(DesignCatalog.validate("noSuchThing", 10.0), "err_unknown_measurement")


func test_ordered_pairs() -> void:
	var errors := DesignCatalog.validate_all({"waistToSeat": 300.0, "waistToUpperLeg": 250.0, "waist": 800.0})
	assert_eq(errors.get("waistToSeat", ""), "err_order")
	assert_false(errors.has("waist"))
	assert_true(DesignCatalog.validate_all({"waistToSeat": 200.0, "waistToUpperLeg": 280.0}).is_empty())


func test_missing_measurements_for_a_design() -> void:
	Profile.measurements = {"chest": 1000.0, "neck": 380.0, "hips": 10.0}
	var missing := Profile.missing_for("aaron")
	assert_false("chest" in missing)
	assert_true("hips" in missing, "an invalid stored value counts as missing")
	assert_true("biceps" in missing)
	assert_eq(Profile.missing_for("florent"), ["head"])


func test_profile_round_trip_and_overrides() -> void:
	assert_eq(Profile.set_measurement("chest", 1000.0), "")
	assert_eq(Profile.set_measurement("waist", 5.0), "err_too_small")
	Profile.onboarded = true
	Profile.set_units_override("inch")
	Profile.set_paper_override("Letter")
	assert_true(Profile.save())
	Profile.measurements = {}
	Profile.set_units_override("")
	Profile.load_profile()
	assert_eq(Profile.measurements, {"chest": 1000.0})
	assert_true(Profile.onboarded)
	assert_eq(LocaleService.units(), "inch")
	assert_eq(LocaleService.paper(), "Letter")
	Profile.set_units_override("feet")
	assert_eq(Profile.units_override, "", "unknown units fall back to automatic")


func test_corrupt_profile_loads_empty() -> void:
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	file.store_string("{not json")
	file.close()
	Profile.load_profile()
	assert_eq(Profile.measurements, {})
	assert_false(Profile.onboarded)


func test_core_keys_follow_the_short_list() -> void:
	var expected := {
		"aaron": ["chest", "hips", "hpsToWaistBack"],
		"bella": ["chest", "highBust", "waist", "hpsToWaistBack"],
		"bent": ["chest", "hpsToWaistBack"],
		"brian": ["chest", "hpsToWaistBack"],
		"bruce": ["hips", "upperLeg", "waistToHips", "waistToUpperLeg"],
		"charlie": ["waist", "seat", "waistToFloor", "waistToKnee"],
		"florent": ["head"],
		"hugo": ["chest", "hips", "hpsToWaistBack"],
		"jaeger": ["chest", "waist", "hips", "hpsToWaistBack"],
		"lily": ["waist", "seat", "waistToFloor", "waistToKnee"],
		"paco": ["waist", "seat", "waistToFloor", "waistToKnee"],
		"penelope": ["seat", "waist", "waistToHips", "waistToKnee", "waistToSeat"],
		"sandy": ["hips", "waist", "waistToFloor", "waistToHips"],
		"sasha": ["chest", "highBust", "waist", "hpsToWaistBack", "waistToKnee"],
		"simon": ["chest", "waist", "hips", "hpsToWaistBack"],
		"simone": ["chest", "highBust", "waist", "hips", "hpsToWaistBack"],
		"sophie": ["bustFront", "underbust", "seat", "hpsToWaistBack", "waistToKnee"],
		"teagan": ["chest", "waist", "hips", "hpsToWaistBack"],
		"titan": ["waist", "seat", "waistToFloor", "waistToKnee"],
		"trayvon": ["hpsToWaistBack", "neck", "waistToHips"],
		"umbra": ["waist", "hips", "seat", "waistToSeat"],
		"wahid": ["chest", "waist", "hips", "hpsToWaistBack"],
	}
	assert_eq(expected.size(), DesignCatalog.design_names().size())
	for name in DesignCatalog.design_names():
		var required := DesignCatalog.required_measurements(name)
		var core: Array = DesignCatalog.core_keys(name)
		assert_eq(core, expected[name], name)
		if required.size() <= 5:
			assert_eq(core, required, "%s keeps every key" % name)
		else:
			var cap := 5 if DesignCatalog.CORE_OVERRIDES.has(name) or "highBust" in required else 4
			assert_lte(core.size(), cap, name)
			assert_lt(core.size(), required.size(), name)


func test_estimate_covers_every_required_key() -> void:
	for name in DesignCatalog.design_names():
		var required: Array = DesignCatalog.required_measurements(name)
		var empty: Dictionary = DesignCatalog.estimate(name, {})
		assert_eq(empty.size(), required.size(), name)
		_assert_matches(empty, _typicals(name), name)
		assert_eq(DesignCatalog.validate_all(empty), {}, "%s typical estimates" % name)
		var core_saved := {}
		for key in DesignCatalog.core_keys(name):
			core_saved[key] = float(DesignCatalog.measurement(key).typical)
		var from_core: Dictionary = DesignCatalog.estimate(name, core_saved)
		_assert_matches(from_core, _typicals(name), "%s core at typical" % name)
		assert_eq(DesignCatalog.validate_all(from_core), {}, name)
		for edge in ["min", "max"]:
			var edged := {}
			for key in DesignCatalog.core_keys(name):
				edged[key] = float(DesignCatalog.measurement(key)[edge])
			var estimated: Dictionary = DesignCatalog.estimate(name, edged)
			assert_eq(estimated.size(), required.size(), "%s %s" % [name, edge])
			for key in edged:
				assert_almost_eq(float(estimated[key]), float(edged[key]), 0.001, "%s keeps saved %s" % [name, key])
			assert_eq(DesignCatalog.validate_all(estimated), {}, "%s at %s" % [name, edge])
		var saved := _typicals(name)
		var echoed: Dictionary = DesignCatalog.estimate(name, saved)
		assert_eq(echoed.size(), saved.size(), name)
		for key in saved:
			assert_almost_eq(float(echoed[key]), float(saved[key]), 0.001, "%s saved %s" % [name, key])
		var bumped := saved.duplicate()
		var bump_key: String = "biceps" if bumped.has("biceps") else str(required[0])
		bumped[bump_key] = float(bumped[bump_key]) + 1.0
		if DesignCatalog.validate_all(bumped).is_empty():
			var kept: Dictionary = DesignCatalog.estimate(name, bumped)
			assert_almost_eq(float(kept[bump_key]), float(bumped[bump_key]), 0.001, "%s keeps a saved %s" % [name, bump_key])


func test_estimate_scales_from_the_core_and_does_not_save() -> void:
	var saved := {"chest": 1200.0, "hips": 950.0, "hpsToWaistBack": 440.0}
	var before := saved.duplicate()
	var aaron: Dictionary = DesignCatalog.estimate("aaron", saved)
	assert_eq(saved, before, "the saved map is not changed")
	assert_almost_eq(float(aaron.biceps), 372.0, 0.02, "biceps follows the chest")
	assert_almost_eq(float(aaron.neck), 444.0, 0.02)
	assert_almost_eq(float(aaron.shoulderToShoulder), 516.0, 0.02, "shoulder width follows the chest")
	assert_almost_eq(float(aaron.hpsToBust), 260.0, 0.02, "lengths stay typical when the core length is typical")
	assert_almost_eq(float(aaron.shoulderSlope), 13.0, 0.001)
	var tall := {"chest": 1000.0, "hips": 950.0, "hpsToWaistBack": 484.0}
	var lengths: Dictionary = DesignCatalog.estimate("aaron", tall)
	assert_almost_eq(float(lengths.hpsToBust), 286.0, 0.02)
	assert_almost_eq(float(lengths.waistToArmpit), 253.0, 0.02)
	assert_almost_eq(float(lengths.waistToHips), 121.0, 0.02)
	assert_almost_eq(float(lengths.biceps), 310.0, 0.02)
	var wide: Dictionary = DesignCatalog.estimate("aaron", {"chest": 1700.0})
	assert_almost_eq(float(wide.neck), 560.0, 0.001, "neck is clamped to its maximum")
	var bella: Dictionary = DesignCatalog.estimate("bella", {"waist": 1000.0})
	assert_almost_eq(float(bella.chest), 1250.0, 0.02, "chest uses the core girth when it was not saved")
	assert_almost_eq(float(bella.biceps), 387.5, 0.02)
	assert_almost_eq(float(bella.waistBack), 500.0, 0.02, "waist back follows the waist")
	var charlie: Dictionary = DesignCatalog.estimate("charlie", {"seat": 1200.0})
	assert_almost_eq(float(charlie.knee), 456.0, 0.02, "knee follows the seat when hips are absent")
	assert_almost_eq(float(charlie.seatBack), 600.0, 0.02)
	var hugo: Dictionary = DesignCatalog.estimate("hugo", {"chest": 1200.0, "hips": 950.0, "hpsToWaistBack": 440.0})
	assert_almost_eq(float(hugo.head), 570.0, 0.001, "head stays typical")
	assert_almost_eq(float(hugo.shoulderSlope), 13.0, 0.001)
	assert_almost_eq(float(hugo.shoulderToWrist), 600.0, 0.02, "arm length follows the core length")
	assert_almost_eq(float(hugo.shoulderToShoulder), 516.0, 0.02)
	var profile_before := Profile.measurements.duplicate()
	DesignCatalog.estimate("aaron", Profile.measurements)
	assert_eq(Profile.measurements, profile_before)


func test_sophie_bust_keys_scale_from_underbust() -> void:
	var estimated: Dictionary = DesignCatalog.estimate("sophie", {"underbust": 900.0})
	assert_almost_eq(float(estimated.bustFront), 500.0 * 900.0 / 780.0, 0.1, "bust front follows the underbust")
	assert_almost_eq(float(estimated.bustSpan), 190.0 * 900.0 / 780.0, 0.1, "bust span follows the underbust")
	assert_eq(DesignCatalog.validate_all(estimated), {})


func test_simone_keeps_a_saved_high_bust_and_estimates_it_from_the_chest() -> void:
	var kept: Dictionary = DesignCatalog.estimate("simone", {"chest": 1200.0, "highBust": 1050.0})
	assert_almost_eq(float(kept.highBust), 1050.0, 0.001, "a saved high bust stays")
	var estimated: Dictionary = DesignCatalog.estimate("simone", {"chest": 1200.0})
	assert_almost_eq(float(estimated.highBust), 1104.0, 0.02, "high bust follows the chest")


func _typicals(name: String) -> Dictionary:
	var values := {}
	for key in DesignCatalog.required_measurements(name):
		values[key] = float(DesignCatalog.measurement(key).typical)
	return values


func _assert_matches(got: Dictionary, expected: Dictionary, where: String) -> void:
	for key in expected:
		assert_true(got.has(key), "%s missing %s" % [where, key])
		assert_almost_eq(float(got[key]), float(expected[key]), 0.001, "%s %s" % [where, key])


func test_slider_defaults_are_fractions_and_clamped() -> void:
	var options := ResultFit.defaults_with("aaron", {"chestEase": 5.0, "necklineDrop": 0.2})
	assert_almost_eq(float(options.hipsEase), 0.08, 0.0001)
	assert_almost_eq(float(options.chestEase), 0.2, 0.0001, "clamped to the 20% max")
	assert_almost_eq(float(options.necklineDrop), 0.2, 0.0001, "other suggested options pass through")


func test_common_and_ordered_measurement_keys() -> void:
	var common := DesignCatalog.common_measurement_keys()
	assert_eq(common, ["chest", "waist", "hips", "seat", "hpsToWaistBack", "waistToFloor"])
	var ordered := DesignCatalog.ordered_measurement_keys()
	assert_eq(ordered.size(), 35)
	assert_eq(ordered.slice(0, 6), common)
	for key in DesignCatalog.measurement_keys():
		assert_true(key in ordered, key)


func test_measurements_screen_offers_basics_first_and_any_single_key() -> void:
	var Fixture := preload("res://test/support/screen_fixture.gd")
	Fixture.prepare_profile()
	Profile.measurements = {"chest": 980.0}
	var main := Fixture.make_main(self)
	main.go("measurements", {}, true)
	await get_tree().process_frame
	var common_btn := main.find_child("MeasureCommonButton", true, false) as Button
	var all_btn := main.find_child("MeasureAllButton", true, false) as Button
	assert_not_null(common_btn)
	assert_not_null(all_btn)
	assert_eq(common_btn.theme_type_variation, "PrimaryButton")
	assert_ne(all_btn.theme_type_variation, "PrimaryButton")
	assert_not_null(main.find_child("Edit_ankle", true, false), "unsaved measurements can be picked")
	common_btn.pressed.emit()
	await get_tree().process_frame
	assert_eq(main.current().name, "measure")
	assert_eq(main.current().get("keys"), ["chest", "waist", "hips", "seat", "hpsToWaistBack", "waistToFloor"])
	main.go("measurements", {}, true)
	await get_tree().process_frame
	(main.find_child("MeasureAllButton", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	assert_eq(main.current().get("keys"), DesignCatalog.ordered_measurement_keys())
	main.go("measurements", {}, true)
	await get_tree().process_frame
	(main.find_child("Edit_neck", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	assert_eq(main.current().get("keys"), ["neck"])
	main.queue_free()
	Fixture.restore_profile()


func test_measure_screen_preserves_typed_input_and_switches_to_standard_size() -> void:
	var Fixture := preload("res://test/support/screen_fixture.gd")
	Fixture.prepare_profile()
	Profile.set_units_override("cm")
	Profile.use_exact_measurements = true
	Profile.measurements = {"chest": 980.0}
	var main := Fixture.make_main(self)
	main.session = Fixture.session()
	# Non-draft measuring hides the standard-size button.
	main.go("measure", {"keys": ["chest", "waist"], "then": "back"}, true)
	await get_tree().process_frame
	assert_null(main.find_child("StandardSizeButton", true, false))
	# Draft measuring preserves typed draft text across Previous and reload.
	main.go("result", {}, true)
	var screen = main.go("measure", {"keys": ["chest", "waist"], "then": "draft"})
	await get_tree().process_frame
	assert_not_null(main.find_child("StandardSizeButton", true, false))
	(main.find_child("NextButton", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	assert_eq(screen.current_key(), "waist")
	var edit := main.find_child("ValueInput", true, false) as LineEdit
	edit.text = "79.5"
	edit.text_changed.emit("79.5")
	(main.find_child("PreviousButton", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	assert_eq(screen.current_key(), "chest")
	(main.find_child("NextButton", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	assert_eq((main.find_child("ValueInput", true, false) as LineEdit).text, "79.5")
	screen.reload()
	await get_tree().process_frame
	assert_eq((main.find_child("ValueInput", true, false) as LineEdit).text, "79.5")
	# Use a standard size instead logs abandon reason and keeps saved measurements & toggle.
	NativeBridge.events.clear()
	(main.find_child("StandardSizeButton", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	assert_eq(main.current().name, "result")
	assert_not_null(main.find_child("SizeCard", true, false))
	assert_true(Profile.use_exact_measurements)
	assert_eq(Profile.measurements, {"chest": 980.0})
	var saw_standard_abandon := false
	for event in NativeBridge.events:
		if str(event.get("name", "")) == "measure_abandoned":
			assert_eq(str(event.params.get("reason", "")), "standard_size")
			assert_eq(str(event.params.get("design", "")), "aaron")
			saw_standard_abandon = true
	assert_true(saw_standard_abandon)
	# Drafting with temporary standard size must not overwrite Profile.measurements.
	Profile.set_size_preset("men", "L")
	main.session.erase("draft")
	main.api.transport.queue_result({"design": "aaron", "paper": "a4", "svg": "", "labels": {"pieces": []}, "yardage": []})
	(main.find_child("ContinueButton", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(main.current().name, "draft")
	assert_eq(Profile.measurements, {"chest": 980.0})
	assert_almost_eq(float(main.api.transport.last_data().measurements.chest), 109.0, 0.01)
	main.queue_free()
	Fixture.restore_profile()
