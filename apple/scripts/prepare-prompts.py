#!/usr/bin/env python3
"""One-off converter: Data/civitai-prompts/data/prompts.jsonl -> Shared/Resources/prompts.jsonl.

Drops blank prompts, collapses whitespace runs, trims, keeps the original ids.
Usage: python3 scripts/prepare-prompts.py [source.jsonl]
"""
import json, re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent          # apple/
src = Path(sys.argv[1]) if len(sys.argv) > 1 else root.parent.parent / "Data" / "civitai-prompts" / "data" / "prompts.jsonl"
dst = root / "Shared" / "Resources" / "prompts.jsonl"
dst.parent.mkdir(parents=True, exist_ok=True)

kept = skipped = 0
with src.open(encoding="utf-8") as fin, dst.open("w", encoding="utf-8") as fout:
    for line in fin:
        line = line.strip()
        if not line:
            continue
        try:
            row = json.loads(line)
            pid, text = int(row["id"]), re.sub(r"\s+", " ", str(row["prompt"])).strip()
        except (ValueError, KeyError, TypeError):
            skipped += 1
            continue
        if not text:
            skipped += 1
            continue
        fout.write(json.dumps({"id": pid, "prompt": text}, ensure_ascii=False, separators=(",", ":")) + "\n")
        kept += 1
print(f"kept {kept}, skipped {skipped} -> {dst}")
