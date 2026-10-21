# How it works

This is a walk through one NPC turn, from the player pressing Enter to the words on
screen, followed by the design decisions behind it and why each was made. Paths are
relative to `interactive-npc/addons/npc_dialogue/`.

The rule underneath everything: **the game is in charge, and the model only writes
words.** The model never decides what an NPC knows, what's true, or what happens. It
gets a prompt the game built, and anything it writes is checked before it counts.

## The pieces

| File | Job |
|---|---|
| [`npc_dialogue.gd`](../interactive-npc/addons/npc_dialogue/npc_dialogue.gd) | The `NPCDialogue` autoload. Queues requests, runs each turn, keeps history, conversations, and quests. The game's only entry point. |
| [`npc_character.gd`](../interactive-npc/addons/npc_dialogue/npc_character.gd) | A character sheet (JSON or `.tres` resource). |
| [`prompt_builder.gd`](../interactive-npc/addons/npc_dialogue/prompt_builder.gd) | Turns a sheet, lore, memories, game state, and history into chat messages that fit a token budget. |
| [`lore_db.gd`](../interactive-npc/addons/npc_dialogue/lore_db.gd) | World facts, scoped by tag, searched by embeddings plus name matching, with an embedding cache. |
| [`memory_store.gd`](../interactive-npc/addons/npc_dialogue/memory_store.gd) | What each NPC remembers about the player, per save slot. |
| [`action_registry.gd`](../interactive-npc/addons/npc_dialogue/action_registry.gd) | Actions the game allows (give an item, start a quest), each with a check and a handler. |
| [`response_parser.gd`](../interactive-npc/addons/npc_dialogue/response_parser.gd) | The JSON schema the model must follow; parses replies and pulls dialogue out of a half-written stream. |
| [`validator.gd`](../interactive-npc/addons/npc_dialogue/validator.gd) | Checks every reply before the player sees it. |
| [`providers/`](../interactive-npc/addons/npc_dialogue/providers/) | One interface (`llm_provider.gd`) over Ollama, a bundled llama.cpp server, and a mock for tests. |

## One turn

```mermaid
flowchart TD
    A["Player: 'Where is the crown hidden?'"] --> B["Queue<br/>(replies go ahead of memories being formed)"]
    B --> C["Clean the player's line<br/>(strip role markers, cap 300 chars)"]
    C --> D["Embed the line once"]
    D --> E["Lore: entries this NPC's tags allow,<br/>ranked by similarity + name matches"]
    D --> F["Memories: relevance + recency + importance"]
    E --> G["Build prompt within the token budget"]
    F --> G
    G --> H["Model streams JSON<br/>(schema-constrained)"]
    H --> I{"Quick checks on<br/>each new word"}
    I -- "bad word" --> K
    I -- ok --> J["Show words as they arrive"]
    J --> L{"Full check:<br/>validator + action check"}
    L -- fails --> K["Ask again once, saying why"]
    K --> M{"Second try OK?"}
    M -- no --> N["Hand-written fallback line"]
    M -- yes --> O
    L -- passes --> O["Show the reply, run the action"]
```

1. **Queue** (`_enqueue`, `_pump`). Ollama writes one reply at a time, so every
   request waits its turn. A reply to the player goes ahead of queued memory
   summaries, and pauses one that's running. That summary is cancelled and starts
   over afterwards.
2. **Clean the input** (`PromptBuilder.clean_player_text`). Chat-template tokens
   (`<|im_start|>`, `[INST]`) and fake role labels (`system:`) are stripped. The
   player's text only ever goes in the user message, never the system prompt.
3. **Search** (`_run`). The player's line is embedded once, and that one vector serves
   both lore and memory search.
   - **Lore** (`LoreDB.rank`): only entries tagged with something in the NPC's `knows`
     list (or `common_knowledge`), unlocked by the story so far, and free of the NPC's
     `never_reveal` keywords. Ranked by cosine similarity, with a floor (0.6) and a
     margin from the best match (0.08). An entry whose name or alias the player says
     outright gets a +0.3 boost. The top 4 make it into the prompt.
   - **Memories** (`MemoryStore.retrieve`): each is scored as relevance + recency +
     importance, equally weighted, as in the *Generative Agents* paper. The top 3 are used.
4. **Build the prompt** (`PromptBuilder.build`). Sections in order: character sheet,
   game state ("RIGHT NOW"), lore, memories, available actions, rules. Then the recent
   history and the player's line. When the budget is tight, optional sections are cut
   and the oldest history goes first. The character sheet and rules are never cut.
   Rules go last because small models follow the end of the system prompt most closely.
5. **Generate** (`provider.chat_stream`). The model must answer with JSON matching a
   schema (`ResponseParser.schema_for`): `dialogue`, `emotion` (one of 7),
   `relationship_delta` (−2..2), and, when the NPC has actions, `do` and `do_with`.
6. **Check as it streams** (`_on_partial`). Each time a word completes, the cheap
   checks run (out of character, `never_reveal`, anachronism). A bad word stops the
   stream and takes back what was shown, so the player never sees a leak.
7. **Check the whole reply** (`_check_reply`, `Validator.check`), plus the game's
   check of any proposed action (`ActionRegistry.problem_with`). If something fails,
   the model is asked once more, with a note saying why. If that fails too, the
   player gets one of the NPC's hand-written fallback lines.
8. **Commit.** Only now does the action run (`ActionRegistry.perform`) and the turn go
   into history.

When the player leaves, says goodbye, or goes quiet for 2 minutes, the conversation
is summarized into one memory with an importance score (`_summarize`).

## Design decisions

**Why is `never_reveal` kept out of the prompt, not just forbidden in it?**
Anything in the prompt can come out. Telling a 4B model "never say the crown is in the
catacombs" puts the word "catacombs" right there for it to repeat, and a clever
player can talk it out. So the secret is never in the prompt at all: lore entries that
mention a keyword are left out of the NPC's search. The validator is a second line of
defense in case the model guesses the word, or the player says it first. Even the
retry note never repeats the keyword.

**Why are the JSON fields named `do` and `do_with` instead of `action: {name, args}`?**
Ollama writes JSON fields in alphabetical order, whatever order the schema lists them.
With `action`, the model had to choose an action before saying anything, and it always
chose "none". `dialogue` < `do` < `do_with` makes it say its line, then pick the
action that fits, then fill in the details. Field names steer generation order.

**Why stream if every reply has to be checked?**
Streaming cuts the wait before the first words to a fraction of a second. Checking
each completed word means a bad reply is stopped mid-sentence and replaced. The cheap
checks run on every word; the full check runs at the end, before anything is committed.

**Why not ask the model to check itself?**
There is an optional second call that checks each reply against the lore it was
given (`guardrails/fact_check`), but it's off by default because it roughly doubles
reply time. The cheap, deterministic checks catch most problems for free.

**Why does the NPC get told which of the player's words it has never heard of?**
Small models guess. Asked "How far is Silverholm?", they invent a distance. The
validator already knows every name the NPC was told, so before generating it lists
the player's unknown names in the prompt, and the NPC says it doesn't know them.

**Why are memories written by the model but key facts written by the game?**
A model-written summary can include details that never happened. It's fine for
flavor, but anything the story depends on goes through `remember()`, which the game
writes and knows to be true.

**Why a provider interface?**
Development uses Ollama. A shipped game can't ask players to install it, so the
`llama_cpp` backend runs a bundled `llama-server` as a child process on a free port,
downloads the model on first run, and checks it against a SHA-256. Tests use
`MockProvider`, so the 190 unit tests run in seconds with no model.

**Why evals, not just unit tests?**
Unit tests check the code. Evals check the model's behavior, which varies from run to
run. The eval runner sends 81 trick questions across three NPCs:
- prompt injections
- anachronisms
- questions outside an NPC's knowledge
- secrets with and without trust
- story before and after a quest

Each question runs 5 times, and the runner reports a pass rate and the validator's
false positives. Any prompt change is judged by that number, not by one good-looking reply.

**Why measure latency before optimizing?**
The first benchmark looked terrible: up to 17 s before the first words. That turned out to
be another app holding the GPU, so the model ran on the CPU. On a free GPU the same
code showed first words in under a second. The real remaining cost was one reply
waiting behind a memory summary. Fixing that cut that case from 0.96 s to 0.28 s.
Pre-warming prompts would have saved about 0.1 s and meant reordering the prompt
away from what keeps the model in line, so it was skipped.

## Testing

| Layer | What | Where |
|---|---|---|
| Unit (GUT, mock backend) | Prompt assembly and budget, parsing, validator, lore scoping, memory, actions, streaming, queue order | `interactive-npc/tests/unit/` |
| Evals (real model) | 81 trick questions × 5 runs, pass rate per case | `interactive-npc/tests/evals/` |
| Smoke (real model) | The game end to end, memory across save and load, actions, streaming, llama.cpp | `interactive-npc/tests/smoke/` |
| Benchmark | Time from startup to each reply, broken down by stage | `interactive-npc/tests/smoke/latency_bench.gd` |
