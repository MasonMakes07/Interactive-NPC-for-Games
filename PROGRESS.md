# What got done

Status of the project and how to pick it up on another machine. The full plan and checklist live in [PLAN.md](PLAN.md); this file is the short version.

*Last updated: 2026-10-21: speed work, demo GIF, README results, and docs/ARCHITECTURE.md.*

## Where things stand

| Phase | Status |
|---|---|
| 0 — Setup & research | Done (the optional NobodyWho/Inworld research was skipped) |
| 1 — Talking NPC | Done |
| 2 — Character sheets, prompt builder, debug overlay, unit tests | Done, apart from one box: confirm in the demo that F3 shows the prompt, then tick it in PLAN.md |
| 3 — Structured output & evals | Done. Baseline: 100% of replies parse, 99/100 pass every eval check, 0.65 s per reply |
| 4 — Lore & retrieval | Done. Evals: 77% with lore off → 96% with lore on (27 cases × 5 runs) |
| 5 — Memory & relationships | Done, except trust, which is deferred to the gameplay stage. After save → quit → load, Mira remembers the visit (3/3), and an empty slot doesn't (3/3). Evals still 96% |
| 6 — Game state & actions | Done. Mira gives her quest 3/3, Tobin sells bread 3/3, 0 items given that an NPC didn't have. Evals 95% |
| 7 — Guardrails | Done. Evals 97% (393/405, 81 cases × 5 runs), validator false positives 0.2% |
| 8 — Streaming & latency | Done. First words in 0.3–0.6 s on the desktop GPU |
| 9 — Package & demo | Mostly done: README with results and hardware table, `docs/demo.gif`, `docs/ARCHITECTURE.md`. Not yet checked: the addon in a fresh Godot project |
| 10 — Ship without Ollama | Built (llama.cpp backend); not re-tested this session (`bin/llama` isn't downloaded here) |

**Latest numbers (2026-10-21, RTX 2060):** first words 0.3–0.6 s, a full reply 1.1–1.5 s, ready to talk 2–4 s with the model files cached. Reports: `interactive-npc/tests/evals/results/latest.md` (evals) and `latency.md` (benchmark). **If replies take 5–20 s, the model is on the CPU:** run `ollama ps`, and close games or apps holding GPU memory (that's what made the first benchmark look 10–30× slower).

## What exists now

Everything lives in the Godot project at `interactive-npc/`.

**The addon** (`addons/npc_dialogue/`)
- `npc_dialogue.gd`: the `NPCDialogue` autoload.
  - Queues one request at a time, keeps the last 6 exchanges per NPC, and checks Ollama and loads the model on startup.
  - Asks for JSON replies, retries once if a reply doesn't parse, then uses a fallback line.
  - Tracks completed quests.
  - Each turn, searches the lore for facts this NPC is allowed to know and adds the best matches to the prompt.
  - When a conversation ends, the model writes a first-person memory of it; the top 3 memories (relevance + recency + importance) go into later prompts.
  - `save_state()` / `load_state()` (and `save_to_file()` / `load_from_file()`) hold completed quests and memories for one save slot.
  - No trust tracking: that's deferred to the gameplay stage. Pass `trust` in the context to unlock secrets.
  - Game state and actions: `context_provider` supplies live facts each turn, and NPCs can take actions the game registers. Every action is checked by the game first; if it can't happen, the NPC is told why and answers again.
- `npc_character.gd`: the `NPCCharacter` character-sheet resource, loaded from `data/characters/*.json`.
- `prompt_builder.gd`: builds each turn's prompt within a token budget. Secrets unlock by trust, story facts by completed quest, and `never_reveal` topics never enter the prompt.
- `response_parser.gd`: parses the `{dialogue, emotion, relationship_delta}` replies.
- `action_registry.gd`: actions the game registers, each with a check and a handler.
- `memory_store.gd`: per-NPC conversation count and memories, with ranking and save data.
- `lore_db.gd`: loads `data/lore/*.json` and keeps knowledge scoped: an NPC only ever sees entries tagged `common_knowledge` or one of its `knows` tags. Results are ranked by embedding similarity plus names the player mentions, and embeddings are cached in `user://npc_dialogue/embedding_cache.json`.
- `providers/`: `ollama_provider.gd` for real use, `mock_provider.gd` for tests.
- `ui/dialogue_ui.gd` (chat box with emotion portrait), `ui/debug_overlay.gd` (F3 shows the full prompt).

**Content** (`data/`)
- `characters/mira.json`: gruff blacksmith.
- `characters/tobin.json`: gossipy innkeeper.
- `world.txt`: shared world summary, added to every NPC's prompt.
- `lore/eastwatch.json`: 41 world facts, each tagged by who would know it. `crown_location` and `regent_ambition` use tags no NPC has, as a scoping test.

**Rough game:** `game/world.tscn`. A top-down town: walk with WASD or the arrow keys, press E next to Mira (outside her forge) or Tobin (outside the inn) to chat, Esc or Leave to walk away. The model loads in the background: a 1.5 s title card, then you can walk (and even start talking) while the top bar shows loading progress. The title card stays, with Retry, only if Ollama isn't running. Uses the same items and quests as the demo; F3 shows the prompt. Mira, Tobin, and Sister Ilse (outside the chapel). Everything is drawn in code, no image files: `game/town.gd` (ground, paths, square, props, wall), `game/building.gd`, `game/tree.gd`, `game/figure.gd` (people), `game/ui_theme.gd` (the dark-wood UI look); `game/world.gd` puts it together. `tests/smoke/screenshots.gd` renders screenshots (run without `--headless`).

**Demo:** `demo/main.tscn` (the main scene) has tabs for Mira and Tobin, a Leave button (or switch tabs) to end a conversation so the NPC forms a memory, Save/Load with three slots, items and tasks NPCs can hand out (`demo/demo_game.gd`, with what you carry shown at the top), and a button that completes the `clear_bandits` story event.

**Tests**
- `tests/unit/`: 190 GUT unit tests on the mock backend; no Ollama needed.
- `tests/evals/`: trick questions run against the real model, with pass rates.
- `tests/smoke/`: a quick live check, `prompt_probe.gd` for reading replies by eye, `lore_probe.gd` for lore similarity scores, `one_turn.gd` for the full prompt and raw reply of a single turn (`--load=<save>` to start from saved state, `--demo-game` for the demo's items and actions), `phase5_memory.gd` for the save/quit/load memory check, and `phase6_actions.gd` for the action check.

**Game-facing API**
```gdscript
var mira := NPCCharacter.from_json("res://data/characters/mira.json")
NPCDialogue.greet(mira)                                   # hand-written opening line
var res = await NPCDialogue.talk(mira, "Hello", {"trust": 3})
# res.text, res.emotion, res.relationship_delta, res.fallback
NPCDialogue.complete_quest("clear_bandits")               # every NPC learns their version
NPCDialogue.end_conversation(mira)                        # walked away: Mira forms a memory
NPCDialogue.remember(mira, "They paid double for the sword.", 8)   # a game event she'll remember
await NPCDialogue.end_all_conversations()                # before saving
NPCDialogue.save_to_file("user://saves/slot_1/npc_state.json")  # load_from_file() to restore
NPCDialogue.context_provider = func(npc): return {"items_you_have": ["spear"]}   # live game state
NPCDialogue.actions.register("give_item", "Hand the traveler an item you have.", {"item": "its name"},
    func(npc, args): return "" if has(npc, args.item) else "you don't have that",   # check
    func(npc, args): give(npc, args.item))                                            # perform
# res.action is the {name, args} the NPC took (already performed), or null
```

## Setting up the laptop

1. **Get the code:** `git clone https://github.com/MasonMakes07/Interactive-NPC-for-Games.git`, or `git pull` if it's already cloned. Push from this machine first (see "Before you leave this machine").
2. **Install Godot 4.7.2**, the **standard** build, not .NET, from godotengine.org or Steam. Other 4.7.x versions should work, but 4.7.2 is what everything was tested on.
3. **Install Ollama** from ollama.com, then in a terminal:
   ```
   ollama pull qwen3:4b-instruct
   ollama pull nomic-embed-text
   ```
   - Use the **`-instruct`** tag. Plain `qwen3:4b` is a thinking model that ignores `"think": false` and puts its reasoning in the reply.
   - `nomic-embed-text` powers lore search. Without it, the game still runs, but lore only matches names.
4. **Open the project:** in Godot's Project Manager, click **Import**, choose `interactive-npc/project.godot`, then press **F5**. The first launch embeds the lore, which takes about 15 s; after that it's cached.
5. **Check it works** (see below). If the laptop is slower, replies will take longer. The baseline of 0.65 s came from the desktop GPU (about 86 tokens/s).

## Commands

Run these from the repo root. Replace `godot` with the path to your Godot executable. On the desktop it's `E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`.

| What | Command | Needs Ollama |
|---|---|---|
| Unit tests (190, about 9 s) | `godot --headless --path interactive-npc -s addons/gut/gut_cmdln.gd` | No |
| Live smoke test | `godot --headless --path interactive-npc -s res://tests/smoke/phase1_smoke.gd` | Yes |
| Evals (135 replies, about 2.5 min) | `godot --headless --path interactive-npc -s res://tests/evals/run.gd` | Yes |
| Evals with lore off, for comparison | `... -s res://tests/evals/run.gd -- --no-lore` | Yes |
| Evals, one NPC, fewer runs | `... -s res://tests/evals/run.gd -- --runs=3 --only=mira` | Yes |
| Read replies by eye | `godot --headless --path interactive-npc -s res://tests/smoke/prompt_probe.gd` | Yes |
| One turn, full prompt and raw reply | `... -s res://tests/smoke/one_turn.gd -- tobin "Heard any rumors?"` | Yes |
| Memory check: save, quit, load (about 1 min) | `... -s res://tests/smoke/phase5_memory.gd -- --runs=3` | Yes |
| Action check: items and quests (about 1 min) | `... -s res://tests/smoke/phase6_actions.gd -- --runs=3` | Yes |
| Game playthrough: load, walk, press E, chat, Esc | `... -s res://tests/smoke/game_smoke.gd` | Yes |
| Latency benchmark: startup and each reply, by stage | `... -s res://tests/smoke/latency_bench.gd -- --runs=3` (`--warm`, `--typing=0.3 --walk=0` for a fast player) | Yes |
| Demo tour (self-playing, for video; no `--headless`) | `godot --path interactive-npc -s res://tests/smoke/demo_tour.gd` (add `-- --frames=<folder>` to save frames) | Yes |
| Frames to GIF | `python interactive-npc/tests/smoke/frames_to_gif.py <folder> docs/demo.gif` (needs Pillow) | No |
| Lore similarity scores | `godot --headless --path interactive-npc -s res://tests/smoke/lore_probe.gd` | Yes |

The eval report is written to `interactive-npc/tests/evals/results/latest.md`.

## Things learned the hard way

- **Close the Godot editor before editing `project.godot` outside it.** The editor can overwrite outside changes. Everything else (scripts, JSON) is safe to edit while it's open.
- **Example lines teach behavior, not just voice, and they beat instructions.** Mira's all-purpose line "You want kindness, try the chapel" became her answer to everything she didn't know (36/50 on her evals; a "never heard of it" line scored 50/50). In Phase 4, Tobin answered "Heard any rumors?" with his example "Can't say I've heard of that" even with four rumors in his prompt and an instruction to share them. Rewording the example fixed it. When an NPC gives the same odd answer repeatedly, check its example lines first.
- **Keep example lines free of facts.** The model repeats anything in them as true. Tobin's example about "the miller's wife" turned into town news.
- **Anything in a character sheet is "true" to the NPC.** Keep secrets in `secrets` (unlocked by trust) and upcoming events in `knowledge_of_story_progression` (unlocked by quests), not in `context`.
- **Write story facts as "the person you are talking to".** Writing "the traveler" made NPCs talk about the player in the third person.
- **Without a `background`, NPCs invent family.** Tobin made up a sister named Elara.
- **Replies vary between runs.** Compare several eval runs before deciding a prompt change helped or hurt.
- **Give NPCs real facts instead of telling them not to invent.** Lore turned questions they used to dodge or make up answers to ("who collects the guild's money?") into correct answers, Pell, at 5/5.
- **Embedding scores bunch together.** With nomic-embed-text, "Hello there." scores ~0.55 against random facts and relevant ones score 0.65–0.83, so lore uses "within 0.08 of the best match" as well as a 0.6 floor.
- **Telling the model plainly beats hoping it infers.** With her memory of the player right there in her prompt, Mira still said "Never heard of you" (her example line) 3 times out of 3. One sentence, "You have met this traveler before and you recognize them", made it 3/3 the other way.
- **Ollama writes JSON fields in alphabetical order**, whatever the schema says. Field names decide what the model commits to first: with `action` before `dialogue`, NPCs decided to do nothing before saying "here you go". Replies now use `dialogue`, `do`, `do_with`, in that order.
- **Model-written memories can be wrong.** Summaries sometimes add things that never happened, and the NPC then repeats them. Use `remember()` for anything the story depends on.
- **Measure before optimizing, and check `ollama ps` first.** The first latency benchmark showed 4–17 s before the first words; another app had filled the GPU, so Ollama ran the model on the CPU. On a free GPU the same code gave under 1 s. The one real stall left was a reply queued behind a memory summary, now fixed (replies go first and pause a running summary). Pre-warming prompts was skipped: it would save ~0.1 s and need the rules moved earlier in the prompt.
- **Ollama occasionally stalls** for ~2.5 s on an embedding call, and once took more than 30 s on a reply; it happened with plain curl too. Lore search gives up after 1 s and falls back to name matching for that turn.

## Open items

- [ ] Tick the Phase 2 "done when" in PLAN.md after checking F3 in the demo.
- [ ] Mira has no `background` field (Tobin does). Add one if she starts inventing family details.
- [ ] Tobin describes an iPhone ("metal box with a glass window") in most runs since his "don't know" example line was reworded for the rumor fix. The Phase 7 validator is the planned fix.
- [ ] Memory summaries sometimes invent details. Possible fixes: check them against the transcript (Phase 7), or lean on `remember()`.
- [ ] Trust is deferred to the gameplay stage. Replies still include `relationship_delta` for it, and PLAN.md's Phase 5 notes the removed design.
- [ ] With no memories, Mira once invented a past visit when asked what the player came for last time. A Phase 7 validator check could catch it.
- [ ] NPCs guess how long it's been ("Haven't seen you in months"). Pass time since the last visit as game state once the game has a clock.
- [ ] `project.godot` doesn't enable the GUT editor plugin. To run tests inside the editor, enable it under Project → Project Settings → Plugins.

## Next

1. Phase 9's last check: copy `addons/npc_dialogue/` into a fresh Godot project, follow the README, and confirm it works.
2. Optional: record a narrated video of `demo_tour.gd` with OBS for the README or a portfolio.
3. Re-test Phase 10 (bundled llama.cpp) after downloading `bin/llama` (README, "Shipping without Ollama").
4. Older open items above (Mira's `background`, memory summaries inventing details, time since the last visit).

## Before you leave this machine

Commit and push, or the laptop won't have the latest work:
```
git add -A
git commit -m "..."
git push
```
