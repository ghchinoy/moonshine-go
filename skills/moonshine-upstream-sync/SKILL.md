---
name: moonshine-upstream-sync
description: Check upstream moonshine-ai/moonshine releases, dev-v* branches, C API header drift, prebuilt shared-library assets, CDN model availability, and open PRs/issues, then assess downstream impact on moonshine-go bindings, CLI, sidecar, benchmarks, and docs and file structured bd tasks. Use when running make check-upstream, evaluating a new upstream moonshine tag or dev branch, checking whether a MOONSHINE_RELEASE_TAG bump is safe, or triaging upstream impact on moonshine-go.
compatibility: Requires git, curl, jq, gh (GitHub CLI), and a moonshine-go checkout with scripts/check-upstream.sh and scripts/check-release-asset.sh. Local native verification additionally requires ~/projects/github/moonshine (or MOONSHINE_SRC) and a CMake/C++20 toolchain.
---

# Upstream Moonshine Sync & Impact Check

This skill standardizes how coding agents inspect upstream `moonshine-ai/moonshine` drift, assess concrete impact on `moonshine-go`, verify prebuilt binaries and CDN assets, and translate findings into tracked `bd` tasks.

## 1. Run the automated drift inspector

Always start from the repository root with:

```sh
make check-upstream
```

This runs `scripts/check-upstream.sh`, which:
- Compares `MOONSHINE_RELEASE_TAG` against the latest remote `v*` tag **and** automatically previews the active `dev-v*` branch when the pinned tag already matches the latest release.
- Checks whether a published GitHub Release (not just a git tag) exists and whether `linux-x86_64`, `linux-arm64`, and `macos-arm64` archives are attached.
- Flags any edits to `core/moonshine-c-api.h` (ABI / `MOONSHINE_HEADER_VERSION`) and `core/moonshine-model-catalog.cpp` (model pins, languages, TTS engines/voices).
- Lists open upstream PRs targeting the active `dev-v*` branch and inspects the local `MOONSHINE_SRC` checkout.

To inspect a specific ref or branch explicitly:

```sh
make check-upstream TARGET_REF=dev-v0.1.7
```

## 2. Inspect upstream CHANGELOGS, C API header, and catalog diffs

Fetch the exact patches for the files that drive `moonshine-go` impact:

```sh
TAG=$(tr -d '[:space:]' < MOONSHINE_RELEASE_TAG)
TARGET=dev-v0.1.7   # or the new release tag, e.g. v0.1.7

gh api "repos/moonshine-ai/moonshine/compare/${TAG}...${TARGET}" \
  --jq '.files[] | select(.filename == "CHANGELOGS.md" or .filename == "core/moonshine-c-api.h" or .filename == "core/moonshine-model-catalog.cpp") | "=== " + .filename + " ===\n" + .patch'
```

Also audit recently updated open issues and PRs for crashes, races, or regressions affecting `moonshine-go`:

```sh
gh api "repos/moonshine-ai/moonshine/pulls?state=open&per_page=15" \
  --jq '.[] | {number, title, base: .base.ref, updated_at}'
gh api "repos/moonshine-ai/moonshine/issues?state=open&per_page=15" \
  --jq '.[] | select(.pull_request == null) | {number, title, updated_at}'
```

## 3. Validate prebuilt release assets & CDN availability

Never bump `MOONSHINE_RELEASE_TAG` simply because a git tag exists (`git tag` is often pushed days before GitHub Release binaries are uploaded).

1. **Prebuilt shared libraries** (required for `make fetchlib` and `.github/workflows/release.yml`):
   ```sh
   ./scripts/check-release-asset.sh linux-x86_64 <tag>
   ./scripts/check-release-asset.sh linux-arm64 <tag>
   ./scripts/check-release-asset.sh macos-arm64 <tag>   # check if .dylib replaces static .a (#hbq/#n4jc)
   ```
   Only bump `MOONSHINE_RELEASE_TAG` when `linux-x86_64` and `linux-arm64` PASS (shared `.so` + bundled `libonnxruntime` + portable RPATH).

2. **CDN & Hugging Face model/voice assets** (when a new model pin, language, or TTS engine lands):
   Probe key CDN URLs (`curl -sI https://download.moonshine.ai/...`) and test an isolated `setup` into a temp `--model-dir` so you verify real HTTP 200 downloads rather than assuming publication:
   ```sh
   TMP_DIR=$(mktemp -d)
   ./bin/moonshine --model-dir "$TMP_DIR" setup --arch <arch>
   rm -rf "$TMP_DIR"
   ```

## 4. Map upstream changes to `moonshine-go` impact

Walk the surface-by-surface mapping in [references/impact-checklist.md](references/impact-checklist.md) and classify every upstream change into one of five impact buckets:

| Bucket | Upstream Signal | `moonshine-go` Surfaces Affected | Owner |
|---|---|---|---|
| **C ABI / Bindings** | `core/moonshine-c-api.h` changed, new `MOONSHINE_HEADER_VERSION`, new structs/functions/options | `pkg/moonshine/{ctypes,lib,stt,tts,embedding}.go`, `smoke_test.go` | `moonshine-go-core` |
| **CLI / Model Catalog** | `core/moonshine-model-catalog.cpp`, new languages, new quantized pins, new TTS engine/voices | `cmd/moonshine/{setup,models,transcribe,tts,serve}.go`, `MOONSHINE_RELEASE_TAG` | `moonshine-go-core` |
| **Concurrency / Runtime** | `core/voice-activity-detector.cpp`, `core/silero-vad.cpp`, `core/transcriber.cpp`, `core/ort-utils/` | `internal/serve/`, `internal/session/`, `pkg/moonshine/bench_native_test.go` | `moonshine-go-core` |
| **Performance / Accuracy** | Quantization changes, cached encoder, speculative decoding, ORT threading | `BENCHMARKS.md`, `bench/` (always re-measure; never copy upstream estimates as our measurements) | `moonshine-go-core` |
| **User Docs / Samples / Site** | New languages, TTS engines, lifted caveats, new flags, new charts | `docs/`, `README.md`, `samples/`, `site/`, `skills/` | `moonshine-go-dev` |

## 5. Empirically verify before bumping the pin

When preparing an actual `MOONSHINE_RELEASE_TAG` bump:
1. Sync `~/projects/github/moonshine` to the target release tag (`git fetch upstream --tags && git merge --ff-only upstream/main` + `git lfs pull` if LFS pointers updated).
2. Rebuild native library: `make buildlib MOONSHINE_SRC=~/projects/github/moonshine`.
3. Run quality & regression gates:
   ```sh
   make build && make test && make check-nocgo && make smoke
   MOONSHINE_LIB_DIR=$(pwd)/.moonshine/lib go test -tags native_bench ./pkg/moonshine/... -run '^TestConcurrentStreamVADCorruption$' -v
   ```
4. If model pins or inference hot paths changed, run interleaved before/after timing against cached old vs. new models and record measured numbers in `BENCHMARKS.md`.

## 6. Report & file `bd` tasks

Present a concise impact report grouped by:
1. **Release pin status** (`MOONSHINE_RELEASE_TAG` vs. latest tag & asset readiness).
2. **Confirmed changes on `dev-v*`** with concrete `moonshine-go` impact.
3. **Open upstream PRs/issues** relevant to open `moonshine-go` beads.
4. **CDN / Hugging Face asset status** (if any previously 404 assets went live).

Then update `bd` with `export BD_IGNORE_SCHEMA_SKEW=1 BEADS_ACTOR=moonshine-go-core`:
- Update existing tracking issues when upstream PRs/fixes appear.
- Create new tasks under the active upstream sync epic for Core work (`--assignee moonshine-go-core`) and separate docs/samples/site tasks for DevRel (`--assignee moonshine-go-dev`), linking discovered work with `discovered-from:<parent-id>`.
- Export `.beads/issues.jsonl` (`bd export -o .beads/issues.jsonl`).
