"""Adapt the frozen 0710 training recipe to the two new cameras."""
from pathlib import Path
import json
import subprocess
import sys

RUN = Path(__file__).resolve().parent
RUNTIME = Path("/tmp/avat3r_three_20261105/runtime")
DATA = Path("/root/autodl-tmp/experiment_data")
REFERENCE = RUNTIME / "train_zzr_fixed.py"
SPLITS = (range(1400, 1437), range(1800, 1901))

for suffix in ("0710", "0714", "0716"):
    camera = f"2201{suffix}"
    dataset = DATA / "datasets" / f"avatarrex_zzr_{suffix}"
    checkpoint = DATA / "models" / f"avatarrex_{camera}_20k" / "chkpnt120000.pth"
    assert checkpoint.is_file(), checkpoint
    assert camera in json.loads((dataset / "calibration_full.json").read_text())
    for segment in SPLITS:
        for frame in segment:
            image = dataset / camera / f"{frame:08d}.jpg"
            mask = image.parent / "mask" / "pha" / image.name
            for path in (image, mask):
                assert path.stat().st_size > 0, path
    print("PREFLIGHT_OK", camera, flush=True)

for suffix in ("0714", "0716"):
    camera = f"2201{suffix}"
    folder = RUN / suffix
    folder.mkdir(exist_ok=True)
    source = REFERENCE.read_text()
    replacements = {
        "/tmp/avat3r_three_20261105/zzr_training": str(folder),
        "datasets/avatarrex_22010710": f"datasets/avatarrex_zzr_{suffix}",
        "22010710": camera,
    }
    for before, after in replacements.items():
        assert before in source, before
        source = source.replace(before, after)
    script = folder / "train_fixed.py"
    script.write_text(source)
    args = [sys.executable, str(script), "--width", "128", "--steps", "20000",
            "--render-steps", "3000", "--full-training", "--gate-quantile", "0.10"]
    print("TRAIN_START", camera, flush=True)
    with (folder / "train.log").open("w") as log:
        import os
        env = dict(os.environ, PYTHONPATH=str(RUNTIME), PYTHONUNBUFFERED="1")
        subprocess.run(args, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    print("TRAIN_DONE", camera, flush=True)
