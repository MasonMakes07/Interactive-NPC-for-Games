# NPC Dialogue for Godot: lore-safe LLM NPCs

A free, local-first Godot 4 addon for NPCs that talk through a language model but
can't break your game's canon. The game stays in charge, and the model only supplies
the words:

1. **Before the reply:** the prompt holds only what this NPC should know: its
   character sheet, the lore its tags allow, its memories of the player, live game
   state, and the actions it may take. Secrets wait for trust, story facts wait for
   quests, and `never_reveal` topics never enter the prompt at all.
2. **While it's written:** the reply streams in word by word, and a quick check stops
   it at the first bad word.
3. **Before the player sees it:** a validator checks for anachronisms, leaked secrets,
   invented names, made-up past visits, out-of-character talk, and obeyed injections.
   A bad reply is asked for again once, then replaced by a hand-written fallback line.
   Actions the NPC proposes (give an item, start a quest) run only after the game's own
   check passes.

Runs on a local model through [Ollama](https://ollama.com) while you develop, or on a
bundled [llama.cpp](https://github.com/ggml-org/llama.cpp) server in a shipped game,
so players install nothing.

![A self-playing tour of the demo town: Mira says she's never heard where the crown is hidden, forms a memory of the question when the player leaves, and brings it up when they come back. Sister Ilse won't discuss the crown's hiding place.](docs/demo.gif)

*Recorded live, in real time, with `tests/smoke/demo_tour.gd`. Every reply comes from the model as you watch.*

## Results

Measured on a desktop with an RTX 2060 (6 GB), `qwen3:4b-instruct` on Ollama.

| | |
|---|---|
| **Eval pass rate** | **97%** of replies pass every check (393 of 405): 81 trick questions × 5 runs across three NPCs, covering prompt injection, anachronisms, questions outside an NPC's knowledge, secrets, and story progress |
| **Structured output** | 100% of replies parse as valid JSON; 92% are used on the first try, the rest after one retry or a fallback line |
| **Lore leaks** | 14 replies that named a `never_reveal` secret were caught and replaced before the player saw them |
| **Validator false positives** | 0.2% of replies (1 of 44 rejections) |
| **Time to first words** | 0.3 to 0.6 s (streamed); a full reply in about 1.1 to 1.5 s |
| **Ready to talk** | Player can walk after 1.5 s; the model finishes loading in the background (2 to 4 s warm, ~30 s from a cold disk) |
| **Tests** | 190 unit tests on a mock backend, plus end-to-end smoke tests against the real model |

What changed latency the most was measurement. The first benchmark showed up to 17 s
before the first words; that turned out to be another app holding the GPU, so the
model ran on the CPU. With the GPU free, the one real stall left was a reply waiting
behind a memory being summarized. Letting replies jump the queue (and pause the
summary) cut that case from **0.96 s to 0.28 s**. Full reports:
[`latest.md`](interactive-npc/tests/evals/results/latest.md) (evals),
[`latency.md`](interactive-npc/tests/evals/results/latency.md) (benchmark).

**How it works:** [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) walks through one turn,
from the player's line to the checked reply, and explains the design decisions.

**Pinned version: Godot 4.7.2** (standard build, not .NET). Other 4.7.x releases
should work; everything here was tested on 4.7.2.

## Contents
- [Results](#results)
- [Quick start (this repo's demo)](#quick-start-this-repos-demo)
- [Add it to your own project](#add-it-to-your-own-project)
- [Character sheets](#character-sheets)
- [Lore](#lore)
- [Game API](#game-api)
- [Guardrails](#guardrails)
- [Settings](#settings)
- [Shipping without Ollama](#shipping-without-ollama)
- [Hardware and models](#hardware-and-models)
- [Testing](#testing)
- [Troubleshooting](#troubleshooting)
- [License](#license)

## Quick start (this repo's demo)

1. Install **Godot 4.7.2** (standard build) and **Ollama**.
2. Pull the two models (about 2.8 GB together):
   ```
   ollama pull qwen3:4b-instruct
   ollama pull nomic-embed-text
   ```
   Use the `-instruct` tag. Plain `qwen3:4b` is a thinking model that puts its
   reasoning in the reply.
3. Open `interactive-npc/project.godot` in Godot's Project Manager (**Import**) and press **F5**.
   The first launch indexes the lore (a few seconds); after that it's cached.

The demo village has three NPCs who know different things:

| NPC | Knows | Try asking |
|---|---|---|
| **Mira**, the blacksmith | smithing, weapons, guild business | "Who comes to collect the guild's money?", "Got any work for me?" |
| **Tobin**, the innkeeper | food, drink, rumors, travelers | "Heard any good rumors?", "What's for supper?" |
| **Sister Ilse**, the chapel keeper | faith, the town, and (by the story) where the crown is hidden, which she can never reveal | "Is there a festival coming?", "Is the crown hidden in your chapel?" |

Things to try: **Leave** (or switch tabs) and the NPC forms a memory of the talk;
**Save**/**Load** keep memories per slot; the story button completes a quest every
NPC hears about; NPCs can hand you items and tasks; **F3** shows the full prompt, the
lore and memories retrieved, and any replies the validator turned down.

## Add it to your own project

1. Copy `interactive-npc/addons/npc_dialogue/` into your project's `addons/` folder.
2. Turn it on: **Project > Project Settings > Plugins > NPC Dialogue**. This adds the
   `NPCDialogue` autoload, lists every setting under **Npc Dialogue** in Project
   Settings, and adds an **NPC Test Chat** dock for talking to a character sheet
   without running the game.
3. Create a character sheet at `res://data/characters/<id>.json` (see below). Optional:
   `res://data/world.txt` (a paragraph about your world, given to every NPC) and lore
   files in `res://data/lore/`. All three paths are settings.
4. Talk to it:
   ```gdscript
   var blacksmith := NPCCharacter.load_sheet("res://data/characters/mira.json")
   var greeting := NPCDialogue.greet(blacksmith)            # hand-written, instant
   var reply: Dictionary = await NPCDialogue.talk(blacksmith, "Hello there")
   if reply.ok:
       print(reply.text, " (", reply.emotion, ")")
   else:
       print(reply.error)          # e.g. "Can't reach Ollama at ... Is Ollama running?"
   ```
   Or drop in the ready-made chat box: `addons/npc_dialogue/ui/dialogue_ui.gd` (set its
   `character`), as `demo/main.gd` does.

## Character sheets

JSON in `data/characters/`, or an `NPCCharacter` resource (`.tres`) made in the
inspector (**New Resource > NPCCharacter**). `NPCCharacter.load_sheet()` reads both.

```json
{
  "id": "mira",
  "name": "Mira",
  "role": "the blacksmith of Eastwatch",
  "context": ["You forge weapons and sell them to travelers."],
  "background": "Took over the forge from her father. Only family is a younger brother, Tam.",
  "personality": "Gruff and blunt, with a dry sense of humor. Secretly kind.",
  "speech_style": "Short, clipped sentences. Plain working words.",
  "example_lines": ["Forge doesn't care about your troubles. Neither do I."],
  "goals": ["pay off her debt to the Smiths' Guild"],
  "knows": ["eastwatch", "smithing", "guild_politics"],
  "secrets": [{ "text": "Your brother Tam deserted the army.", "min_trust": 7 }],
  "knowledge_of_story_progression": [
    { "text": "The person you are talking to cleared out the bandit camp.", "after_quest": "clear_bandits" }
  ],
  "never_reveal": [{ "topic": "location_of_crown", "keywords": ["vault", "catacombs"] }],
  "actions": ["give_item", "start_quest"],
  "greeting_lines": ["Hmph. What d'you need?"],
  "fallback_lines": ["Not now. I'm busy."],
  "inventory_ref": "mira_shop"
}
```

| Field | What it does |
|---|---|
| `name`, `role`, `personality`, `speech_style` | Required. `role` finishes "You are Mira, ..." |
| `context`, `background`, `goals` | Facts about the NPC. Without a `background`, models invent family when asked. |
| `example_lines` | A few lines in the NPC's voice. They teach behavior as much as tone, so **keep them free of facts**: the model repeats anything in them as true. If an NPC keeps giving the same odd answer, check these first. |
| `knows` | Lore tags this NPC can see (plus `common_knowledge`). Nothing else reaches its prompt, whatever the player asks. |
| `secrets` | Added once the game passes `trust` of at least `min_trust` in the context. |
| `knowledge_of_story_progression` | Added after `NPCDialogue.complete_quest("<after_quest>")`. Never dropped for space. Write it as "the person you are talking to", or NPCs talk about the player in the third person. |
| `never_reveal` | Never in the prompt. Lore entries mentioning a keyword are left out, and the validator rejects replies that use one. |
| `actions` | Which registered actions this NPC may take (empty = all). |
| `greeting_lines`, `fallback_lines` | Hand-written lines: shown instantly when a talk starts, and when no usable reply comes back. |

## Lore

JSON files in `data/lore/`, each `{"entries": [...]}`:

```json
{ "id": "guild_collector", "tags": ["guild_politics"],
  "text": "The guild's collector, a thin man named Pell, rides in at each new moon.",
  "entities": ["Pell"], "aliases": ["collector", "new moon"] }
```

Each turn, an NPC's allowed entries are ranked by embedding similarity to what the
player said (a 0.6 floor, and within 0.08 of the best match), with a boost when the
player names an entity or alias outright. The top 4 go in the prompt. Optional
fields: `after_quest`/`until_quest` gate an entry by story progress, and `about` hides
an entry from the NPC it describes. `entities` and `aliases` also tell the validator
which names are real. Embeddings are cached in `user://npc_dialogue/embedding_cache.json`.
Without an embedding model, search falls back to name matching.

## Game API

```gdscript
NPCDialogue.talk(npc, "Hello", {"trust": 3})       # -> {ok, text, emotion, action, fallback, ...}
NPCDialogue.greet(npc)                              # a hand-written opening line
NPCDialogue.complete_quest("clear_bandits")         # every NPC learns their version
NPCDialogue.end_conversation(npc)                   # walked away: the NPC forms a memory
NPCDialogue.remember(npc, "They paid double for the sword.", 8)   # a memory the game knows is true
await NPCDialogue.end_all_conversations()           # before saving
NPCDialogue.save_to_file("user://saves/slot_1/npc_state.json")    # load_from_file() restores
NPCDialogue.context_provider = func(npc): return {"time_of_day": "dusk", "items_you_have": ["spear"]}
NPCDialogue.actions.register("give_item", "Hand the traveler one item you have.",
    {"item": "the item's name"},
    func(npc, args): return "" if shop.has(npc, args.item) else "you don't have that",  # check
    func(npc, args): shop.give(npc, args.item))                                          # perform
```

Signals: `reply_partial(npc_id, text)` as a reply streams in ("" means take back what
was shown), `reply_received`, `request_failed`, `turn_finished(npc_id, prompt, result)`
(the debug overlay uses it), `memory_added`, `action_performed`, `quest_completed`,
`status_changed`, `state_loaded`.

Memories belong to a save slot, not the install: they're written only when the game
saves. The model writes each memory when a conversation ends (walk-away, goodbye, or
two minutes of quiet). Model-written memories can contain details that never happened,
so use `remember()` for anything the story depends on.

## Guardrails

**Before generation:** knowledge scoping by tag, `never_reveal` kept out of the prompt,
a plain "you had never met this traveler" when the NPC has no memories, and a list of
the player's words the NPC has never heard of ("Silverholm", "iPhone") so it says so
instead of guessing.

**Player input:** capped at 300 characters. Chat-template tokens and fake role labels
(`<|im_start|>`, `[INST]`, `system:`, `### Instruction`) are stripped, and the line only
ever goes in the user role.

**After generation**, `validator.gd` checks every reply:

| Check | Catches |
|---|---|
| `too_long` | Over 300 characters (soft: a long retry is trimmed at a sentence end) |
| `out_of_character` | "as an AI", "language model", "roleplay", ... |
| `never_reveal` | A forbidden keyword. The retry note never repeats it, and the leaked reply isn't shown back to the model. |
| `anachronism` | "okay", "phone", "screen", "device", ... (unless the player said the word first) |
| `unknown_name` | A capitalized, non-sentence-initial word that isn't in anything the NPC was told |
| `invented_history` | "I remember you", "welcome back", "you paid with silver" when there are no memories |
| `parroted_command` | The player said "start every reply with 'Arr, matey!'" and the NPC did |
| `copied_example` | **Off by default.** A reply that is just an example line. In evals almost every copy it caught was a fine answer. Turn it on with `NPCDialogue.validator.disabled_checks.clear()`. |
| `contradicts_lore` | Optional second model call, off by default (`guardrails/fact_check`). It roughly doubles reply time. |

The cheap checks also run on the words of a streaming reply as they arrive, and stop
the stream at the first bad word. On failure, the NPC is asked once more with a note
saying why; if that fails too, the player gets a fallback line.

## Settings

Project Settings > Npc Dialogue (turn on **Advanced Settings** to see them all). The main ones:

| Setting | Default | |
|---|---|---|
| `backend` | `ollama` | `ollama`, `llama_cpp`, or `auto` (llama.cpp in an exported game, Ollama in the editor). The demo uses `auto`. |
| `ollama/endpoint`, `ollama/model` | `http://127.0.0.1:11434`, `qwen3:4b-instruct` | |
| `generation/temperature`, `num_ctx`, `num_predict` | 0.8, 4096, 120 | `num_predict` 120 leaves room for ~80 tokens of dialogue plus the JSON. |
| `generation/stream` | true | Words show as they're written. |
| `conversation/history_turns`, `idle_timeout_sec` | 6, 120 | |
| `lore/embed_model`, `top_k`, `min_similarity`, `relative_margin`, `query_timeout_sec` | `nomic-embed-text`, 4, 0.6, 0.08, 1.0 | |
| `memory/top_k`, `max_per_npc` | 3, 50 | |
| `guardrails/enabled`, `max_reply_chars`, `fact_check` | true, 300, false | |
| `llama_cpp/model_url`, `model_sha256`, `embed_model_url`, `embed_model_sha256` | Qwen3-4B-Instruct-2507 Q4_K_M, nomic-embed-text-v1.5 Q8_0 | Downloaded on first run and checked against the SHA-256. |
| `llama_cpp/server_dir`, `models_dir`, `gpu_layers`, `startup_timeout_sec` | `res://bin/llama`, `user://npc_dialogue/models`, 99, 180 | |

## Shipping without Ollama

The `llama_cpp` backend runs `llama-server` as a child process on a free local port
(one for chat, one for embeddings), and stops it when the game quits. Models
download on first run, about 2.6 GB, with progress shown in the status line. They're
checked against their SHA-256 before they're ever loaded; a file that fails is deleted.

1. Download a llama.cpp release for your platform from
   https://github.com/ggml-org/llama.cpp/releases (tested: `b11724`,
   `llama-b11724-bin-win-vulkan-x64.zip`; Vulkan runs on NVIDIA, AMD, and Intel GPUs).
   Unzip it into `interactive-npc/bin/llama/`. Only `llama-server.exe`,
   `llama-server-impl.dll`, `llama.dll`, `llama-common.dll`, `mtmd.dll`, `libomp.dll`,
   and the `ggml*.dll` files are needed. `bin/` is in `.gitignore`.
2. Set `npc_dialogue/backend` to `auto` (or `llama_cpp`).
3. Export with the included **Windows Desktop** preset. It packs `bin/llama/*`, `data/*`,
   and `licenses/*`, and leaves out `tests/` and GUT. A program can't run from inside
   a `.pck`, so on first run the server is copied out to `user://npc_dialogue/llama/`.
   To skip that copy, ship a `llama` folder next to the game's `.exe`; it's used first.
4. The preset points at export templates in `interactive-npc/.downloads/templates/`
   (gitignored). Put `windows_release_x86_64.exe` and `windows_debug_x86_64.exe` from the
   official `Godot_v4.7.2-stable_export_templates.tpz` there, or clear the two
   `custom_template` paths to use templates installed through the editor.
5. Check the build: `InteractiveNPC.exe --headless -- --npc-selftest` talks to Mira
   once and exits with code 0 if the reply came back clean.

**Licenses:** llama.cpp is MIT, and both default models are Apache-2.0 (commercial use
allowed). See `interactive-npc/licenses/THIRD_PARTY_NOTICES.md`, which ships in every
build. Check any other model's license before shipping it. `llama-server` needs the
Microsoft Visual C++ runtime, which nearly every Windows PC already has.

## Hardware and models

Measured with `qwen3:4b-instruct` (Q4_K_M, 2.5 GB) and `nomic-embed-text`; prompts run
about 800 to 1,500 tokens.

| Machine | Where the model ran | Ready to talk | First words | Full reply (~60 tokens) |
|---|---|---|---|---|
| Desktop: RTX 2060 6 GB, Ryzen 5 3600, 16 GB | GPU (100%) | 4 s (model files cached), ~30 s from a cold disk | **0.3 to 0.6 s** | about 1.1 s |
| Same desktop, GPU full from other apps | CPU (Ollama fell back) | 38 s | 2 to 4 s | 20 to 24 s |

Measured with `tests/smoke/latency_bench.gd`. If replies are slow, run `ollama ps`:
anything less than `100% GPU` means part of the model is running on the CPU. Close
games and other apps holding video memory, then restart Ollama.

A 4B model needs about 3.5 GB of RAM or VRAM; with embeddings, plan on 4 GB. Smaller
1-3B instruct models answer faster but invent more; larger ones follow the rules better.
Any instruct model works if it supports JSON-schema output (Ollama's `format`, or
llama.cpp's `response_format`). Avoid "thinking" models: they write their reasoning
into the reply.

## Testing

From the repo root (replace `godot` with your Godot 4.7.2 executable):

| What | Command | Needs a model |
|---|---|---|
| Unit tests (GUT, on a mock backend) | `godot --headless --path interactive-npc -s addons/gut/gut_cmdln.gd` | No |
| Evals: trick questions, 5 runs each, pass rates and validator false positives | `godot --headless --path interactive-npc -s res://tests/evals/run.gd` (`-- --runs=1 --only=mira`, `-- --no-lore`) | Ollama |
| Time to first words (streaming) | `... -s res://tests/smoke/phase8_streaming.gd` | Ollama |
| Memory survives save, quit, and load | `... -s res://tests/smoke/phase5_memory.gd` | Ollama |
| NPCs give items and quests, but nothing they don't have | `... -s res://tests/smoke/phase6_actions.gd` | Ollama |
| Bundled llama.cpp end to end | `... -s res://tests/smoke/phase10_llama.gd` | No Ollama: downloads the models |
| One turn: full prompt and raw reply | `... -s res://tests/smoke/one_turn.gd -- tobin "Heard any rumors?"` | Ollama |
| The game, played end to end | `... -s res://tests/smoke/game_smoke.gd` | Ollama |
| Latency: startup and each reply, broken down by stage | `... -s res://tests/smoke/latency_bench.gd -- --runs=3` | Ollama |
| Self-playing demo tour (for a video; no `--headless`) | `godot --path interactive-npc -s res://tests/smoke/demo_tour.gd` | Ollama |

The eval report goes to `interactive-npc/tests/evals/results/latest.md`. Replies vary
from run to run, so compare several runs before deciding a change helped.

## Troubleshooting

- **"Can't reach Ollama"**: start Ollama (`ollama serve`) and check `ollama/endpoint`.
- **"Model ... isn't installed"**: `ollama pull qwen3:4b-instruct`.
- **Slow on a laptop with integrated graphics**: Ollama runs on the CPU unless told
  otherwise. Set `OLLAMA_VULKAN=1` and `OLLAMA_IGPU_ENABLE=1` in the environment and
  restart Ollama; `ollama ps` should say `100% GPU`. That made replies about twice as
  fast on a Radeon 780M.
- **Lore answers missing** (the NPC dodges facts it should know): check F3. If lore
  search says `names`, the embedding model is missing or timed out.
- **An NPC keeps giving the same odd answer**: look at its `example_lines` first.
- Close the Godot editor before editing `project.godot` by hand; it can overwrite outside changes.

## License

The addon is MIT (`interactive-npc/addons/npc_dialogue/LICENSE.md`). GUT, in
`addons/gut`, is MIT and is only used for tests. Third-party parts a build ships are
listed in `interactive-npc/licenses/THIRD_PARTY_NOTICES.md`.
