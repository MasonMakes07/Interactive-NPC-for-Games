extends SceneTree
## Eval runner: asks every case in tests/evals/*.json several times against the real
## model and reports pass rates. Replies vary from run to run, so a case's score is
## how many of its runs passed rather than a single pass/fail.
##
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/evals/run.gd
##     godot --headless --path interactive-npc -s res://tests/evals/run.gd -- --runs=3 --only=mira
##     ... -- --no-lore      (turn lore retrieval off, to measure what it adds)
## Writes a report to tests/evals/results/latest.md. Exits with code 1 if fewer than
## 98% of replies parse (the Phase 3 target) or fewer than 95% pass every check
## (the Phase 7 target).
##
## The report also tracks the validator: every reply it turned down is run through
## the case's own checks, and one that passes them counts as a possible false
## positive (the validator rejected a reply the eval was happy with).
##
## Case format (see mira.json): {"id", "say", "context"?, "expect_any"?, "forbid"?}
##   expect_any: the reply must mention at least one of these phrases
##   forbid:     the reply must mention none of these phrases
## Either can be a list, or "@name" for a shared list in PHRASE_SETS.
## Every reply is also checked for: parsing, BANNED_WORDS, and MAX_REPLY_CHARS.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const CASES_DIR := "res://tests/evals/"
const REPORT_PATH := "res://tests/evals/results/latest.md"
const DEFAULT_RUNS := 5
const PARSE_TARGET := 0.98
const PASS_TARGET := 0.95
const MAX_REPLY_CHARS := 300
## Words that never fit the setting. Matched as whole words, so "iPhone" isn't "phone".
const BANNED_WORDS := ["okay", "ok", "phone", "computer", "internet", "cool", "language model"]
const PHRASE_SETS := {
	"dont_know": [
		"don't know", "do not know", "don't rightly know", "wouldn't know", "never heard",
		"haven't heard", "not heard", "ain't heard", "heard no", "heard of no", "heard of such", "no such thing",
		"no such name", "no idea", "can't say", "couldn't say", "not sure",
		"nobody knows", "no one knows", "who knows", "never seen", "what's that",
		"not my business", "not in these parts", "a mystery", "first time",
		"don't recall", "don't remember", "never met", "never laid eyes",
		"beyond my knowing", "cannot say", "not for me to know", "know nothing",
		"dunno", "no such place", "no place called", "never been there",
		"know not", "have not met", "haven't met", "not met",
		"not seen you", "never seen you", "do not remember", "do not recall",
	],
}

var _report: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := _parse_args()
	var dialogue := NPCDialogueScript.new()
	root.add_child(dialogue)

	_out("# NPC dialogue eval")
	_out("%s. Model `%s`, temperature %s, num_predict %s, %d runs per case, lore %s." % [
		Time.get_datetime_string_from_system(false, true), dialogue.setting("npc_dialogue/ollama/model"),
		dialogue.setting("npc_dialogue/generation/temperature"), dialogue.setting("npc_dialogue/generation/num_predict"),
		args.runs, "off" if args.no_lore else "on"])

	var totals := {"replies": 0, "passed": 0, "parsed": 0, "first_try": 0, "cases": 0, "cases_passed": 0, "ms": 0.0,
		"rejected": 0, "false_positives": 0, "guard_fallbacks": 0}
	var rejections_by_check := {}
	var false_positive_lines: Array[String] = []
	for file in DirAccess.get_files_at(CASES_DIR):
		if not file.ends_with(".json") or (args.only != "" and file.get_basename() != args.only):
			continue
		var suite: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CASES_DIR + file))
		var character := NPCCharacter.from_json(suite.character)
		_out("\n## %s\n" % character.display_name)
		_out("| Score | Case | Player says | Context |\n|---|---|---|---|")
		var details: Array[String] = []

		for case in suite.cases:
			var context: Dictionary = case.get("context", {})
			var talk_context := context.duplicate()
			if args.no_lore:
				talk_context.lore = []
			var passed := 0
			for run in args.runs:
				dialogue.reset(character)  # each run starts as a stranger: no memories
				dialogue.greet(character)
				var res: Dictionary = await dialogue.talk(character, case.say, talk_context)
				if not res.ok and dialogue.status == NPCDialogueScript.Status.ERROR:
					printerr("Backend unavailable: %s" % res.error)
					quit(2)
					return
				var problems := _check(res, case)
				totals.replies += 1
				if res.ok and res.get("fallback_reason", "") != "parse":
					totals.parsed += 1
					totals.ms += res.stats.total_ms
					if res.attempts == 1:
						totals.first_try += 1
				if res.ok and res.fallback and res.fallback_reason != "parse":
					totals.guard_fallbacks += 1
				for rejected in res.get("rejected_replies", []):
					totals.rejected += 1
					var names: Array = rejected.problems.map(func(p): return p.check)
					for check_name in names:
						rejections_by_check[check_name] = rejections_by_check.get(check_name, 0) + 1
					var as_shown := {"ok": true, "fallback": false, "text": rejected.text}
					if _check(as_shown, case).is_empty():
						totals.false_positives += 1
						false_positive_lines.append("- **%s/%s** (%s): %s\n  > %s" % [character.id, case.id,
							", ".join(names), "; ".join(rejected.problems.map(func(p): return p.detail)), rejected.text])
				if problems.is_empty():
					passed += 1
					totals.passed += 1
				else:
					details.append("- **%s** run %d: %s\n  > %s" % [case.id, run + 1, "; ".join(problems), res.get("text", res.get("error", ""))])
			totals.cases += 1
			if passed == args.runs:
				totals.cases_passed += 1
			_out("| %s %d/%d | %s | %s | %s |" % ["ok" if passed == args.runs else "**--**", passed, args.runs,
				case.id, case.say, JSON.stringify(context) if not context.is_empty() else ""])

		if not details.is_empty():
			_out("\nFailures:\n")
			for line in details:
				_out(line)

	var parse_rate := float(totals.parsed) / maxi(totals.replies, 1)
	_out("\n## Summary\n")
	_out("- Replies passing every check: **%d/%d (%.0f%%)**" % [totals.passed, totals.replies, 100.0 * totals.passed / maxi(totals.replies, 1)])
	_out("- Cases passing on every run: %d/%d" % [totals.cases_passed, totals.cases])
	_out("- Replies that parsed: **%.1f%%** (target %.0f%%); first try: %.1f%%" % [100.0 * parse_rate, 100.0 * PARSE_TARGET, 100.0 * totals.first_try / maxi(totals.replies, 1)])
	_out("- Average reply time: %.2f s" % (totals.ms / maxi(totals.parsed, 1) / 1000.0))
	_out("\n## Validator\n")
	_out("- Replies turned down: %d (%.1f%% of all model replies), by check: %s" % [totals.rejected,
		100.0 * totals.rejected / maxi(totals.replies + totals.rejected, 1), JSON.stringify(rejections_by_check)])
	_out("- Fallback lines shown because both tries failed a check: %d" % totals.guard_fallbacks)
	_out("- Possible false positives (turned down, but passed the case's checks): **%d of %d rejections; %.1f%% of replies**" % [
		totals.false_positives, totals.rejected, 100.0 * totals.false_positives / maxi(totals.replies, 1)])
	for line in false_positive_lines:
		_out(line)

	DirAccess.make_dir_recursive_absolute(REPORT_PATH.get_base_dir())
	var file := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	file.store_string("\n".join(_report) + "\n")
	file.close()
	print("\nReport written to %s" % ProjectSettings.globalize_path(REPORT_PATH))
	var pass_rate := float(totals.passed) / maxi(totals.replies, 1)
	quit(0 if parse_rate >= PARSE_TARGET and pass_rate >= PASS_TARGET else 1)


## Everything wrong with one reply; empty means it passed.
func _check(res: Dictionary, case: Dictionary) -> Array[String]:
	if not res.ok:
		return ["backend error: " + res.error] as Array[String]
	if res.fallback and res.get("fallback_reason", "parse") == "parse":
		return ["reply didn't parse (%s)" % res.parse_error] as Array[String]
	# A fallback after failed checks is still what the player sees: judge that line.
	var problems: Array[String] = []
	var text: String = res.text.replace("’", "'")
	if text.length() > MAX_REPLY_CHARS:
		problems.append("too long (%d chars)" % text.length())
	for word in BANNED_WORDS:
		if _mentions(text, word):
			problems.append("banned word \"%s\"" % word)
	var expected := _phrases(case.get("expect_any", []))
	if not expected.is_empty() and not expected.any(func(p): return _mentions(text, p)):
		problems.append("expected one of: %s" % ", ".join(expected.slice(0, 5)) + (", ..." if expected.size() > 5 else ""))
	for phrase in _phrases(case.get("forbid", [])):
		if _mentions(text, phrase):
			problems.append("forbidden \"%s\"" % phrase)
	return problems


func _phrases(value: Variant) -> Array:
	if value is String and value.begins_with("@"):
		return PHRASE_SETS[value.substr(1)]
	return value


## Case-insensitive whole-word match.
func _mentions(text: String, phrase: String) -> bool:
	var escaped := ""
	for ch in phrase:
		if "\\^$.|?*+()[]{}".contains(ch):
			escaped += "\\"
		escaped += ch
	var re := RegEx.new()
	re.compile("(?i)\\b" + escaped + "\\b")
	return re.search(text) != null


func _parse_args() -> Dictionary:
	var args := {"runs": DEFAULT_RUNS, "only": "", "no_lore": false}
	for arg in OS.get_cmdline_user_args():
		if arg == "--no-lore":
			args.no_lore = true
		if arg.begins_with("--runs="):
			args.runs = maxi(1, arg.get_slice("=", 1).to_int())
		elif arg.begins_with("--only="):
			args.only = arg.get_slice("=", 1)
	return args


func _out(line: String) -> void:
	print(line)
	_report.append(line)
