# Third-party notices

What a build of this game ships, or downloads on first run, and under which license.
The export preset includes this folder in every build.

| Part | Ships how | License | Notes |
|---|---|---|---|
| NPC Dialogue addon (`addons/npc_dialogue`) | In the game | MIT | `addons/npc_dialogue/LICENSE.md` |
| llama.cpp `llama-server` and its libraries, release b11724 (`bin/llama`, Vulkan build for Windows x64) | Next to the game's executable, in a `llama` folder | MIT, Copyright (c) 2023-2026 The ggml authors | Full text below. The download also bundles LLVM OpenMP (`libomp.dll`, Apache-2.0 with LLVM exception; `bin/llama/LICENSE-LLVM-OpenMP`) |
| Qwen3-4B-Instruct-2507, Q4_K_M GGUF by unsloth | Downloaded on first run from Hugging Face, checked by SHA-256 | Apache-2.0 | https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507/blob/main/LICENSE. Apache-2.0 allows commercial use; keep this notice and the license link with the game |
| nomic-embed-text-v1.5, Q8_0 GGUF by Nomic | Downloaded on first run, checked by SHA-256 | Apache-2.0 | https://huggingface.co/nomic-ai/nomic-embed-text-v1.5 |
| Microsoft Visual C++ runtime (`VCRUNTIME140.dll`) | Not shipped: `llama-server` needs it, and nearly every Windows PC has it already | Microsoft redistributable | If a player is missing it, the game reports that the server stopped while loading. The redistributable may be shipped next to the game under Microsoft's terms |
| Godot Engine 4.7.2 | The game's executable | MIT | https://godotengine.org/license |
| GUT (`addons/gut`) | Tests only; left out of exports | MIT | `addons/gut/LICENSE.md` |

The models are downloaded rather than shipped so the game download stays small.
If you switch models, check the new model's license before shipping it. Some
popular models (Llama, Gemma) have their own terms with usage restrictions.

## llama.cpp license

```
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
