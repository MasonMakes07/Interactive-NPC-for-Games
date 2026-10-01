# What got done

Status of the project and how to pick it up on another machine. The full plan and checklist live in [PLAN.md](PLAN.md); this file is the short version.

*Last updated: 2026-10-01, after Phase 4.*

## Where things stand

| Phase | Status |
|---|---|
| 0 — Setup & research | Done (the optional NobodyWho/Inworld research was skipped) |
| 1 — Talking NPC | Done |
| 2 — Character sheets, prompt builder, debug overlay, unit tests | Done, apart from one box: confirm in the demo that F3 shows the prompt, then tick it in PLAN.md |
| 3 — Structured output & evals | Done. Baseline: 100% of replies parse, 99/100 pass every eval check, 0.65 s per reply |
| 4 — Lore & retrieval | Done. Evals: 77% with lore off → 96% with lore on (27 cases × 5 runs) |
| **5 — Memory & relationships** | **Next up.** Draft design is in PLAN.md; two decisions are still open |
| 6–10 | Not started |

## What exists now

Everything lives in the Godot project at `interactive-npc/`.

**The addon** (`addons/npc_dialogue/`)
- `npc_dialogue.gd`: the `NPCDialogue` autoload.
  - Queues one request at a time, keeps the last 6 exchanges per NPC, and checks Ollama and loads the model on startup.
  - Asks for JSON replies, retries once if a reply doesn't parse, then uses a fallback line.
  - Tracks completed quests.
  - Each turn, searches the lore for facts this NPC is allowed to know and adds the best matches to the prompt.
- `npc_character.gd`: the `NPCCharacter` character-sheet resource, loaded from `data/characters/*.json`.
- `prompt_builder.gd`: builds each turn's prompt within a token budget. Secrets unlock by trust, story facts by completed quest, and `never_reveal` topics never enter the prompt.
- `response_parser.gd`: parses the `{dialogue, emotion, relationship_delta}` replies.
- `lore_db.gd`: loads `data/lore/*.json` and keeps knowledge scoped: an NPC only ever sees entries tagged `common_knowledge` or one of its `knows` tags. Results are ranked by embedding similarity plus names the player mentions, and embeddings are cached in `user://npc_dialogue/embedding_cache.json`.
- `providers/`: `ollama_provider.gd` for real use, `mock_provider.gd` for tests.
- `ui/dialogue_ui.gd` (chat box with emotion portrait), `ui/debug_overlay.gd` (F3 shows the full prompt).

**Content** (`data/`)
- `characters/mira.json`: gruff blacksmith.
- `characters/tobin.json`: gossipy innkeeper.
- `world.txt`: shared world summary, added to every NPC's prompt.
- `lore/eastwatch.json`: 41 world facts, each tagged by who would know it. `crown_location` and `regent_ambition` use tags no NPC has, as a scoping test.

**Demo:** `demo/main.tscn` (the main scene) has tabs for Mira and Tobin, and a button that completes the `clear_bandits` story event.

**Tests**
- `tests/unit/`: 73 GUT unit tests on the mock backend; no Ollama needed.
- `tests/evals/`: trick questions run against the real model, with pass rates.
- `tests/smoke/`: a quick live check, `prompt_probe.gd` for reading replies by eye, `lore_probe.gd` for lore similarity scores, and `one_turn.gd` for the full prompt and raw reply of a single turn.

**Game-facing API**
```gdscript
var mira := NPCCharacter.from_json("res://data/characters/mira.json")
NPCDialogue.greet(mira)                                   # hand-written opening line
var res = await NPCDialogue.talk(mira, "Hello", {"trust": 3})
# res.text, res.emotion, res.relationship_delta, res.fallback
NPCDialogue.complete_quest("clear_bandits")               # every NPC learns their version
NPCDialogue.get_completed_quests()                        # save this; restore with set_completed_quests()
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
| Unit tests (73, about 2 s) | `godot --headless --path interactive-npc -s addons/gut/gut_cmdln.gd` | No |
| Live smoke test | `godot --headless --path interactive-npc -s res://tests/smoke/phase1_smoke.gd` | Yes |
| Evals (135 replies, about 2.5 min) | `godot --headless --path interactive-npc -s res://tests/evals/run.gd` | Yes |
| Evals with lore off, for comparison | `... -s res://tests/evals/run.gd -- --no-lore` | Yes |
| Evals, one NPC, fewer runs | `... -s res://tests/evals/run.gd -- --runs=3 --only=mira` | Yes |
| Read replies by eye | `godot --headless --path interactive-npc -s res://tests/smoke/prompt_probe.gd` | Yes |
| One turn, full prompt and raw reply | `... -s res://tests/smoke/one_turn.gd -- tobin "Heard any rumors?"` | Yes |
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
- **Ollama occasionally stalls** for ~2.5 s on an embedding call, and once took more than 30 s on a reply; it happened with plain curl too. Lore search gives up after 1 s and falls back to name matching for that turn.

## Open items

- [ ] Tick the Phase 2 "done when" in PLAN.md after checking F3 in the demo.
- [ ] Mira has no `background` field (Tobin does). Add one if she starts inventing family details.
- [ ] Tobin describes an iPhone ("metal box with a glass window") in most runs since his "don't know" example line was reworded for the rumor fix. The Phase 7 validator is the planned fix.
- [ ] Phase 5 decisions (see PLAN.md): write memories to disk only when the game saves, or immediately? Let game events create memories through `remember()`?
- [ ] `project.godot` doesn't enable the GUT editor plugin. To run tests inside the editor, enable it under Project → Project Settings → Plugins.

## Next: Phase 5, memory and relationships

The draft design is at the top of Phase 5 in PLAN.md. In short:
1. Decide the two open questions above.
2. When a conversation ends (walk-away, idle timeout or goodbye), the model writes a 1–2 sentence summary from the NPC's point of view, with an importance score. Game events can add memories directly with `remember()`.
3. Track trust per NPC from each reply's `relationship_delta`, clamped from 0 to 10, so secrets unlock on their own.
4. Each turn, the top 3 memories by relevance, recency and importance go into the prompt's "WHAT YOU REMEMBER ABOUT THIS TRAVELER" section. This reuses Phase 4's embedding cache and similarity code.
5. `save_state()` / `load_state()` for save slots; the demo writes `user://saves/<slot>/npc_state.json`.
6. Done when: after save → quit → load, Mira mentions the last visit, and a different save slot doesn't.

## Before you leave this machine

Commit and push, or the laptop won't have the latest work:
```
git add -A
git commit -m "..."
git push
```
