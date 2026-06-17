#!/usr/bin/env python3
"""生成 PersonLibraryGoldenBaseline.json（512 维合成 embedding 对，用于 FAR/FRR 回归）。"""
from __future__ import annotations

import json
import math
from pathlib import Path

DIM = 512
OUT = Path(__file__).resolve().parents[1] / "LocalDouyin/Resources/PersonLibraryGoldenBaseline.json"


def normalized_vector(seed: int) -> list[float]:
    values = [math.sin(seed * 17 + i) * 0.5 + 0.5 for i in range(DIM)]
    norm = math.sqrt(sum(v * v for v in values))
    return [v / norm for v in values]


def perturb(base: list[float], scale: float, seed: int) -> list[float]:
    noise = normalized_vector(seed)
    combined = [a + b * scale for a, b in zip(base, noise)]
    norm = math.sqrt(sum(v * v for v in combined))
    return [v / norm for v in combined]


def main() -> None:
    pairs: list[dict] = []
    pid = 0

    def add(category: str, a: list[float], b: list[float], label: str, note: str) -> None:
        nonlocal pid
        pid += 1
        pairs.append(
            {
                "id": f"golden-{pid:03d}",
                "category": category,
                "label": label,
                "note": note,
                "embeddingA": a,
                "embeddingB": b,
            }
        )

    # 同一人：不同扰动强度（模拟光照/姿态/清晰度）
    for person_seed in range(1, 11):
        base = normalized_vector(person_seed * 100)
        add("same_easy", base, perturb(base, 0.03, person_seed + 1000), "same", "高置信同一人")
        add("same_medium", base, perturb(base, 0.08, person_seed + 2000), "same", "中等难度同一人")
        add("same_hard", base, perturb(base, 0.14, person_seed + 3000), "same", "边界同一人")

    # 不同人：随机远距
    for i in range(20):
        a = normalized_vector(10_000 + i * 3)
        b = normalized_vector(20_000 + i * 7)
        add("different_clear", a, b, "different", "明确不同人")

    # 歧义带：距离可能落在 T_high ~ T_low
    for i in range(10):
        a = normalized_vector(30_000 + i)
        b = perturb(a, 0.22, 40_000 + i)
        add("ambiguous_band", a, b, "different", "歧义带负样本")

    # 侧脸/低光模拟：大扰动但仍是同一人（部分会进 proposed）
    for i in range(5):
        base = normalized_vector(50_000 + i)
        add("same_profile_like", base, perturb(base, 0.18, 60_000 + i), "same", "侧脸模拟")

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(pairs, indent=2), encoding="utf-8")
    same = sum(1 for p in pairs if p["label"] == "same")
    diff = sum(1 for p in pairs if p["label"] == "different")
    print(f"Wrote {OUT} ({len(pairs)} pairs: {same} same, {diff} different)")


if __name__ == "__main__":
    main()
