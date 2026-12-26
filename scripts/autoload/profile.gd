extends Node
## The body profile and settings, saved on the device only.
## Measurements are stored in millimetres (degrees for shoulder slope).

signal changed

const DEFAULT_PATH := "user://profile.json"
const UNIT_CHOICES := ["", "cm", "inch"]
const PAPER_CHOICES := ["", "A4", "Letter"]
const LANGUAGE_CHOICES := ["", "en", "de", "fr", "es", "pt_BR", "ja", "it", "nl"]
const SIZE_FITS := ["women", "men"]
const SIZE_LABELS := ["XS", "S", "M", "L", "XL", "2XL"]

var path := DEFAULT_PATH
var measurements: Dictionary = {}
var onboarded := false
var units_override := ""
var paper_override := ""
var language_override := ""
var large_text := false
var use_exact_measurements := false
var size_fit := "women"
var size_label := "M"
var successful_patterns := 0
## Last balance the server confirmed. Only used to point people to the purchase
## screen; the server still decides whether a pattern can be drafted.
var known_credits := 0
var known_unlimited := false
## The person agreed that a garment photo may be sent to Gemini. Withdrawn consent is false.
var photo_consent := false
## Last in-app review ask. At most once for this app version, and not again for 30 days.
var review_version := ""
var review_asked_at := 0
## The one purchase screen after the free pattern. Stays set so it is never shown again.
var purchase_prompt_shown := false
const REVIEW_GAP_SECONDS := 30 * 24 * 60 * 60


func _ready() -> void:
	load_profile()


func load_profile() -> void:
	measurements = {}
	onboarded = false
	units_override = ""
	paper_override = ""
	language_override = ""
	large_text = false
	use_exact_measurements = false
	size_fit = "women"
	size_label = "M"
	successful_patterns = 0
	known_credits = 0
	known_unlimited = false
	photo_consent = false
	review_version = ""
	review_asked_at = 0
	purchase_prompt_shown = false
	var should_persist_defaults := false
	if FileAccess.file_exists(path):
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(path)) == OK and typeof(json.data) == TYPE_DICTIONARY:
			var data: Dictionary = json.data
			should_persist_defaults = (
				not data.has("sizeFit")
				or not data.has("sizeLabel")
				or not (str(data.get("sizeFit", "")) in SIZE_FITS)
				or not (str(data.get("sizeLabel", "")) in SIZE_LABELS)
			)
			_apply(data)
	else:
		should_persist_defaults = path != ""
	_push_overrides()
	if should_persist_defaults:
		_write_file()


func save() -> bool:
	if not _write_file():
		return false
	changed.emit()
	return true


func _write_file() -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Profile could not be saved to %s" % path)
		return false
	file.store_string(JSON.stringify(to_dict(), "\t"))
	file.close()
	return true


func to_dict() -> Dictionary:
	return {
		"version": 1,
		"measurements": measurements.duplicate(),
		"onboarded": onboarded,
		"unitsOverride": units_override,
		"paperOverride": paper_override,
		"languageOverride": language_override,
		"largeText": large_text,
		"useExactMeasurements": use_exact_measurements,
		"sizeFit": size_fit,
		"sizeLabel": size_label,
		"successfulPatterns": successful_patterns,
		"knownCredits": known_credits,
		"knownUnlimited": known_unlimited,
		"photoConsent": photo_consent,
		"reviewVersion": review_version,
		"reviewAskedAt": review_asked_at,
		"purchasePromptShown": purchase_prompt_shown,
	}


func set_measurement(key: String, value_mm: float) -> String:
	var error := DesignCatalog.validate(key, value_mm)
	if error == "":
		measurements[key] = snappedf(value_mm, 0.01)
	return error


func clear_measurements() -> void:
	measurements = {}


func set_units_override(unit: String) -> void:
	units_override = unit if unit in UNIT_CHOICES else ""
	_push_overrides()


func set_paper_override(paper: String) -> void:
	paper_override = paper if paper in PAPER_CHOICES else ""
	_push_overrides()


func set_language(language: String) -> void:
	language_override = language if language in LANGUAGE_CHOICES else ""
	LocaleService.apply_language()


func set_large_text(enabled: bool) -> void:
	large_text = enabled


func set_use_exact_measurements(enabled: bool) -> void:
	use_exact_measurements = enabled


func set_size_preset(fit: String, label: String) -> void:
	size_fit = fit if fit in SIZE_FITS else "women"
	size_label = label if label in SIZE_LABELS else "M"


## At most once for this app version, and not again until 30 days after the last ask.
func may_ask_review() -> bool:
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	if version != "" and review_version == version:
		return false
	if review_asked_at > 0 and int(Time.get_unix_time_from_system()) - review_asked_at < REVIEW_GAP_SECONDS:
		return false
	return true


func note_review_asked() -> void:
	review_version = str(ProjectSettings.get_setting("application/config/version", ""))
	review_asked_at = int(Time.get_unix_time_from_system())
	save()


## Counts a finished pattern. Every pattern after the free first one uses a known credit unless unlimited.
## A fit adjustment does not call this. The first counted pattern logs free_pattern_used.
func note_successful_pattern(design: String = "") -> int:
	successful_patterns += 1
	var spent := false
	if successful_patterns > 1 and not known_unlimited and not Billing.has_unlimited():
		var balance := maxi(Billing.credits, known_credits)
		known_credits = maxi(0, balance - 1)
		Billing.credits = known_credits
		spent = true
	var first_free := successful_patterns == 1
	save()
	if first_free:
		NativeBridge.log_event("free_pattern_used", {"design": design})
	if spent:
		NativeBridge.log_event("credit_pattern_spent", {"patterns_left": patterns_left()})
		Billing.updated.emit()
	return successful_patterns


func accept_photo_consent() -> void:
	photo_consent = true
	save()


func withdraw_photo_consent() -> void:
	photo_consent = false
	save()


func remember_entitlement(credits: int, unlimited: bool) -> void:
	known_credits = maxi(0, credits)
	known_unlimited = unlimited
	save()


## True when the free pattern is used and no credit or unlimited unlock is known.
func needs_patterns() -> bool:
	return successful_patterns >= 1 and not known_unlimited and known_credits <= 0


## The free pattern, plus any credits the store has granted. Unlimited is separate.
func patterns_left() -> int:
	return maxi(0, 1 - successful_patterns) + Billing.pattern_credits()


## Once, after the free pattern, when nothing is left to draft.
func should_prompt_purchase() -> bool:
	return needs_patterns() and not purchase_prompt_shown


func units() -> String:
	return LocaleService.units()


func paper() -> String:
	return LocaleService.paper()


func missing_for(design: String) -> Array:
	return DesignCatalog.missing(design, measurements)


func _apply(source: Dictionary) -> void:
	var stored = source.get("measurements", {})
	if typeof(stored) == TYPE_DICTIONARY:
		for key in stored:
			var value = stored[key]
			if (typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT) and DesignCatalog.validate(key, float(value)) == "":
				measurements[key] = float(value)
	onboarded = bool(source.get("onboarded", false))
	var unit := str(source.get("unitsOverride", ""))
	units_override = unit if unit in UNIT_CHOICES else ""
	var paper_choice := str(source.get("paperOverride", ""))
	paper_override = paper_choice if paper_choice in PAPER_CHOICES else ""
	var language := str(source.get("languageOverride", ""))
	language_override = language if language in LANGUAGE_CHOICES else ""
	large_text = bool(source.get("largeText", false))
	use_exact_measurements = bool(source.get("useExactMeasurements", false))
	var saved_fit := str(source.get("sizeFit", "women"))
	size_fit = saved_fit if saved_fit in SIZE_FITS else "women"
	var saved_label := str(source.get("sizeLabel", "M"))
	size_label = saved_label if saved_label in SIZE_LABELS else "M"
	successful_patterns = maxi(0, int(source.get("successfulPatterns", 0)))
	known_credits = maxi(0, int(source.get("knownCredits", 0)))
	known_unlimited = bool(source.get("knownUnlimited", false))
	photo_consent = bool(source.get("photoConsent", false))
	review_version = str(source.get("reviewVersion", ""))
	review_asked_at = maxi(0, int(source.get("reviewAskedAt", 0)))
	purchase_prompt_shown = bool(source.get("purchasePromptShown", false))


func _push_overrides() -> void:
	LocaleService.units_override = units_override
	LocaleService.paper_override = paper_override
	LocaleService.apply_language()
