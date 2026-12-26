class_name DesignCatalog
## Reads res://data/designs.json, which functions/scripts/client-catalog.mjs
## generates from the FreeSewing designs the functions draft.

const PATH := "res://data/designs.json"
const PREVIEW_DIR := "res://assets/pattern_previews"
## The six measurements most patterns need, asked first in My Measurements.
const COMMON_MEASUREMENTS := [
	"chest", "waist", "hips", "seat", "hpsToWaistBack", "waistToFloor",
]

## The smaller measurement of each pair must stay below the larger one.
const ORDERED_PAIRS := [
	["waistToHips", "waistToSeat"],
	["waistToSeat", "waistToUpperLeg"],
	["waistToUpperLeg", "waistToKnee"],
	["waistToKnee", "waistToFloor"],
	["crossSeamFront", "crossSeam"],
	["waist", "seat"],
	["wrist", "biceps"],
	["ankle", "knee"],
	["knee", "upperLeg"],
	["underbust", "chest"],
	["hpsToBust", "hpsToWaistBack"],
	["waistToArmpit", "hpsToWaistBack"],
]

## Core measurements, in the order they are asked. A design keeps at most four,
## or five when it requires highBust.
const CORE_ORDER := [
	"chest", "highBust", "waist", "hips", "seat", "hpsToWaistBack",
	"waistToFloor", "waistToKnee", "waistToUpperLeg", "waistToSeat",
]
## Dresses pick their own core: the keys that move the draft most (measured 2026-12-11).
const CORE_OVERRIDES := {
	"sasha": ["chest", "highBust", "waist", "hpsToWaistBack", "waistToKnee"],
	"sophie": ["bustFront", "underbust", "seat", "hpsToWaistBack", "waistToKnee"],
}
const GIRTHS := {"chest": true, "waist": true, "hips": true, "seat": true}
## shoulderToShoulder is listed here on purpose: it follows the chest, not a length.
const CHEST_SCALED := {
	"chest": true, "highBust": true, "underbust": true, "bustSpan": true,
	"bustFront": true, "highBustFront": true, "bustPointToUnderbust": true,
	"biceps": true, "neck": true, "shoulderToShoulder": true, "wrist": true,
}
const HIPS_SCALED := {
	"hips": true, "seat": true, "seatBack": true, "upperLeg": true,
	"knee": true, "ankle": true, "heel": true,
}

static var _data: Dictionary = {}
static var _previews: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var resource: JSON = load(PATH)
		_data = resource.data if resource and typeof(resource.data) == TYPE_DICTIONARY else {}
	return _data


static func design_names() -> Array:
	var names: Array = data().get("designs", {}).keys()
	names.sort()
	return names


static func categories() -> Array:
	return data().get("categories", [])


static func designs_in(category: String) -> Array:
	var names: Array = []
	for name in design_names():
		if design(name).get("category", "") == category:
			names.append(name)
	return names


static func has_design(name: String) -> bool:
	return data().get("designs", {}).has(name)


static func design(name: String) -> Dictionary:
	return data().get("designs", {}).get(name, {})


static func required_measurements(name: String) -> Array:
	return design(name).get("measurements", [])


static func sliders(name: String) -> Array:
	return design(name).get("sliders", [])


static func preview_path(name: String) -> String:
	if name == "" or not has_design(name):
		return ""
	return "%s/%s.webp" % [PREVIEW_DIR, name]


static func preview_texture(name: String) -> Texture2D:
	if name == "" or not has_design(name):
		return null
	if _previews.has(name):
		return _previews[name] as Texture2D
	var path := preview_path(name)
	if not ResourceLoader.exists(path):
		return null
	var texture := ResourceLoader.load(path) as Texture2D
	if texture != null:
		_previews[name] = texture
	return texture


static func measurement_keys() -> Array:
	var keys: Array = data().get("measurements", {}).keys()
	keys.sort()
	return keys


static func common_measurement_keys() -> Array:
	return COMMON_MEASUREMENTS.filter(func(key: String) -> bool: return data().get("measurements", {}).has(key))


static func ordered_measurement_keys() -> Array:
	var ordered := common_measurement_keys()
	for key in measurement_keys():
		if not key in ordered:
			ordered.append(key)
	return ordered


static func measurement(key: String) -> Dictionary:
	return data().get("measurements", {}).get(key, {})


static func kind(key: String) -> String:
	return measurement(key).get("kind", "length")


static func display_name(name: String) -> String:
	return TranslationServer.translate("design_" + name)


static func measurement_name(key: String) -> String:
	return TranslationServer.translate("meas_" + key)


## Returns "" when the value is acceptable, otherwise an error string key.
static func validate(key: String, value_mm: float) -> String:
	var spec := measurement(key)
	if spec.is_empty():
		return "err_unknown_measurement"
	if is_nan(value_mm) or is_inf(value_mm):
		return "err_not_number"
	if value_mm < float(spec.min):
		return "err_too_small"
	if value_mm > float(spec.max):
		return "err_too_large"
	return ""


## Checks every value and the ordered pairs. Returns {key: error string key}.
static func validate_all(values_mm: Dictionary) -> Dictionary:
	var errors := {}
	for key in values_mm:
		var error := validate(key, float(values_mm[key]))
		if error != "":
			errors[key] = error
	for pair in ORDERED_PAIRS:
		var small: String = pair[0]
		var large: String = pair[1]
		if errors.has(small) or errors.has(large):
			continue
		if values_mm.has(small) and values_mm.has(large):
			if float(values_mm[small]) >= float(values_mm[large]):
				errors[small] = "err_order"
	return errors


static func missing(name: String, values_mm: Dictionary) -> Array:
	var keys: Array = []
	for key in required_measurements(name):
		if not values_mm.has(key) or validate(key, float(values_mm[key])) != "":
			keys.append(key)
	return keys


## Measurements the person is asked for. Designs with 5 or fewer required keys
## keep every key, in catalog order. Dresses use CORE_OVERRIDES. Other larger
## designs keep the first 4 of CORE_ORDER, or the first 5 when the design
## requires highBust.
static func core_keys(name: String) -> Array:
	var required := required_measurements(name)
	if required.size() <= 5:
		return required.duplicate()
	if CORE_OVERRIDES.has(name):
		return CORE_OVERRIDES[name].duplicate()
	var cap := 5 if "highBust" in required else 4
	var keys: Array = []
	for key in CORE_ORDER:
		if key in required:
			keys.append(key)
		if keys.size() == cap:
			break
	return keys


## Every required measurement. Saved values win. The rest are typical sizes
## scaled from the core, clamped, and put back to typical if a derived value
## breaks an ordered pair. Nothing here is written to the profile.
static func estimate(name: String, saved_mm: Dictionary) -> Dictionary:
	var values := {}
	var derived := {}
	for key in required_measurements(name):
		var measurement_key := str(key)
		if _usable(saved_mm, measurement_key):
			values[measurement_key] = float(saved_mm[measurement_key])
		else:
			values[measurement_key] = _clamp(measurement_key, _typical(measurement_key) * _ratio_for(name, measurement_key, saved_mm))
			derived[measurement_key] = true
	if not derived.is_empty():
		_restore_typical(values, derived)
		_nudge_derived(values, derived)
	return values


static func _usable(saved_mm: Dictionary, key: String) -> bool:
	if not saved_mm.has(key):
		return false
	var value = saved_mm[key]
	if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
		return false
	return validate(key, float(value)) == ""


static func _typical(key: String) -> float:
	return float(measurement(key).get("typical", 0))


static func _clamp(key: String, value: float) -> float:
	var spec := measurement(key)
	return snappedf(clampf(value, float(spec.min), float(spec.max)), 0.01)


static func _ratio_of(saved_mm: Dictionary, key: String) -> float:
	var typical := _typical(key)
	if typical == 0.0:
		return 1.0
	return float(saved_mm[key]) / typical


## First saved core length, or 1 when the person has not entered one.
static func _vertical_ratio(name: String, saved_mm: Dictionary) -> float:
	for key in core_keys(name):
		var measurement_key := str(key)
		if _is_vertical(measurement_key) and _usable(saved_mm, measurement_key):
			return _ratio_of(saved_mm, measurement_key)
	return 1.0


static func _core_girth_mean(name: String, saved_mm: Dictionary) -> float:
	var total := 0.0
	var count := 0
	for key in core_keys(name):
		var measurement_key := str(key)
		if GIRTHS.has(measurement_key) and _usable(saved_mm, measurement_key):
			total += _ratio_of(saved_mm, measurement_key)
			count += 1
	if count == 0:
		return 1.0
	return total / float(count)


static func _chest_ratio(name: String, saved_mm: Dictionary) -> float:
	for key in ["chest", "underbust", "bustFront", "highBust"]:
		if _usable(saved_mm, key):
			return _ratio_of(saved_mm, key)
	return _core_girth_mean(name, saved_mm)


static func _hips_ratio(saved_mm: Dictionary) -> float:
	if _usable(saved_mm, "hips"):
		return _ratio_of(saved_mm, "hips")
	if _usable(saved_mm, "seat"):
		return _ratio_of(saved_mm, "seat")
	return 1.0


static func _waist_ratio(saved_mm: Dictionary) -> float:
	if _usable(saved_mm, "waist"):
		return _ratio_of(saved_mm, "waist")
	return 1.0


static func _ratio_for(name: String, key: String, saved_mm: Dictionary) -> float:
	if key == "head" or key == "shoulderSlope":
		return 1.0
	if CHEST_SCALED.has(key):
		return _chest_ratio(name, saved_mm)
	if HIPS_SCALED.has(key):
		return _hips_ratio(saved_mm)
	if key == "waist" or key == "waistBack":
		return _waist_ratio(saved_mm)
	if _is_vertical(key):
		return _vertical_ratio(name, saved_mm)
	return 1.0


static func _is_vertical(key: String) -> bool:
	return key.begins_with("waistTo") or key.begins_with("hpsTo") or key.begins_with("shoulderTo") or key == "crossSeam" or key == "crossSeamFront"


## A derived value that breaks an ordered pair goes back to its typical size.
static func _restore_typical(values: Dictionary, derived: Dictionary) -> void:
	for _pass in 4:
		var changed := false
		for pair in ORDERED_PAIRS:
			var small := str(pair[0])
			var large := str(pair[1])
			if not values.has(small) or not values.has(large):
				continue
			if float(values[small]) < float(values[large]):
				continue
			if derived.has(small) and not is_equal_approx(float(values[small]), _typical(small)):
				values[small] = _typical(small)
				changed = true
			if derived.has(large) and not is_equal_approx(float(values[large]), _typical(large)):
				values[large] = _typical(large)
				changed = true
		if not changed:
			return


## Typical sizes can still lose to an extreme saved neighbour. Move only the derived side.
static func _nudge_derived(values: Dictionary, derived: Dictionary) -> void:
	for _pass in 8:
		var changed := false
		for pair in ORDERED_PAIRS:
			var small := str(pair[0])
			var large := str(pair[1])
			if not values.has(small) or not values.has(large):
				continue
			if float(values[small]) < float(values[large]):
				continue
			if derived.has(large):
				var bumped := _clamp(large, float(values[small]) + 1.0)
				if bumped > float(values[small]) and not is_equal_approx(bumped, float(values[large])):
					values[large] = bumped
					changed = true
					continue
			if derived.has(small):
				var dropped := _clamp(small, float(values[large]) - 1.0)
				if dropped < float(values[large]) and not is_equal_approx(dropped, float(values[small])):
					values[small] = dropped
					changed = true
		if not changed:
			return
