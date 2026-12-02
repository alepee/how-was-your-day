# Microphone-only room diarization benchmark

Measured on 2026-12-02 with FluidAudio 0.17.7 (Community-1, exclusive turns), Apple SpeechAnalyzer in `fr-FR`, and macOS 27.2.1 on Apple Silicon. One ASR pass supplies the same timed words to every rule within each case. Each rule also clusters the same in-memory segmentation and embeddings. The aggregate JSON was identical to a run that prepared those inputs separately for each rule. The pipeline uses normal word alignment and voice post-processing, including the 0.75 duplicate threshold. Recognition from voice memory is disabled.

## Reproduce

Run the following commands from the repository root on macOS with the five voices selected in `generate.py` and French SpeechAnalyzer assets available.

```sh
HWYD_APP_OUTPUT='build/spike/How Was Your Day.app' make build-adhoc
python3 benchmarks/diarization/2026-12-02-room-synthetic/generate.py build/spike/fixtures
bash benchmarks/diarization/2026-12-02-room-synthetic/run.sh
for case_name in room control overestimate; do
  python3 benchmarks/diarization/2026-12-02-room-synthetic/tables.py "build/spike/$case_name.json"
done
```

The runner installs the diarization models into `build/spike/models/diarization` if needed. Audio, model files and aggregate JSON stay under `build/spike`. The two-voice control uses the microphone projection of the utterances and ordering in `scripts/test-diarization.sh`. The overestimate case reuses the control waveform and supplies N = 6.

The room fixture has five macOS `say` voices and 25 non-overlapping turns of 3.69–5.16 s over 140.874 s. One voice is unprocessed and the others have fixed, position-specific synthetic impulse responses and RMS reductions of 15, 17, 18 and 20 dB relative to their dry utterances. The annotated intervals include synthesis padding and reverberation tails. The random order and impulse responses are seeded. A second generation on the same host produced byte-identical WAV and annotation files. macOS voice assets can vary across installations. The measured SHA-256 digests are `dd3dcdd5e65bc6760d03e3f0fd150920edda2455d3b80206f8adc3ab96a1a31a` (room) and `0c0b22c3f9a386af419ddfbaeb8b0ceaba837442dec7f104a40feb59ed34e0d6` (control, 56.366 s).

## Scoring

Voice duration is the union of a voice's time intervals. Purity is the overlap with each truth voice divided by the predicted voice's duration. Coverage is the same overlap divided by the corresponding truth voice's annotated duration. In the detail tables, `T2 52/93%` means 52% purity and 93% coverage for annotated speaker 2. A truth voice counts as matched when the dominant overlap of a predicted voice exceeds 50% purity and 50% coverage. Fragmentation counts truth voices with two or more predicted voices that each have more than 50% purity and at least 10% coverage. These thresholds are benchmark definitions. Raw hypothesis count, match count, fragmentation and minor status are reported separately.

“Final, protected” skips microphone duplicate merges when that rule changes the raw microphone turns relative to the unconstrained run. FluidAudio supplies no per-voice reclustering marker. The diagnostic applies the protection to the re-clustered microphone partition as a whole, leaving echo handling, split proposals and minor classification enabled. The exact count overrides min/max in FluidAudio, so the exact row covers both max settings. Split proposals do not change voice assignments in the final transcript without user action.

## Result

**Acceptance criterion not reproduced.** The unconstrained room baseline produced three final microphone labels, with two truth voices matched. Its third label combined two distant voices at 40% and 39% purity. With `min = 5`, the final transcript matched all five truth voices. With `min = 4`, it matched three of four labels. Setting `max = 7` did not change these measurements. The two-voice control retained two matched voices for every rule.

On the same two-voice input with N = 6, every lower bound or exact count produced four labels at alignment. Standard post-processing merged two duplicate labels and restored two matched voices without measured fragmentation. With duplicate protection those four labels persisted, fragmenting one truth voice for `min = 6` and the exact count, and both truth voices for `min = 5`. For `min = 6` and the exact count, 1.1 s of microphone transcript remained unattributed even after merging. No room candidate invoked a duplicate merge, split proposal, or minor label.

Keep the standard merge. If a candidate goes into a follow-up benchmark with a two-label baseline, test `min = N, max = N + 2` first. It returned five matched voices here and used the documented upper bound. The exact count offered no observed gain and overrides the ceiling. This one fixture leaves the product rule unvalidated.

## Room, five truth voices, N = 5

| Rule | FluidAudio | Aligned | Final | Final, protected | Merged | Split proposals | Unattributed mic (s) |
|---|---|---|---|---|---:|---:|---:|
| Unconstrained | 3 mic, 2 matched, 0 fragmented | 3 mic, 2 matched, 0 fragmented | 3 mic, 2 matched, 0 fragmented | 3 mic, 2 matched, 0 fragmented | 0 | 0 | 1.6 |
| max = 7 | 3 mic, 2 matched, 0 fragmented | 3 mic, 2 matched, 0 fragmented | 3 mic, 2 matched, 0 fragmented | 3 mic, 2 matched, 0 fragmented | 0 | 0 | 1.6 |
| min = 5 | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 5, max = 7 | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 4 | 4 mic, 3 matched, 0 fragmented | 4 mic, 3 matched, 0 fragmented | 4 mic, 3 matched, 0 fragmented | 4 mic, 3 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 4, max = 7 | 4 mic, 3 matched, 0 fragmented | 4 mic, 3 matched, 0 fragmented | 4 mic, 3 matched, 0 fragmented | 4 mic, 3 matched, 0 fragmented | 0 | 0 | 0.0 |
| exact = 5 (with or without max) | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 5 mic, 5 matched, 0 fragmented | 0 | 0 | 0.0 |

<details>
<summary>Per-voice durations and purity/coverage</summary>

| Rule | Stage | Voices |
|---|---|---|
| Unconstrained | fluid | 1. mic · 21.0 s · T1 99/96%<br>2. mic · 33.3 s · T2 59/88% · T4 39/55%<br>3. mic · 45.6 s · T3 43/82% · T4 10/20% · T5 44/84% |
| Unconstrained | aligned | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 40.2 s · T2 52/93% · T4 37/63% · T5 1/2%<br>3. mic · 56.3 s · T2 0/1% · T3 40/94% · T4 11/25% · T5 39/92% |
| Unconstrained | final | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 40.2 s · T2 52/93% · T4 37/63% · T5 1/2%<br>3. mic · 56.3 s · T2 0/1% · T3 40/94% · T4 11/25% · T5 39/92% |
| Unconstrained | finalProtected | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 40.2 s · T2 52/93% · T4 37/63% · T5 1/2%<br>3. mic · 56.3 s · T2 0/1% · T3 40/94% · T4 11/25% · T5 39/92% |
| max = 7 | fluid | 1. mic · 21.0 s · T1 99/96%<br>2. mic · 33.3 s · T2 59/88% · T4 39/55%<br>3. mic · 45.6 s · T3 43/82% · T4 10/20% · T5 44/84% |
| max = 7 | aligned | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 40.2 s · T2 52/93% · T4 37/63% · T5 1/2%<br>3. mic · 56.3 s · T2 0/1% · T3 40/94% · T4 11/25% · T5 39/92% |
| max = 7 | final | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 40.2 s · T2 52/93% · T4 37/63% · T5 1/2%<br>3. mic · 56.3 s · T2 0/1% · T3 40/94% · T4 11/25% · T5 39/92% |
| max = 7 | finalProtected | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 40.2 s · T2 52/93% · T4 37/63% · T5 1/2%<br>3. mic · 56.3 s · T2 0/1% · T3 40/94% · T4 11/25% · T5 39/92% |
| min = 5 | fluid | 1. mic · 20.2 s · T3 97/82%<br>2. mic · 21.0 s · T1 99/96%<br>3. mic · 19.9 s · T2 99/88%<br>4. mic · 20.3 s · T4 98/83%<br>5. mic · 20.5 s · T5 97/84% |
| min = 5 | aligned | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| min = 5 | final | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| min = 5 | finalProtected | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| min = 5, max = 7 | fluid | 1. mic · 20.2 s · T3 97/82%<br>2. mic · 21.0 s · T1 99/96%<br>3. mic · 19.9 s · T2 99/88%<br>4. mic · 20.3 s · T4 98/83%<br>5. mic · 20.5 s · T5 97/84% |
| min = 5, max = 7 | aligned | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| min = 5, max = 7 | final | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| min = 5, max = 7 | finalProtected | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| min = 4 | fluid | 1. mic · 19.9 s · T2 99/88%<br>2. mic · 21.0 s · T1 99/96%<br>3. mic · 20.3 s · T4 98/83%<br>4. mic · 40.7 s · T3 48/82% · T5 49/84% |
| min = 4 | aligned | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 49.4 s · T3 46/94% · T4 1/2% · T5 44/92%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2% |
| min = 4 | final | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 49.4 s · T3 46/94% · T4 1/2% · T5 44/92%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2% |
| min = 4 | finalProtected | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 49.4 s · T3 46/94% · T4 1/2% · T5 44/92%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2% |
| min = 4, max = 7 | fluid | 1. mic · 19.9 s · T2 99/88%<br>2. mic · 21.0 s · T1 99/96%<br>3. mic · 20.3 s · T4 98/83%<br>4. mic · 40.7 s · T3 48/82% · T5 49/84% |
| min = 4, max = 7 | aligned | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 49.4 s · T3 46/94% · T4 1/2% · T5 44/92%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2% |
| min = 4, max = 7 | final | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 49.4 s · T3 46/94% · T4 1/2% · T5 44/92%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2% |
| min = 4, max = 7 | finalProtected | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 49.4 s · T3 46/94% · T4 1/2% · T5 44/92%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2% |
| exact = 5 (with or without max) | fluid | 1. mic · 20.2 s · T3 97/82%<br>2. mic · 21.0 s · T1 99/96%<br>3. mic · 19.9 s · T2 99/88%<br>4. mic · 20.3 s · T4 98/83%<br>5. mic · 20.5 s · T5 97/84% |
| exact = 5 (with or without max) | aligned | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| exact = 5 (with or without max) | final | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |
| exact = 5 (with or without max) | finalProtected | 1. mic · 26.2 s · T1 83/99% · T3 1/2% · T4 1/2% · T5 1/2%<br>2. mic · 23.9 s · T2 87/93% · T4 2/2%<br>3. mic · 24.7 s · T3 1/1% · T4 2/2% · T5 88/91%<br>4. mic · 24.8 s · T2 1/1% · T4 88/91% · T5 2/2%<br>5. mic · 24.7 s · T3 90/93% · T5 1/1% |

</details>

## Two-voice control, N = 2

| Rule | FluidAudio | Aligned | Final | Final, protected | Merged | Split proposals | Unattributed mic (s) |
|---|---|---|---|---|---:|---:|---:|
| Unconstrained | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| max = 4 | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 2 | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 2, max = 4 | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 1 | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 1, max = 4 | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| exact = 2 (with or without max) | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |

<details>
<summary>Per-voice durations and purity/coverage</summary>

| Rule | Stage | Voices |
|---|---|---|
| Unconstrained | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| Unconstrained | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| Unconstrained | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| Unconstrained | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| max = 4 | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| max = 4 | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| max = 4 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| max = 4 | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 2 | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| min = 2 | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 2 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 2 | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 2, max = 4 | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| min = 2, max = 4 | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 2, max = 4 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 2, max = 4 | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 1 | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| min = 1 | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 1 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 1 | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 1, max = 4 | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| min = 1, max = 4 | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 1, max = 4 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 1, max = 4 | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| exact = 2 (with or without max) | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| exact = 2 (with or without max) | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| exact = 2 (with or without max) | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| exact = 2 (with or without max) | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |

</details>

## Overestimate, two truth voices, N = 6

| Rule | FluidAudio | Aligned | Final | Final, protected | Merged | Split proposals | Unattributed mic (s) |
|---|---|---|---|---|---:|---:|---:|
| Unconstrained | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| max = 8 | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 2 mic, 2 matched, 0 fragmented | 0 | 0 | 0.0 |
| min = 6 | 4 mic, 1 matched, 1 fragmented | 4 mic, 2 matched, 1 fragmented | 2 mic, 2 matched, 0 fragmented | 4 mic, 2 matched, 1 fragmented | 2 | 0 | 1.1 |
| min = 6, max = 8 | 4 mic, 1 matched, 1 fragmented | 4 mic, 2 matched, 1 fragmented | 2 mic, 2 matched, 0 fragmented | 4 mic, 2 matched, 1 fragmented | 2 | 0 | 1.1 |
| min = 5 | 4 mic, 2 matched, 2 fragmented | 4 mic, 2 matched, 2 fragmented | 2 mic, 2 matched, 0 fragmented | 4 mic, 2 matched, 2 fragmented | 2 | 0 | 0.0 |
| min = 5, max = 8 | 4 mic, 2 matched, 2 fragmented | 4 mic, 2 matched, 2 fragmented | 2 mic, 2 matched, 0 fragmented | 4 mic, 2 matched, 2 fragmented | 2 | 0 | 0.0 |
| exact = 6 (with or without max) | 4 mic, 1 matched, 1 fragmented | 4 mic, 2 matched, 1 fragmented | 2 mic, 2 matched, 0 fragmented | 4 mic, 2 matched, 1 fragmented | 2 | 0 | 1.1 |

<details>
<summary>Per-voice durations and purity/coverage</summary>

| Rule | Stage | Voices |
|---|---|---|
| Unconstrained | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| Unconstrained | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| Unconstrained | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| Unconstrained | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| max = 8 | fluid | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.1 s · T2 99/98% |
| max = 8 | aligned | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| max = 8 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| max = 8 | finalProtected | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 6 | fluid | 1. mic · 13.9 s · T1 100/50%<br>2. mic · 1.2 s · T2 100/5%<br>3. mic · 22.0 s · T2 99/90%<br>4. mic · 13.9 s · T1 100/49% |
| min = 6 | aligned | 1. mic · 13.6 s · T1 100/49%<br>2. mic · 14.2 s · T1 99/50%<br>3. mic · 21.8 s · T2 100/89%<br>4. mic · 1.5 s · T2 95/6% |
| min = 6 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 23.3 s · T2 100/95% |
| min = 6 | finalProtected | 1. mic · 13.6 s · T1 100/49%<br>2. mic · 14.2 s · T1 99/50%<br>3. mic · 21.8 s · T2 100/89%<br>4. mic · 1.5 s · T2 95/6% |
| min = 6, max = 8 | fluid | 1. mic · 13.9 s · T1 100/50%<br>2. mic · 1.2 s · T2 100/5%<br>3. mic · 22.0 s · T2 99/90%<br>4. mic · 13.9 s · T1 100/49% |
| min = 6, max = 8 | aligned | 1. mic · 13.6 s · T1 100/49%<br>2. mic · 14.2 s · T1 99/50%<br>3. mic · 21.8 s · T2 100/89%<br>4. mic · 1.5 s · T2 95/6% |
| min = 6, max = 8 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 23.3 s · T2 100/95% |
| min = 6, max = 8 | finalProtected | 1. mic · 13.6 s · T1 100/49%<br>2. mic · 14.2 s · T1 99/50%<br>3. mic · 21.8 s · T2 100/89%<br>4. mic · 1.5 s · T2 95/6% |
| min = 5 | fluid | 1. mic · 2.8 s · T2 95/11%<br>2. mic · 15.9 s · T1 100/57%<br>3. mic · 20.5 s · T2 100/84%<br>4. mic · 11.9 s · T1 100/43% |
| min = 5 | aligned | 1. mic · 15.7 s · T1 100/56%<br>2. mic · 12.1 s · T1 99/43%<br>3. mic · 2.6 s · T2 100/11%<br>4. mic · 21.8 s · T2 100/89% |
| min = 5 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 5 | finalProtected | 1. mic · 15.7 s · T1 100/56%<br>2. mic · 12.1 s · T1 99/43%<br>3. mic · 2.6 s · T2 100/11%<br>4. mic · 21.8 s · T2 100/89% |
| min = 5, max = 8 | fluid | 1. mic · 2.8 s · T2 95/11%<br>2. mic · 15.9 s · T1 100/57%<br>3. mic · 20.5 s · T2 100/84%<br>4. mic · 11.9 s · T1 100/43% |
| min = 5, max = 8 | aligned | 1. mic · 15.7 s · T1 100/56%<br>2. mic · 12.1 s · T1 99/43%<br>3. mic · 2.6 s · T2 100/11%<br>4. mic · 21.8 s · T2 100/89% |
| min = 5, max = 8 | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 24.4 s · T2 100/100% |
| min = 5, max = 8 | finalProtected | 1. mic · 15.7 s · T1 100/56%<br>2. mic · 12.1 s · T1 99/43%<br>3. mic · 2.6 s · T2 100/11%<br>4. mic · 21.8 s · T2 100/89% |
| exact = 6 (with or without max) | fluid | 1. mic · 13.9 s · T1 100/50%<br>2. mic · 1.2 s · T2 100/5%<br>3. mic · 22.0 s · T2 99/90%<br>4. mic · 13.9 s · T1 100/49% |
| exact = 6 (with or without max) | aligned | 1. mic · 13.6 s · T1 100/49%<br>2. mic · 14.2 s · T1 99/50%<br>3. mic · 21.8 s · T2 100/89%<br>4. mic · 1.5 s · T2 95/6% |
| exact = 6 (with or without max) | final | 1. mic · 27.8 s · T1 100/99%<br>2. mic · 23.3 s · T2 100/95% |
| exact = 6 (with or without max) | finalProtected | 1. mic · 13.6 s · T1 100/49%<br>2. mic · 14.2 s · T1 99/50%<br>3. mic · 21.8 s · T2 100/89%<br>4. mic · 1.5 s · T2 95/6% |

</details>
