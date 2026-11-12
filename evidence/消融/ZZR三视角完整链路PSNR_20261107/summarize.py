"""Verify and summarize the three completed paired runs."""
import csv
import json
import math
from pathlib import Path
import statistics
import zipfile

ROOT = Path(__file__).resolve().parent
SPLITS = {"validation": list(range(1400, 1437)), "development_test": list(range(1800, 1901))}
summary, all_rows = [], []
checkpoint_hashes = set()

for suffix in ("0710", "0714", "0716"):
    folder = ROOT / suffix
    run = json.loads((folder / "result.json").read_text(encoding="utf-8"))
    rows = run["rows"]
    assert run["camera"] == f"2201{suffix}" and run["resolution"] == [1280, 720]
    assert run["iteration"] == 120000 and run["gaussians"] == 20000
    assert len(rows) == 138 and len(run["gt_sha256"]) == 138
    assert run["checkpoint_sha256"] == run["student_protocol"]["asset_sha256"]
    assert run["student_protocol"]["gate_training_quantile"] == 0.10
    assert all(run["student_protocol"][key] == steps for key, steps in (
        ("field_steps", 20000), ("gate_steps", 2000), ("render_steps", 3000)))
    checkpoint_hashes.add(run["checkpoint_sha256"])
    for row in rows:
        for label in ("baseline", "ours"):
            recomputed = -10 * math.log10(row[f"{label}_mse"])
            assert math.isclose(recomputed, row[f"{label}_psnr"], rel_tol=0, abs_tol=1e-10)
        assert math.isclose(row["drop_db"], row["baseline_psnr"] - row["ours_psnr"], rel_tol=0, abs_tol=1e-10)
        assert len(run["gt_sha256"][str(row["frame"])]) == 2
        all_rows.append(row)
    for split, frames in SPLITS.items():
        paired = [row for row in rows if row["split"] == split]
        assert [row["frame"] for row in paired] == frames
        baseline = statistics.mean(row["baseline_psnr"] for row in paired)
        ours = statistics.mean(row["ours_psnr"] for row in paired)
        summary.append(dict(model=f"AvatarReX-ZZR-{suffix}", camera=run["camera"], split=split, frames=len(paired),
                            baseline_psnr_db=baseline, ours_psnr_db=ours, psnr_drop_db=baseline - ours))

assert len(checkpoint_hashes) == 3
main = [row for row in summary if row["split"] == "development_test"]
previous = (33.117125758463075, 30.683703188757814)
reference_delta = [main[0][key] - old for key, old in zip(("baseline_psnr_db", "ours_psnr_db"), previous)]
verification = dict(paired_frames=len(all_rows), psnr_and_drop_recomputed=True, exact_frame_coverage=True,
                    checkpoint_and_student_matched=True, reference_0710_delta_db=reference_delta)

for name, rows in (("PSNR汇总.csv", summary), ("逐帧PSNR.csv", all_rows)):
    with (ROOT / name).open("w", encoding="utf-8-sig", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=rows[0])
        writer.writeheader()
        writer.writerows(rows)
(ROOT / "复核结果.json").write_text(json.dumps(verification, ensure_ascii=False, indent=2), encoding="utf-8")
with zipfile.ZipFile(ROOT / "PSNR结果与复核资料.zip", "w", zipfile.ZIP_DEFLATED) as archive:
    for name in ("PSNR汇总.csv", "逐帧PSNR.csv", "复核结果.json", "evaluate_zzr.py", "train_students.py",
                 "run_new_evals.sh", "summarize.py", "train_queue.log", "eval_queue.log"):
        archive.write(ROOT / name, name)
    for suffix in ("0710", "0714", "0716"):
        log = f"eval_{suffix}.log"
        archive.write(ROOT / log, log)
        for file in (ROOT / suffix).rglob("*"):
            if file.is_file():
                archive.write(file, file.relative_to(ROOT))
print(json.dumps(dict(test=main, verification=verification), ensure_ascii=False, indent=2))
