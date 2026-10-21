# NPC latency benchmark
2026-10-21 10:31:54. Model `qwen3:4b-instruct`, 3 runs, 2.0 s typing before each line, 1.0 s walking between NPCs, cold start.

## Startup

Ready to talk after **37.9 s**: 0.0 s Connecting to Ollama..., 0.1 s Loading model..., 7.9 s Indexing lore..., 37.9 s ready

## Each step (averages over 3 runs)

| Step | First words | Done | Queue | Search | Load | Prompt (tokens, cached) | Writing (tokens) | Tries |
|---|---|---|---|---|---|---|---|---|
| Mira, first line | **4.08 s** | 23.83 s | 0.00 s | 0.00 s | 0.01 s | 1.75 s (1038, 1013) | 21.89 s (63) | 1.0 |
| Mira, second line | **3.16 s** | 20.68 s | 0.00 s | 0.00 s | 0.01 s | 0.77 s (1077, 1038) | 19.83 s (62) | 1.0 |
| Tobin, first line (just left Mira) | **16.72 s** | 32.70 s | 13.59 s | 0.00 s | 0.01 s | 1.35 s (1219, 877) | 17.60 s (73) | 1.0 |
| Tobin, second line | **2.00 s** | 37.38 s | 0.00 s | 0.00 s | 0.01 s | 0.24 s (1347, 1346) | 17.01 s (105) | 2.0 |
