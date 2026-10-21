# NPC latency benchmark
2026-10-21 15:24:07. Model `qwen3:4b-instruct`, 5 runs, 2.0 s typing before each line, 1.0 s walking between NPCs, cold start.

## Startup

Ready to talk after **2.0 s**: 0.0 s Connecting to Ollama..., 0.0 s Loading model..., 1.4 s Indexing lore..., 2.0 s ready

## Each step (averages over 5 runs)

| Step | First words | Done | Queue | Search | Load | Prompt (tokens, cached) | Writing (tokens) | Tries |
|---|---|---|---|---|---|---|---|---|
| Mira, first line | **0.50 s** | 1.30 s | 0.00 s | 0.07 s | 0.00 s | 0.17 s (1039, 815) | 0.95 s (61) | 1.0 |
| Mira, second line | **0.43 s** | 1.24 s | 0.00 s | 0.08 s | 0.00 s | 0.13 s (1076, 1039) | 0.96 s (62) | 1.0 |
| Tobin, first line (just left Mira) | **0.52 s** | 1.48 s | 0.00 s | 0.08 s | 0.00 s | 0.20 s (1217, 960) | 1.11 s (76) | 1.0 |
| Tobin, second line | **0.59 s** | 3.48 s | 0.00 s | 0.07 s | 0.00 s | 0.08 s (1339, 1332) | 1.60 s (118) | 1.8 |

## A fast player: replies jumping ahead of memories

Same session with 0.3 s of typing and no walking, so Tobin's first line arrives while Mira's memory is still being formed. 5 runs each, warm.

**Before** (replies waited behind memory summaries):

| Step | First words | Done | Queue | Search | Load | Prompt (tokens, cached) | Writing (tokens) | Tries |
|---|---|---|---|---|---|---|---|---|
| Mira, first line | **0.38 s** | 1.13 s | 0.00 s | 0.07 s | 0.00 s | 0.09 s (1038, 1018) | 0.84 s (58) | 1.0 |
| Mira, second line | **0.27 s** | 1.04 s | 0.00 s | 0.07 s | 0.00 s | 0.07 s (1072, 1038) | 0.86 s (61) | 1.0 |
| Tobin, first line (just left Mira) | **0.96 s** | 1.93 s | 0.59 s | 0.08 s | 0.00 s | 0.13 s (1220, 962) | 1.04 s (76) | 1.0 |
| Tobin, second line | **0.44 s** | 3.60 s | 0.00 s | 0.07 s | 0.00 s | 0.07 s (1341, 1340) | 1.59 s (114) | 2.0 |

**After** (a reply goes ahead of queued summaries and pauses a running one):

| Step | First words | Done | Queue | Search | Load | Prompt (tokens, cached) | Writing (tokens) | Tries |
|---|---|---|---|---|---|---|---|---|
| Mira, first line | **0.29 s** | 1.02 s | 0.00 s | 0.06 s | 0.00 s | 0.03 s (1038, 1013) | 0.83 s (56) | 1.0 |
| Mira, second line | **0.32 s** | 1.08 s | 0.00 s | 0.06 s | 0.00 s | 0.06 s (1071, 1038) | 0.87 s (62) | 1.0 |
| Tobin, first line (just left Mira) | **0.28 s** | 1.18 s | 0.00 s | 0.08 s | 0.00 s | 0.02 s (1218, 1203) | 0.98 s (72) | 1.0 |
| Tobin, second line | **0.36 s** | 2.67 s | 0.00 s | 0.06 s | 0.00 s | 0.07 s (1367, 1336) | 1.38 s (104) | 1.6 |
