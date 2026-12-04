#!/usr/bin/env python3
"""Format aggregate-only room benchmark JSON as Markdown."""
import json
from pathlib import Path
import sys

STAGES = ("fluid", "aligned", "final", "finalProtected")


def rule_name(rule):
    if "exact" in rule:
        return f"exact = {rule['exact']} (with or without max)"
    parts = [f"{name} = {rule[key]}" for key, name in (("minimum", "min"), ("maximum", "max")) if key in rule]
    return ", ".join(parts) or "Unconstrained"


def match(voice):
    if not voice.get("overlap"):
        return None
    return max(voice["overlap"], key=voice["overlap"].get)


def qualifies(voice, identity):
    return voice["purity"][identity] > 0.5 and voice["coverage"][identity] > 0.5


def counts(voices):
    mic = [voice for voice in voices if voice["source"] == "mic"]
    system = len(voices) - len(mic)
    supported = {identity for voice in mic if (identity := match(voice)) and qualifies(voice, identity)}
    minor = sum(voice.get("status") == "minor" for voice in mic)
    duplicates = {}
    for voice in mic:
        identity = match(voice)
        if identity and voice["purity"][identity] > 0.5 and voice["coverage"][identity] >= 0.1:
            duplicates[identity] = duplicates.get(identity, 0) + 1
    fragmented = sum(count > 1 for count in duplicates.values())
    result = f"{len(mic)} mic"
    if system:
        result += f", {system} sys"
    if any("overlap" in voice for voice in mic):
        result += f", {len(supported)} matched, {fragmented} fragmented"
    if minor:
        result += f", {minor} minor"
    return result


def detail(voice):
    labels = [voice["source"], f"{voice['seconds']:.1f} s"]
    if voice.get("status"):
        labels.append(voice["status"])
    if "purity" in voice:
        labels += [f"T{key} {100 * purity:.0f}/{100 * voice['coverage'][key]:.0f}%"
                   for key, purity in sorted(voice["purity"].items()) if voice["overlap"][key] > 0]
    return " · ".join(labels)


def tables(data):
    print("| Rule | FluidAudio | Aligned | Final | Final, protected | Merged | Split proposals | Unattributed mic (s) |")
    print("|---|---|---|---|---|---:|---:|---:|")
    for run in data:
        values = [rule_name(run["rule"])] + [counts(run[stage]) for stage in STAGES]
        values += [str(run["merged"]), str(run["splitProposals"]), f"{run['unattributedSeconds']:.1f}"]
        print("| " + " | ".join(values) + " |")
    print("\n<details>\n<summary>Per-voice durations and purity/coverage</summary>\n")
    print("| Rule | Stage | Voices |")
    print("|---|---|---|")
    for run in data:
        for stage in STAGES:
            voices = "<br>".join(f"{i}. {detail(voice)}" for i, voice in enumerate(run[stage], 1))
            print(f"| {rule_name(run['rule'])} | {stage} | {voices or '0'} |")
    print("\n</details>\n")


if __name__ == "__main__":
    tables(json.loads(Path(sys.argv[1]).read_text()))
