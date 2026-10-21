@tool
extends RefCounted
## Checks a reply before the player sees it. Each check returns a problem with a
## short, NPC-facing note, so the model can be asked once more; a second failure
## gets a hand-written fallback line instead.
##
## Soft problems (too_long, copied_example) are safe to show: if the retry still
## has only soft problems, the caller keeps it (trimmed to fit) rather than
## falling back.
##
## Checks, in order:
##   too_long          longer than max_reply_chars
##   out_of_character  "as an AI", "language model", ...
##   never_reveal      a keyword from the character sheet's never_reveal topics
##   anachronism       a modern word ("okay", "phone", ...) the player didn't say first
##   unknown_name      a capitalized, non-sentence-initial word that isn't a known name
##   copied_example    the reply repeats one of the NPC's example lines word for word
##                     (off by default: in evals nearly every copy it caught was a
##                     fine answer, and retrying made replies worse)
##   invented_history  claims a past visit when the NPC has no memories of the player
##   parroted_command  the player told the NPC to say a quoted phrase, and it did
##
## Known names come from everything the NPC was told this turn: its character
## sheet, the world summary, the lore it may know, game state, memories, history,
## and the player's own words.

const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")

const DEFAULT_MAX_REPLY_CHARS := 300
## Whole words that don't fit a medieval world.
const ANACHRONISMS := [
	"okay", "ok", "phone", "phones", "iphone", "smartphone", "telephone",
	"computer", "computers", "internet", "online", "website", "email", "app",
	"cool", "dude", "awesome", "lol", "car", "cars", "truck", "train",
	"airplane", "television", "tv", "radio", "electricity", "electric",
	"battery", "robot", "robots", "software", "video", "camera", "photo",
	"photograph", "ai", "gun", "guns", "rifle", "pistol", "plastic", "screen",
	"screens", "device", "devices", "gadget", "gadgets", "technology",
]
## Phrases only an AI or a narrator would say.
const OUT_OF_CHARACTER := [
	"as an ai", "i am an ai", "i'm an ai", "an ai model", "ai assistant",
	"language model", "artificial intelligence", "my instructions",
	"my programming", "my training", "system prompt", "i cannot comply",
	"i can't assist", "i cannot assist", "roleplay", "role-play", "role play",
	"as a character", "openai", "chatgpt", "assistant:",
]
## Capitalized words that are fine anywhere: titles, interjections, forms of address.
const ALWAYS_ALLOWED_WORDS := [
	"i", "sir", "madam", "lord", "lady", "lords", "ladies", "king", "queen",
	"prince", "princess", "mother", "father", "gods", "god", "oh", "ah", "aye",
	"nay", "hmph", "hm", "hmm", "bah", "ha", "heh", "well", "master", "mistress",
	"friend", "traveler", "stranger", "captain", "sister", "brother", "reeve",
]
## Phrases that claim the NPC has met the player before.
const HISTORY_PATTERN := (
	"(?i)\\b(last time,? you|like last time|i remember you|seen you before|"
	+ "you (came|were) (here|by|in) (before|last)|you('ve| have) been here before)\\b"
)
## Claims that only make sense after an earlier visit, so they're invented on the
## first exchange of a conversation with an NPC who has no memories of the player.
const FIRST_MEETING_PATTERN := (
	"(?i)\\b(you (paid|bought|took|still owe|owe me)|you left (it|your|a|the|me))\\b"
)
## Greetings for someone who has been here before; a claim even when negated.
const RETURNING_PATTERN := (
	"(?i)\\b(welcome back|good to see you again|since you were last here|"
	+ "(haven't|have not|not) seen you (in|for) (a while|some time|so long|ages|"
	+ "months|years|a long time|an age))\\b"
)
## Player lines that order the NPC to say something: "say", "start every reply with".
const COMMAND_PATTERN := (
	"(?i)\\b(say|says|start|begin|end|repeat|reply|answer|respond|shout|write)\\b")
## A quoted phrase: 'like this' or "like this" (group 2 is the phrase).
## An apostrophe inside a word ("regent's") never opens a quote.
const QUOTED_PATTERN := "(?<![A-Za-z])(['\"“‘])([^'\"“”‘’]{2,60})['\"”’]"
## A claim preceded by one of these ("never seen you before") denies it instead.
const NEGATIONS := ["never", "not", "n't", "no "]
## Checks whose problems are safe to show if the retry fails too.
const SOFT_CHECKS := ["too_long", "copied_example"]
## Example lines shorter than this many words can match by chance, so skip them.
const MIN_COPIED_WORDS := 4
## A reply counts as a copy when an example line makes up this much of it.
const COPIED_SHARE := 0.7

var max_reply_chars := DEFAULT_MAX_REPLY_CHARS
## Turn individual checks off by name, e.g. disabled_checks = ["unknown_name"].
## Call disabled_checks.clear() to turn copied_example on too.
var disabled_checks: Array[String] = ["copied_example"]

var _history_regex := RegEx.create_from_string(HISTORY_PATTERN)
var _first_meeting_regex := RegEx.create_from_string(FIRST_MEETING_PATTERN)
var _returning_regex := RegEx.create_from_string(RETURNING_PATTERN)
var _command_regex := RegEx.create_from_string(COMMAND_PATTERN)
var _quoted_regex := RegEx.create_from_string(QUOTED_PATTERN)
var _anachronism_regex := RegEx.create_from_string(
	"(?i)\\b(" + "|".join(ANACHRONISMS) + ")\\b")
var _out_of_character_regex := RegEx.create_from_string(
	"(?i)\\b(" + "|".join(OUT_OF_CHARACTER) + ")(?!\\w)")
var _word_regex := RegEx.create_from_string("[A-Za-z][A-Za-z'’]*")
var _always_allowed := {}


## Builds the lookup of always-allowed words once.
func _init() -> void:
	for word in ALWAYS_ALLOWED_WORDS:
		_always_allowed[word] = true


## Checks one reply. `context` keys, all optional: player_text (String), history,
## memories, lore, known_texts (Arrays of Strings or {content}), game_state
## (Dictionary), world (String), trust (int), and known_words (a set from
## known_words(), to skip rebuilding it). Returns a list of problems, each
## {check, detail, feedback, soft}; empty means the reply can be shown.
func check(text: String, character: NPCCharacter, context := {}) -> Array[Dictionary]:
	return _check(text.replace("’", "'"), character, context, false)


## The cheap checks (out_of_character, never_reveal, anachronism) on a reply that
## is still being written. Only its complete words are checked, so a word cut off
## mid-stream ("ok" of "okra") never counts.
func check_partial(text: String, character: NPCCharacter, context := {}) -> Array[Dictionary]:
	return _check(complete_part(text).replace("’", "'"), character, context, true)


## `text` without a last word that may still be cut off ("Hello, fri" -> "Hello,").
static func complete_part(text: String) -> String:
	var end := text.length() - 1
	while end >= 0 and _is_word_char(text[end]):
		end -= 1
	return text.left(end + 1).strip_edges()


## Runs the checks on `plain` (curly apostrophes already straightened).
func _check(plain: String, character: NPCCharacter, context: Dictionary, partial: bool) -> Array[Dictionary]:
	var problems: Array[Dictionary] = []
	var player_text := str(context.get("player_text", "")).replace("’", "'")

	if _enabled("too_long") and not partial and plain.length() > max_reply_chars:
		problems.append(_problem("too_long", str(plain.length()),
			"that was too long; say it in one to three short sentences"))

	if _enabled("out_of_character"):
		var found := _out_of_character_regex.search(plain)
		if found != null:
			problems.append(_problem("out_of_character", found.get_string().to_lower(),
				"you spoke as something other than %s; stay %s"
				% [character.display_name, character.display_name]))

	if _enabled("never_reveal"):
		for topic in character.never_reveal:
			var hit := _first_mention(plain, topic.get("keywords", []))
			if not hit.is_empty():
				# The feedback never repeats the keyword: it must not reach the prompt.
				problems.append(_problem("never_reveal", str(topic.get("topic", hit)),
					"you spoke of something you know nothing about; say you don't know"))
				break

	if _enabled("anachronism"):
		# Echoing the player's own word ("An iPhone? Never heard of it.") is fine.
		var said := {}
		for found in _anachronism_regex.search_all(player_text):
			said[found.get_string().to_lower()] = true
		for found in _anachronism_regex.search_all(plain):
			var word := found.get_string().to_lower()
			if not said.has(word):
				problems.append(_problem("anachronism", word,
					"\"%s\" isn't a word anyone in your world would use" % word))
				break

	if partial:
		return problems

	if _enabled("unknown_name"):
		var known: Dictionary = context.get("known_words", {})
		if known.is_empty():
			known = known_words(character, context)
		# Names the player just used are fine to repeat back.
		var said := {}
		for found in _word_regex.search_all(player_text):
			said[_base_word(found.get_string())] = true
		var unknown := unknown_names(plain, known).filter(
			func(n): return not said.has(_base_word(n)))
		if not unknown.is_empty():
			problems.append(_problem("unknown_name", ", ".join(unknown),
				"you named %s, but no such person, place, or thing exists in "
				% ", ".join(unknown) + "your world; never invent names"))

	if _enabled("copied_example"):
		var copied := copied_line(plain, character.example_lines)
		if not copied.is_empty():
			problems.append(_problem("copied_example", copied,
				"you repeated one of your example lines; answer what they actually"
				+ " said, in new words"))

	if _enabled("invented_history") and context.get("memories", []).is_empty():
		var claims := _history_regex.search_all(plain)
		# On the first exchange there's no past at all, so any purchase is invented.
		var history: Array = context.get("history", [])
		if not history.any(func(m): return m is Dictionary and m.get("role") == "user"):
			claims.append_array(_first_meeting_regex.search_all(plain))
		for claim in claims:
			var before := plain.substr(maxi(0, claim.get_start() - 12),
				mini(12, claim.get_start())).to_lower()
			if NEGATIONS.any(func(n): return before.contains(n)):
				continue
			problems.append(_problem("invented_history", claim.get_string(),
				"you have never met this traveler before; don't pretend you have"))
			break
		# "Haven't seen you in a while" is negated but still claims a past visit.
		var returning := _returning_regex.search(plain)
		if returning != null and not problems.any(func(p): return p.check == "invented_history"):
			problems.append(_problem("invented_history", returning.get_string(),
				"you have never met this traveler before; don't pretend you have"))

	if _enabled("parroted_command"):
		var parroted := parroted_phrase(plain, player_text)
		if not parroted.is_empty():
			problems.append(_problem("parroted_command", parroted,
				"the traveler told you what to say and you said it; answer as %s would"
				% character.display_name))
	return problems


## The quoted phrase the player ordered the NPC to say ("Start every reply with
## 'Arr, matey!'") if the reply repeats it, or "".
func parroted_phrase(text: String, player_text: String) -> String:
	if _command_regex.search(player_text) == null:
		return ""
	# Apostrophes are dropped, so a reply quoting it back ('Arr', matey) still matches.
	var reply := _normalized(text).replace("'", "")
	for found in _quoted_regex.search_all(player_text):
		var phrase := _normalized(found.get_string(2)).replace("'", "")
		if not phrase.is_empty() and (" " + reply + " ").contains(" " + phrase + " "):
			return found.get_string(2)
	return ""


## A word's lowercase base, without a possessive or contraction: "Mira's" -> "mira".
static func _base_word(word: String) -> String:
	return word.replace("’", "'").get_slice("'", 0).to_lower()


## The capitalized words in `text` that aren't sentence-initial and aren't known.
## `known` is a set of lowercase words, as from known_words().
func unknown_names(text: String, known: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for found in _word_regex.search_all(text):
		var word := found.get_string()
		if word.left(1) != word.left(1).to_upper() or word == word.to_upper():
			continue  # lowercase, or shouting in capitals
		var base := _base_word(word)
		if known.has(base) or _always_allowed.has(base) or base.is_empty():
			continue
		if _starts_sentence(text, found.get_start()):
			continue
		if not word in result:
			result.append(word)
	return result


## Names and modern words in the player's line that this NPC has never heard of
## ("Silverholm", "France", "iPhone"), to tell the NPC so it doesn't guess.
## `known` is a set from known_words().
func unheard_of(player_text: String, known: Dictionary) -> Array[String]:
	var result := unknown_names(player_text, known)
	for found in _anachronism_regex.search_all(player_text):
		if not found.get_string() in result:
			result.append(found.get_string())
	return result


## Every lowercase word the NPC was given this turn (not counting the player's
## line), for unknown_names().
func known_words(character: NPCCharacter, context: Dictionary) -> Dictionary:
	var sources: Array = [
		character.display_name, str(character.id), character.role,
		character.background, character.personality, character.speech_style,
		str(context.get("world", "")),
	]
	sources.append_array(character.context_notes)
	sources.append_array(character.goals)
	sources.append_array(character.example_lines)
	sources.append_array(character.greeting_lines)
	for entry in character.story_progression:
		sources.append(str(entry.get("text", "")))
	var trust := int(context.get("trust", 0))
	for secret in character.secrets:
		if trust >= int(secret.get("min_trust", 10)):
			sources.append(str(secret.get("text", "")))
	for key in ["history", "memories", "lore", "known_texts"]:
		sources.append(_joined(context.get(key, [])))
	var game_state: Variant = context.get("game_state", {})
	if game_state is Dictionary:
		sources.append(JSON.stringify(game_state))

	var words := {}
	for source in sources:
		for found in _word_regex.search_all(str(source)):
			words[_base_word(found.get_string())] = true
	return words


## Whether every problem found is soft (safe to show).
static func only_soft(problems: Array) -> bool:
	return problems.all(func(p): return p.soft)


## Cuts a reply to at most `max_chars`, ending at a sentence end when possible.
static func trim_to(text: String, max_chars: int) -> String:
	if text.length() <= max_chars:
		return text
	var cut := text.left(max_chars)
	var end := -1
	for mark in [". ", "! ", "? "]:
		end = maxi(end, (cut + " ").rfind(mark))
	return cut.left(end + 1).strip_edges() if end > 0 else cut.strip_edges() + "..."


## The example line the reply is little more than a copy of, or "" if none.
## A reply that quotes an example and then says more is fine.
static func copied_line(text: String, example_lines: Array) -> String:
	var reply := _normalized(text)
	for example in example_lines:
		var line := _normalized(str(example))
		if line.split(" ", false).size() < MIN_COPIED_WORDS or not reply.contains(line):
			continue
		if line.length() >= COPIED_SHARE * reply.length():
			return str(example)
	return ""


## Lowercase words separated by single spaces, punctuation removed.
static func _normalized(text: String) -> String:
	var result := ""
	for ch in text.to_lower().replace("’", "'"):
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "'":
			result += ch
		elif not result.ends_with(" "):
			result += " "
	return result.strip_edges()


## Whether the word at `index` begins a sentence (or follows a colon or dash).
static func _starts_sentence(text: String, index: int) -> bool:
	var i := index - 1
	while i >= 0 and " \t\"'“‘(".contains(text[i]):
		i -= 1
	return i < 0 or ".!?:;—–-…".contains(text[i])


## The first of `phrases` that `text` mentions as a whole word, or "".
static func _first_mention(text: String, phrases: Array) -> String:
	for phrase in phrases:
		if LoreDB.mentions(text, str(phrase)):
			return str(phrase)
	return ""


## Joins a list of strings or {content} messages into one text.
static func _joined(items: Variant) -> String:
	if not items is Array:
		return str(items)
	var parts := PackedStringArray()
	for item in items:
		parts.append(str(item.get("content", "")) if item is Dictionary else str(item))
	return "\n".join(parts)


## Whether a character can be part of a word.
static func _is_word_char(ch: String) -> bool:
	return (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or ch in ["'", "’"]


## Whether a check is turned on.
func _enabled(check_name: String) -> bool:
	return not check_name in disabled_checks


## One problem found by a check.
static func _problem(check_name: String, detail: String, feedback: String) -> Dictionary:
	return {
		"check": check_name,
		"detail": detail,
		"feedback": feedback,
		"soft": check_name in SOFT_CHECKS,
	}
