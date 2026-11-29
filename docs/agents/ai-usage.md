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

- **More tools:** ComfyUI (models + custom_nodes), AnythingLLM, Msty, Open WebUI,
  text-generation-webui, KoboldCpp. Add catalog entries; reuse existing layouts
  or add a new `AIModelLayout` where the on-disk format differs.
- **Jan / GPT4All / llama.cpp breakdown:** they expose `.models` locations but no
  per-model layout yet; add GGUF/manifest scanners as appropriate.
- **Settings ▸ AI custom paths:** let users add arbitrary model directories and
  persist them; feed them into the same override resolution.
- **Config-file overrides:** read tool config (e.g. LM Studio settings) in
  addition to environment variables.
- **Safe per-model Ollama removal:** shell out to `ollama rm <model>` so shared
  blobs are reference-counted correctly, instead of location-level Trash moves.