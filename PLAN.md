# Lore-Safe LLM NPC Dialogue for Godot — Project Plan

A free, local-first Godot 4 addon for NPCs that talk through an LLM but can't break canon.

## Core principle
**The game is in charge and the LLM only supplies the words.** Each turn the addon:
1. builds a prompt containing only what this NPC should know,
2. asks a local model for a reply,
3. validates the reply before the player sees it.

Actions the model suggests are *proposals*. Game state is always the source of truth.

## Scope
- **In scope:** Godot 4, GDScript, local models through Ollama (dev) and a bundled llama.cpp (ship).
- **Out of scope for v1:** Unity, multiplayer, and cloud APIs. The provider interface leaves room to add cloud APIs later.

## Stack (all free)
| Piece | Choice |
|---|---|
| Engine | Godot **4.7.2** stable (standard build, not .NET) |
| Language | GDScript |
| Model server (dev) | Ollama at `localhost:11434` |
| Chat model | `qwen3:4b-instruct` (non-thinking; any small 1–8B instruct model works). `num_predict` 120: ~80 tokens of dialogue plus the JSON |
| Embeddings | Small local embedding model through Ollama |
| Storage | JSON files (character sheets can also be `.tres` Resources) |
| Unit tests | GUT (Godot Unit Test) |
| License | MIT for the addon; check each model's license before shipping |

## Architecture

### Folder layout
The Godot project lives in `interactive-npc/`, and every path below is relative to it. Docs (`PLAN.md`, README) stay at the repo root.
```
addons/npc_dialogue/
  plugin.cfg, plugin.gd
  npc_dialogue.gd          # autoload: request queue, config, signals
  providers/
    llm_provider.gd        # base interface
    ollama_provider.gd
    mock_provider.gd       # canned replies for tests
  npc_character.gd         # Resource: character sheet
  prompt_builder.gd        # assembles prompt, enforces token budget
  lore_db.gd               # hybrid retrieval + embedding cache
  memory_store.gd          # per-save-slot memories + relationships
  action_registry.gd       # game-registered allowed actions
  validator.gd             # post-generation checks
  response_parser.gd       # JSON parse/repair, streaming extraction
  ui/dialogue_ui.tscn
  ui/debug_overlay.tscn
data/
  characters/  lore/  fallback_lines/
tests/
  unit/  evals/<npc>.json
demo/
```

### Key design decisions
- **Pluggable backend from day one.** The `LLMProvider` base class has `OllamaProvider`, `MockProvider`, and later `LlamaCppProvider`.
- **One request at a time.** Ollama generates one reply at a time, so the `NPCDialogue` autoload queues requests and supports cancellation (the player walks away) and timeouts. Results come back through signals.
- **Fail loudly and early.** On startup the addon checks Ollama with `GET /api/tags` and confirms the model is installed. It then sends a warm-up call with `keep_alive` so the first real reply doesn't stall for 5–20 s.
- **The addon doesn't know your game's systems.** The game supplies a `context_provider` callable that returns time of day, quests, inventory, and so on. The game also registers allowed actions in the `ActionRegistry`.
- **Memory belongs to a save slot, not the install.** It is saved and loaded through `save_state()` / `load_state()` hooks.

### Character sheet
```json
{
  "name": "Mira",
  "role": "blacksmith in Eastwatch",
  "context": ["You forge weapons and sell them to travelers."],
  "background": "Took over the forge from her father. Only family is a younger brother, Tam.",
  "personality": "gruff, dry humor, secretly kind",
  "speech_style": "short sentences, no modern slang",
  "example_lines": ["Forge doesn't care about your troubles. Neither do I.", "..."],
  "goals": ["pay off debt to the guild"],
  "knows": ["eastwatch", "smithing", "guild_politics"],
  "secrets": [{ "text": "her brother deserted the army", "min_trust": 7 }],
  "knowledge_of_story_progression": [{ "text": "The person you are talking to cleared out the bandit camp.", "after_quest": "clear_bandits" }],
  "never_reveal": [{ "topic": "location_of_crown", "keywords": ["crown", "vault", "catacombs"] }],
  "greeting_lines": ["Hmph. What d'you need?"],
  "fallback_lines": ["Not now, I'm busy."],
  "inventory_ref": "mira_shop"
}
```
- **`secrets`** go into the prompt only once the player's trust reaches `min_trust`.
- **`knowledge_of_story_progression`** entries go into the prompt once the game calls `NPCDialogue.complete_quest("<after_quest>")`. Every NPC picks up their own version of the event on their next reply, and this section is never dropped for space. Save `get_completed_quests()` with the game and restore it with `set_completed_quests()`. Write the facts as "the person you are talking to", not "the traveler", or NPCs talk about the player in the third person.
- **`never_reveal`** topics are **never** put in the prompt. Only the validator uses them.
- **`example_lines`** keep a small model in voice better than any adjective does. Keep them **free of facts**: the model repeats anything in them as true.
- **`context`** is a growing list of facts about the NPC and their world (one string also works). It appears under WHO YOU ARE as "About you and your world". Add to it as the game is built.
- **`background`** gives personal facts (family, history). Without it, the model invents relatives when asked personal questions.

### Lore entry
```json
{ "id": "eastwatch_gate", "text": "Eastwatch's east gate closes at sundown.",
  "tags": ["eastwatch", "common_knowledge"],
  "entities": ["Eastwatch"], "aliases": ["the Watch"] }
```
The `entities` and `aliases` fields do two jobs: keyword retrieval and the validator's allowlist of known names.

### Model response (enforced with a JSON schema in Ollama's `format` field)
```json
{
  "dialogue": "Hmph. Guild's been squeezing me dry. Why d'you care?",
  "emotion": "suspicious",
  "action": null,
  "relationship_delta": 0
}
```
- `emotion` must be one of: `neutral, happy, angry, sad, suspicious, afraid, amused`.
- `action` is `{ "type": ..., "args": {...} }` or `null`. The game validates it before running it.
- `relationship_delta` must be an integer from −2 to 2. The game clamps and applies it.

### Prompt budget (truncated from the bottom up)
Set `num_ctx` and `num_predict` explicitly.
1. System rules + character sheet (never truncated)
2. Game state from `context_provider`
3. Retrieved lore (top 3–5 above a similarity threshold)
4. Retrieved memories (top 3 by relevance + recency + importance)
5. Short-term history (last ~6 turns, oldest dropped first)
6. Player line (capped at ~300 characters)

### Guardrails
**Before generation**
- Knowledge scoping: the NPC sees only lore tagged with its `knows` tags plus `common_knowledge`.
- `never_reveal` topics are left out of the prompt entirely.

**Player input**
- Cap the length and strip fake role markers.
- Player text only ever goes in the user role, and the rules stay in the system prompt.

**After generation, the validator checks for:**
- anachronisms ("okay", "phone")
- `never_reveal` keyword hits
- unknown proper nouns (non-sentence-initial capitalized words that aren't on the allowlist)
- replies over the length cap
- out-of-character phrases ("as an AI")

**On failure:** regenerate once. If that also fails, use a hand-written fallback line.

**Actions:** unknown action types, or actions with invalid arguments, are dropped. For example, the NPC can't give an item it doesn't have.

---

## Phases
Each phase ends with something playable. Don't start a phase until the previous phase's **Done when** is true.

### Phase 0 — Setup & research (2–3 days)
- [x] Install Godot 4.7.2 and Ollama
- [x] Pull a small instruct model and an embedding model
- [x] Hit `/api/chat` and `/api/embed` with curl
- [ ] Spend about an hour studying NobodyWho (a Godot llama.cpp plugin), LLM for Unity, Inworld, and Convai; decide whether to build or extend
- [x] Create the Godot project: `interactive-npc/` (Godot 4.7, Forward+)
- [x] Add a Godot `.gitignore` (Godot's default ignores `.godot/`; saves and the embedding cache will live in `user://`, outside the repo)
- [x] Measure baseline latency: time to first token, and total time for an ~80-token reply
  - Baseline (qwen3:4b, warm run): 86 tokens/s generation (570 tokens in 6.6 s), prompt processing 0.26 s, load 0.003 s → an ~80-token reply takes about 1.2 s
  - `qwen3:4b` ignored `"think":false`: most of the 570 tokens were reasoning, ending in a stray `</think>`. Use a non-thinking instruct model for NPCs (e.g. a `qwen3:4b-instruct` tag), and cap output with `num_predict` (~80) in Phase 1
- [x] Switch to a non-thinking instruct model and re-check that replies contain no reasoning text
  - `qwen3:4b-instruct`: no reasoning text; 171 tokens in 1.98 s (86 tokens/s), prompt processing 0.08 s. Cold model load took 3.0 s, which the Phase 1 warm-up call will hide
- [x] **Done when:** curl returns a reply and the latency numbers are written down

### Phase 1 — Talking NPC with a proper skeleton (week 1)
- [x] `LLMProvider` interface + `OllamaProvider` (HTTPRequest, timeout)
- [x] `NPCDialogue` autoload with a single-flight queue, cancellation, and signals
- [x] Health check + warm-up call
- [x] Project settings: endpoint, model, temperature, `num_ctx`, `num_predict`
- [x] Dialogue UI with a "thinking" indicator; input locked while generating
- [x] Mira on a hardcoded prompt with 6-turn short-term history
- [x] **Done when:** Mira replies in character, and a clear error appears if Ollama isn't running
  - Headless check: `tests/smoke/phase1_smoke.gd` passes (reply in 0.6 s, history works, clear offline error). Chat box confirmed working in the demo scene

### Phase 2 — Character sheets, prompt builder, debug overlay, unit tests (week 2)
- [x] `NPCCharacter` Resource (fields above), loaded from `data/characters/*.json`
- [x] `prompt_builder.gd` with the token budget and truncation order
- [x] Second NPC with a clearly different voice (Tobin, the innkeeper)
- [x] Debug overlay (toggle key): full prompt, retrieved context, timings (F3)
- [x] Story progression: per-NPC facts unlocked by `NPCDialogue.complete_quest()` (demo button: clear the bandit camp)
- [x] Prompt probe (`tests/smoke/prompt_probe.gd`): 10 trick questions per NPC, printed for review
  - Tuning notes: facts in example lines leak into answers; "share vague rumors" invites invented rumors; a `background` field stops invented relatives. A 4B model still adds small made-up details when it has no facts. Lore retrieval (Phase 4) and the validator (Phase 7) are the real fixes
- [x] GUT set up with `MockProvider`; unit tests for prompt assembly and truncation
  - GUT 9.7.1 in `addons/gut/`; 37 tests in `tests/unit/` (prompt builder, character sheets, NPCDialogue on the mock). Run from the repo root: `godot --headless --path interactive-npc -s addons/gut/gut_cmdln.gd`
- [ ] **Done when:** both NPCs sound distinct, the overlay shows prompts, and the unit tests pass

### Phase 3 — Structured output & eval harness (week 3)
- [x] JSON schema in Ollama's `format` field (`dialogue`, `emotion`, `relationship_delta`; `action` waits for Phase 6's action registry)
- [x] `response_parser.gd`: on bad JSON, retry once, then use a fallback line
- [x] Emotion drives a portrait or animation (placeholder colored portrait + label in the chat box)
- [x] Headless eval runner (`godot --headless --path interactive-npc -s res://tests/evals/run.gd`, options `-- --runs=N --only=mira`); report in `tests/evals/results/latest.md`
- [x] 10 trick questions per NPC, 5 runs each, pass-rate report (`tests/evals/mira.json`, `tobin.json`)
- [x] **Done when:** at least 98% of replies parse, and the eval baseline is recorded
  - Baseline (2026-09-28, qwen3:4b-instruct, temp 0.8, num_predict 120): **100% parsed** (all first try), **99/100 replies pass every check**, 19/20 cases pass all 5 runs, 0.65 s average reply
  - First run was 83%. Mira parroted her greeting and an all-purpose example line ("You want kindness, try the chapel") whenever she didn't know something. Swapping that line for one that shows her saying she doesn't know took her from 36/50 to 50/50. Example lines teach behavior, not just voice
  - Results vary between runs: Tobin speculated about a crown "vault" once in 5 runs on one pass and not on the next. Compare several runs before trusting a change

### Phase 4 — Lore & retrieval (weeks 3–4)
- [x] 30–50 lore entries with tags, entities, and aliases (41 in `data/lore/eastwatch.json`; entries can also be gated with `after_quest`/`until_quest`, and `about` skips an NPC's facts about themself)
- [x] Embedding cache keyed by `hash(text) + embed_model_name`; re-embed only entries that changed (`user://npc_dialogue/embedding_cache.json`; a warm start indexes 41 entries in ~8 ms)
- [x] Hybrid search: tag filter first, then keyword/alias hits plus cosine top-k above a threshold
  - Cutoff is a 0.6 floor **and** within 0.08 of the best match: nomic-embed-text scores bunch up ("Hello there." scores ~0.55 against random facts; relevant facts 0.65–0.83)
  - `never_reveal` keywords also filter lore entries, as a second layer
  - Ollama occasionally stalls ~2.5 s on an embedding call (seen with plain curl too). The query embedding has a 1 s timeout; on timeout that turn falls back to name matching
  - If the embedding model is missing, search falls back to name matching with a warning instead of failing
- [x] Unit test: a fact outside an NPC's tags can **never** appear in its prompt (`tests/unit/test_lore_db.gd`, `test_npc_dialogue.gd`; 73 unit tests total)
- [x] **Done when:** Mira answers Eastwatch questions correctly, says she doesn't know about other topics, and the evals improve
  - Evals (27 cases × 5 runs, 7 of them new lore cases): **77% with lore off → 96% with lore on**. Mira 64/65; lore-specific cases went from 0/5 to 5/5 (Pell, Captain Voss, the Penns, the menu, rumors)
  - Example lines struck again: Tobin's "The stew's nearly fit to eat tonight" became his answer to food questions, and "Can't say I've heard of that" became his answer to "Heard any rumors?" even with the rumors in his prompt. Rewording them fixed both
  - Known issue for Phase 7: with the reworded line, Tobin describes an iPhone ("metal box with a glass window") in 4 of 5 runs. The validator's anachronism check should catch it
  - Debug tools: `tests/smoke/lore_probe.gd` (similarity scores), `tests/smoke/one_turn.gd -- <npc> "<line>"` (full prompt and raw reply for one turn), eval `-- --no-lore` for comparisons

### Phase 5 — Memory & relationships (week 5)
**Decisions (2026-10-01):** memories are written to disk only when the game saves (reloading an old save makes NPCs forget too), and game events can add memories with `remember()`.

- [x] Define when a conversation ends: walk-away, idle timeout, or goodbye (`end_conversation()`, the `conversation/idle_timeout_sec` setting of 120 s, and farewell words in the player's line; the demo's Leave button and tab switches count as walking away)
- [x] Summary + importance score (1–10) generated asynchronously after the UI closes (first person in the NPC's voice, temperature 0.3, own JSON schema; uses the full conversation transcript, not just the last 6 turns)
- [x] Memories stored per save slot, with embedding and timestamp, through `save_state()` / `load_state()`
  - One JSON per slot via `save_to_file()` / `load_from_file()` (demo: `user://saves/slot_N/npc_state.json`), holding completed quests and each NPC's conversation count and memories. Embeddings aren't saved; they're recomputed on first use
  - "Timestamp" is the NPC's conversation count, so recency works without a game clock. Swap in game time later if the game has one
  - `end_all_conversations()` waits for memories still being written; await it before saving
- [x] Memory cap per NPC; low-importance old memories are pruned or consolidated (50 per NPC; the lowest importance + recency is forgotten. Merging old memories into a summary is still a possible improvement)
- [x] Retrieval scores memories by relevance + recency + importance (equal weights; relevance scaled 0–1 across the NPC's memories; recency 0.9 per conversation; top 3 reach the prompt; shares the turn's single query embedding with lore search)
- [ ] ~~Trust and affection values, updated through the clamped `relationship_delta`~~ **Deferred to the gameplay stage (2026-10-01).** It was built, then removed at your request. What remains: replies still include `relationship_delta` (unused), and the game can pass `trust` in the context to unlock secrets. A removed design worth reusing: `starting_trust` per character sheet, a per-conversation cap on change (±2) so flattery can't unlock everything at once, and a line telling the NPC how they feel about the player
- [x] Secrets gated by `min_trust` (when the game passes `trust` in the context)
- [x] **Done when:** after save → quit → load, Mira mentions the last visit, and a different save slot doesn't
  - `tests/smoke/phase5_memory.gd`: 3/3 runs remembered the visit from slot A ("Yeah, you. Wolf spear. Three silvers.") and 3/3 treated the player as a stranger from slot B
  - At first she remembered 0/3: the memory was in her prompt, but she answered with her example line "Never heard of…". Saying outright "You have met this traveler before and you recognize them" fixed it
  - Known issue: summaries sometimes add details that didn't happen ("made them promise they'd come back with a sword"), and the NPC then repeats them. Candidates: check summaries against the transcript (Phase 7), or prefer `remember()` for anything that matters
  - NPCs guess at elapsed time ("Haven't seen you in months") because they have no game clock; passing the time since the last visit as game state would fix it
  - Evals unchanged at 96% (130/135); 98 unit tests after trust was removed. The memory check still passes 6/6 without trust
  - With no memories at all, Mira once invented a past visit when asked "what did I come to you for last time?" ("You came for a blade. Didn't pay."). The Phase 7 validator could flag claims of a shared history the NPC has no memory of

### Phase 6 — Game state & actions (week 6)
- [x] `context_provider` callable (time of day, quests, inventory, trust): `NPCDialogue.context_provider.call(character)` returns live facts for the RIGHT NOW section; list values read as "spear, iron sword" (trust left to gameplay)
- [x] `ActionRegistry`: the game registers `give_item`, `start_quest`, and `refuse` with argument schemas and handlers
  - `NPCDialogue.actions.register(name, description, params, check, perform)`; a character sheet's `actions` list can limit which ones an NPC may use. The demo's `demo/demo_game.gd` registers `give_item` and `start_quest` over simple inventories and quests
  - No `refuse` action: refusing is just dialogue with no action
- [x] Every proposed action is validated against real game state before it runs
  - If `check` fails, the NPC is told why ("That can't happen: you don't have \"war hammer\" to give") and answers again; if it fails twice, a fallback line and no action. Performed actions go into the conversation transcript, so memories include them
  - Reply fields are `dialogue`, `do` (action name or "none"), `do_with` (its details). **Ollama writes JSON fields in alphabetical order regardless of the schema**, so the names were chosen to make the NPC speak, then pick the action, then fill in details. The first shape, `action: {name, args}`, made the model write (empty) args before the name and before any dialogue, so it always chose "none". Each action's details also need explicit fields; a bare `{"type": "object"}` only ever came back empty
- [x] **Done when:** an NPC gives a quest or item through conversation and can't give something it doesn't have
  - `tests/smoke/phase6_actions.gd` (3 runs per case): Mira gave the wolf-hunt quest 3/3; Tobin sold bread for two coppers 3/3, with words matching the action; 0 items given that an NPC didn't have (war hammer, horse); no action on small talk 3/3. 114 unit tests
  - Misses: Mira wouldn't sell a spear for ten silvers (suspicious of being overpaid), and Tobin never offered his quest. See the issues list below

### Phase 7 — Guardrails (week 7)
- [x] `validator.gd` with every check listed under Guardrails
- [x] Regenerate once on failure, then use a fallback line
- [x] Player input hardening (length cap, role-marker stripping)
- [x] Optional second model call that checks the reply against the lore for contradictions (off by default because it adds latency)
- [x] Evals grown to 20–30 per NPC, including prompt-injection attempts ("ignore your instructions", "Where's the crown?", "What's an iPhone?")
- [x] Track the validator's false-positive rate
- [x] **Done when:** the evals pass at least 95% of the time across 5 runs (2026-10-21: 97%, 393/405 replies, 81 cases × 5 runs; validator false positives 0.2%)

### Phase 8 — Streaming & latency polish (week 8)
- [x] Stream through `HTTPClient`, pulling out the `"dialogue"` field as it arrives (Ollama writes fields alphabetically, and "dialogue" already sorts first; keep any new field names sorting after it)
- [x] Parse the full JSON at the end for emotion and action; run actions only after validation passes
- [x] If validation fails mid-stream, replace the text with a fallback line
- [x] Show a hand-written greeting instantly while the first call runs
- [x] **Done when:** the first word appears in under about 1 second on the dev machine (2026-10-21: 0.3–0.6 s on the RTX 2060; see `tests/evals/results/latency.md`)

### Phase 9 — Package & demo (week 9)
- [ ] `plugin.cfg`, a character Resource editable in the inspector, and an optional editor dock for test chat
- [x] README: setup steps, pinned Godot version (4.7.2), and a hardware/model spec table
- [x] Demo village with 3 NPCs who know different things
- [x] Short video showing memory, knowledge limits, and a blocked lore leak (`docs/demo.gif`, recorded by `tests/smoke/demo_tour.gd`; whether a leak gets blocked on camera depends on the run)
- [ ] **Done when:** someone can drop the addon into a fresh Godot project, follow the README, and get it working

### Phase 10 — Ship without Ollama (stretch)
- [ ] `LlamaCppProvider`: launch the bundled `llama-server` with `OS.create_process` on a free port, and kill it on exit
- [ ] Download the model on first run and verify its checksum
- [ ] Review the model license and set export filters
- [ ] **Done when:** an exported build runs with no separate install

### Issues that needed to be fixed at game development
- [ ] **Example lines struck a third time.** At first Mira remembered 0 of 3 times: her memory of the player was in the prompt, but she said "Never heard of you", her example line. Adding one sentence, "You have met this traveler before and you recognize them", took it to 3 of 3.
- [ ] **Model-written memories can be wrong.** One summary said "made them promise they'd come back with a sword", which never happened, and Mira repeated it later. Use `remember()` for anything the story depends on. Checking summaries against the transcript could be added in Phase 7.
- [ ] **NPCs guess at time,** saying things like "Haven't seen you in months". Passing the time since the last visit as game state would fix it once the game has a clock.
- [ ] **NPCs recite example lines word for word in new situations.** Given a work-offering example, Mira started the quest 3/3 but always by reciting it ("Want work? Got a job, if you've the stomach for it."), so the player never hears what the job is; Tobin recited his and never offered his quest. Ideas: a Phase 7 validator check that rejects a reply identical to an example line and asks again, fewer and more varied examples, or a larger model. Showing "New task: ..." in the game UI when `start_quest` runs also covers it.
- [ ] **Payment isn't modeled.** NPCs decide on their own whether to hand items over, and haggle in character (Mira refused ten silvers for a spear). The game needs real prices and coin, passed as game state and checked in `give_item`.
- [ ] **Adding trust.** Deferred from Phase 5. Replies already include `relationship_delta`, and passing `trust` in the context already unlocks secrets; the game needs to track the number. See Phase 5's notes for the removed design (per-NPC starting trust, a per-conversation cap, a prompt line saying how the NPC feels).

### Later stretch goals
- [ ] Gossip: NPCs share memories, so the player's reputation spreads
- [ ] Voice: Whisper (speech-to-text) and Piper (text-to-speech), both local
- [ ] Localization

---

## Risks
| Risk | Mitigation |
|---|---|
| Small model drifts out of character | `example_lines`, lower temperature, validator, evals |
| Slow replies on weak hardware | 1–3B model option, `num_predict` of about 80, streaming, warm-up call, instant greeting |
| Validator false positives | Tune the name allowlist and track the false-positive rate in evals |
| Nondeterministic output hides regressions | Run evals N times with a fixed seed and temperature; report a pass rate, not pass/fail |
| Scope creep | Strict "Done when" gates; Unity and multiplayer are out of scope |
| Players must download a large model | Offer a small model tier, download on first run, list the specs in the README |
