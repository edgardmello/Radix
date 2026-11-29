# AI Usage — design notes and roadmap

AI Usage (Tools ▸ AI Usage) is a **100% heuristic, offline** account of the disk
space and running processes of local AI tools. No network calls, no telemetry.

## Safety model

- Detection only reads the filesystem and the process table. Nothing is modified
  by scanning.
- Cleanup is **explicit and recoverable**: the user selects locations and moves
  them to the Trash through the shared `TrashSafetyPolicy` / `trashFiles` flow.
- `AIUsageCleanup` decides what is reclaimable:
  - `caches` — regenerable, safe to clear (confirmation only).
  - `models` — re-downloadable but costly; **blocked while the tool is running**.
  - `appData` — settings/history/extensions; **never** offered for cleanup.
- Cleanup is **per location**, not per individual model. Ollama models share
  blobs, so deleting one model's blobs could corrupt others. Per-model removal
  for Ollama must go through `ollama rm` (reference-counted) — see roadmap.

## Overrides

GUI apps do not inherit shell exports, so `AIUsageOverrides.liveEnvironment()`
overlays `launchctl getenv` on top of `ProcessInfo.environment`:

- `OLLAMA_MODELS` relocates Ollama's models directory.
- `HF_HOME` relocates the Hugging Face cache (models live in `HF_HOME/hub`).

When set, both the measured location and the per-model breakdown point at the
real storage. Tests pass an explicit `environment:` to stay isolated from the
host machine.

## Per-model breakdown

`AIToolDefinition.modelLayout` selects a scanner via `AIModelScanner`:

- `.ollamaManifests` — `OllamaModelScanner` reads manifests and sums referenced
  blob sizes.
- `.lmstudioGGUF` — `LMStudioModelScanner` enumerates `.gguf` files, naming each
  by its path relative to the models root.

## Roadmap

- **More tools:** AnythingLLM and Msty are catalogued; Jan, GPT4All and llama.cpp
  now share the generic `.ggufTree` breakdown. Still to add: ComfyUI, Open WebUI,
  text-generation-webui, KoboldCpp (portable installs with user-chosen paths —
  best served by custom paths below).
- **Settings ▸ AI custom paths:** done — users add arbitrary model folders
  (persisted in UserDefaults); the scanner measures them under a synthetic
  "Custom folders" tool with the GGUF breakdown and location-level cleanup.
- **Config-file overrides:** done for LM Studio — reads `downloadsFolder` from
  `~/.lmstudio/settings.json` as a fallback when no environment override applies.
  Other tools' config files can be added to `AIUsageConfigOverrides`.
- **Safe per-model Ollama removal:** intentionally not implemented. `ollama rm`
  reference-counts shared blobs correctly but permanently deletes (not Trash-
  recoverable), which conflicts with the recoverable-cleanup design. Decision:
  keep location-level Trash cleanup as the only removal path; users who want
  per-model removal can run `ollama rm <model>` themselves.