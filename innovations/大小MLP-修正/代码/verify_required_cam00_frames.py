from pathlib import Path


ROOT = Path("/root/autodl-tmp/dataset/subject02/subject02")
RANGES = {
    "train_distill_and_near": (0, 979),
    "main_heldout_motion": (1680, 1759),
    "stress_heldout_motion": (2320, 2399),
}


def main():
    ok = True
    for split, (start, end) in RANGES.items():
        expected = end - start + 1
        for kind in ["images", "masks"]:
            missing = []
            for frame_id in range(start, end + 1):
                path = ROOT / kind / "cam00" / f"{frame_id:08d}.jpg"
                if not path.exists():
                    missing.append(frame_id)
            print(f"{split} {kind}/cam00 expected={expected} missing={len(missing)}")
            if missing:
                ok = False
                print("first_missing", missing[:10])
    raise SystemExit(0 if ok else 2)


if __name__ == "__main__":
    main()
