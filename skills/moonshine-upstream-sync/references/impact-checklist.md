# Upstream-to-`moonshine-go` Impact Checklist

Use this reference when mapping diffs in `moonshine-ai/moonshine` to concrete files, tests, and `bd` tasks in `moonshine-go`.

## File-by-File Mapping

| Upstream Path (`moonshine-ai/moonshine`) | What to Check | `moonshine-go` Impact |
|---|---|---|
| `core/moonshine-c-api.h` | `MOONSHINE_HEADER_VERSION`, new/changed `struct` fields (watch 64-bit alignment/padding), new `MOONSHINE_EXPORT` functions, new option keys in doc comments | `pkg/moonshine/ctypes.go` (exact byte offsets), `pkg/moonshine/lib.go` (`purego.RegisterLibFunc`), `pkg/moonshine/{stt,tts,embedding}.go`, `pkg/moonshine/errors.go`, `pkg/moonshine/smoke_test.go` |
| `core/moonshine-model-catalog.cpp` | `kStreamingQuantizedDir` (`quantized_YY_MM_DD`), supported STT languages & archs, TTS engine catalog keys | `cmd/moonshine/setup.go`, `cmd/moonshine/models.go`, `BENCHMARKS.md` (re-measure old vs. new quantized pin), `docs/user-guide.md`, `docs/faq.md` |
| `core/moonshine-tts/src/*` | New TTS engines/prefixes (`kokoro_`, `piper_`, `zipvoice_`, `phonon_`), new option keys, changes to `moonshine_get_tts_dependencies` or `moonshine_list_tts_voices` | `cmd/moonshine/tts.go`, `cmd/moonshine/setup.go` (check `setup --tts all` behavior when `ListVoices` returns new engines!), `internal/serve/tts.go`, `pkg/moonshine/bench_native_test.go`, `site/scripts/gen-audio.sh` |
| `core/voice-activity-detector.*` & `core/silero-vad.*` | Per-stream VAD state isolation (#229), `start()` buffer resets (`resize` vs `assign`), `max_segment_sample_count` fade logic | `pkg/moonshine/bench_native_test.go` (`TestConcurrentStreamVADCorruption`), `cmd/moonshine/transcribe.go` (`transcribeAudioSamples` workaround), `internal/serve/`, `docs/hosting.md` |
| `core/moonshine-streaming-model.*` & `core/speculative-realign.h` | Cached encoder graphs, speculative decoding, `max_tokens_per_second`, word alignment/confidence (#230, #247, #251) | `pkg/moonshine/stt.go` & `pkg/serveapi/{line.go,doc.go}` (confidence doc comments), `BENCHMARKS.md` (streaming latency/WER), `cmd/moonshine/transcribe.go` |
| `core/moonshine-c-api.cpp` | Handle-table concurrency (`shared_ptr` #223/#227), option parsing, TTS dependency filtering | `pkg/moonshine/bench_native_test.go` (`TestSharedTranscriberConcurrencyCorrectness`), `cmd/moonshine/setup.go` |
| `core/ort-utils/ort-utils.*` | Execution providers, thread-pool tuning, Windows/macOS/Linux memory arena & symbol visibility | `docs/hardware-acceleration.md`, `cmd/moonshine/lib.go` (`ortProviderOptions`) |
| `core/third-party/onnxruntime/` | Bundled ONNX Runtime version or required operators config | `scripts/build-libmoonshine.sh`, `scripts/check-release-asset.sh` (verify `.so`/`.dylib` version & RPATH) |

## Recurring Upstream Pitfalls (Check Every Sync)

1. **Git Tag Pushed ≠ Release Assets Uploaded:** Upstream often tags `v0.X.Y` days before uploading `moonshine-voice-*.tar.gz` to GitHub Releases. Always check `scripts/check-release-asset.sh linux-x86_64 <tag>` and `linux-arm64 <tag>`.
2. **macOS Prebuilt Archive:** Historically ships static `libmoonshine.a` only (`moonshine-go-hbq` / `moonshine-go-n4jc`), which `purego`/`dlopen` cannot load. Check `scripts/check-release-asset.sh macos-arm64 <tag>` on every release in case upstream starts shipping `libmoonshine.dylib`.
3. **CDN Assets Lagging Behind C++ Support:** New TTS engines or model directories may exist in C++ manifests before files are live on `download.moonshine.ai` or `huggingface.co/moonshine-ai/moonshine-voice-assets`. Always verify with `curl -sI` or an isolated `moonshine --model-dir $(mktemp -d) setup ...`.
4. **`setup --tts all` Side Effects:** `cmd/moonshine/setup.go` calls `moonshine.ListVoices(lang)` for `--tts all`. If upstream changes `ListVoices` to return voices before their catalog JSON is downloaded (e.g. `dev-v0.1.7` for Phonon), verify `setup --tts all` behaves as intended and all listed voices exist on the CDN.
5. **Measured Numbers Only:** Never copy upstream's benchmark percentages into `BENCHMARKS.md` as `moonshine-go` results. Run local interleaved measurements and cite upstream's numbers explicitly as upstream-reported when referencing them.
6. **Git LFS Pointers on Source Builds:** If `make buildlib` fails with compiler errors mentioning `git-lfs.github.com`, run `git lfs pull` inside `~/projects/github/moonshine`.
