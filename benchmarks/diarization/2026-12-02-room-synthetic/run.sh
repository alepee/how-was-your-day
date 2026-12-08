#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
fixture_script=benchmarks/diarization/2026-12-02-room-synthetic/generate.py
workspace=build/spike
pipeline="$workspace/How Was Your Day.app/Contents/Helpers/hwyd-pipeline"
export HWYD_SECRET_VAULT=memory

if [[ ! -s "$workspace/fixtures/room.wav" || ! -s "$workspace/fixtures/control.wav" ]]; then
    python3 "$fixture_script" "$workspace/fixtures"
fi
if [[ "$("$pipeline" diarizer-status "$workspace")" != '{"installed":true}' ]]; then
    "$pipeline" install-diarizer "$workspace"
fi
"$pipeline" room-speaker-benchmark "$workspace" "$workspace/fixtures/room.json" "$workspace/room.json" 5
"$pipeline" room-speaker-benchmark "$workspace" "$workspace/fixtures/control.json" "$workspace/control.json" 2
"$pipeline" room-speaker-benchmark "$workspace" "$workspace/fixtures/control.json" "$workspace/overestimate.json" 6
