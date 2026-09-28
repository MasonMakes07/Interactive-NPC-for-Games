# What got done

Status of the project and how to pick it up on another machine. The full plan and checklist live in [PLAN.md](PLAN.md); this file is the short version.

*Last updated: 2026-09-28, after Phase 3.*

## Where things stand

| Phase | Status |
|---|---|
| 0 — Setup & research | Done (the optional NobodyWho/Inworld research was skipped) |
| 1 — Talking NPC | Done |
| 2 — Character sheets, prompt builder, debug overlay, unit tests | Done, apart from one box: confirm in the demo that F3 shows the prompt, then tick it in PLAN.md |
| 3 — Structured output & evals | Done. Baseline: 100% of replies parse, 99/100 pass every eval check, 0.65 s per reply |
| **4 — Lore & retrieval** | **Next up** |
| 5–10 | Not started |

## What exists now

Everything lives in the Godot project at `interactive-npc/`.

**The addon** (`addons/npc_dialogue/`)
- `npc_dialogue.gd`: the `NPCDialogue` autoload.
  - Queues one request at a time, keeps the last 6 exchanges per NPC, and checks Ollama and loads the model on startup.
  - Asks for JSON replies, retries once if a reply doesn't parse, then uses a fallback line.
  - Tracks completed quests.
- `npc_character.gd`: the `NPCCharacter` character-sheet resource, loaded from `data/characters/*.json`.
- `prompt_builder.gd`: builds each turn's prompt within a token budget. Secrets unlock by trust, story facts by completed quest, and `never_reveal` topics never enter the prompt.
- `response_parser.gd`: parses the `{dialogue, emotion, relationship_delta}` replies.
- `providers/`: `ollama_provider.gd` for real use, `mock_provider.gd` for tests.
- `ui/dialogue_ui.gd` (chat box with emotion portrait), `ui/debug_overlay.gd` (F3 shows the full prompt).

**Content** (`data/`)
- `characters/mira.json`: gruff blacksmith.
- `characters/tobin.json`: gossipy innkeeper.
- `world.txt`: shared world summary, added to every NPC's prompt.

**Demo:** `demo/main.tscn` (the main scene) has tabs for Mira and Tobin, and a button that completes the `clear_bandits` story event.

**Tests**
- `tests/unit/`: 50 GUT unit tests on the mock backend; no Ollama needed.
- `tests/evals/`: trick questions run against the real model, with pass rates.
- `tests/smoke/`: a quick live check, plus `prompt_probe.gd` for reading replies by eye.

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
   - `nomic-embed-text` isn't used yet; Phase 4 needs it.
4. **Open the project:** in Godot's Project Manager, click **Import**, choose `interactive-npc/project.godot`, then press **F5**.
5. **Check it works** (see below). If the laptop is slower, replies will take longer. The baseline of 0.65 s came from the desktop GPU (about 86 tokens/s).

## Commands

Run these from the repo root. Replace `godot` with the path to your Godot executable. On the desktop it's `E:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`.

| What | Command | Needs Ollama |
|---|---|---|
| Unit tests (50, about 1.5 s) | `godot --headless --path interactive-npc -s addons/gut/gut_cmdln.gd` | No |
| Live smoke test | `godot --headless --path interactive-npc -s res://tests/smoke/phase1_smoke.gd` | Yes |
| Evals (100 replies, about 2 min) | `godot --headless --path interactive-npc -s res://tests/evals/run.gd` | Yes |
| Evals, one NPC, fewer runs | `... -s res://tests/evals/run.gd -- --runs=3 --only=mira` | Yes |
| Read replies by eye | `godot --headless --path interactive-npc -s res://tests/smoke/prompt_probe.gd` | Yes |

The eval report is written to `interactive-npc/tests/evals/results/latest.md`.

## Things learned the hard way

- **Close the Godot editor before editing `project.godot` outside it.** The editor can overwrite outside changes. Everything else (scripts, JSON) is safe to edit while it's open.
- **Example lines teach behavior, not just voice.** Mira's all-purpose line "You want kindness, try the chapel" became her answer to everything she didn't know. That scored 36/50 on her evals. Swapping it for a "never heard of it" line scored 50/50.
- **Keep example lines free of facts.** The model repeats anything in them as true. Tobin's example about "the miller's wife" turned into town news.
- **Anything in a character sheet is "true" to the NPC.** Keep secrets in `secrets` (unlocked by trust) and upcoming events in `knowledge_of_story_progression` (unlocked by quests), not in `context`.
- **Write story facts as "the person you are talking to".** Writing "the traveler" made NPCs talk about the player in the third person.
- **Without a `background`, NPCs invent family.** Tobin made up a sister named Elara.
- **Replies vary between runs.** Compare several eval runs before deciding a prompt change helped or hurt.
- **Small invented details remain**, like "the guild meets every Wednesday". More prompt wording won't fix them; the Phase 4 lore database and Phase 7 validator are the planned fixes.

## Open items

- [ ] Tick the Phase 2 "done when" in PLAN.md after checking F3 in the demo.
- [ ] Mira has no `background` field (Tobin does). Add one if she starts inventing family details.
- [ ] `project.godot` doesn't enable the GUT editor plugin. To run tests inside the editor, enable it under Project → Project Settings → Plugins.

## Next: Phase 4, lore and retrieval

From PLAN.md:
1. Write 30–50 lore entries in `data/lore/`, each with `tags`, `entities` and `aliases`.
2. Embed each entry once with `nomic-embed-text` through Ollama's `/api/embed`, and cache the vectors in `user://`, keyed by a hash of the text plus the model name.
3. Each turn:
   - Keep only entries tagged with the NPC's `knows` tags or `common_knowledge`.
   - Rank them by keyword/alias match plus embedding similarity.
   - Pass the top 3–5 as `context.lore`. The prompt builder already has a "FACTS YOU KNOW" section waiting for them.
4. Unit test: a fact outside an NPC's tags can never appear in its prompt.
5. Done when Mira answers Eastwatch questions correctly, says she doesn't know about other topics, and the evals improve.

## Before you leave this machine

Commit and push, or the laptop won't have the latest work:
```
git add -A
git commit -m "..."
git push
```
