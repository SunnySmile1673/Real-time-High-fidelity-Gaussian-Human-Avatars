import csv
from argparse import ArgumentParser


LAYERS = {
    "L1": 63 * 512 + 512,
    "L2": 512 * 256 + 256,
    "L3": 256 * 256 + 256,
    "L4": 256 * 256 + 256,
    "L5": 256 * 30 + 30,
}


def row(method, param_count, baseline):
    fp32_mb = param_count * 4 / 1_000_000
    fp16_mb = param_count * 2 / 1_000_000
    int8_mb = param_count / 1_000_000
    return {
        "method": method,
        "param_count": param_count,
        "fp32_mb": fp32_mb,
        "fp16_mb": fp16_mb,
        "int8_mb": int8_mb,
        "fp32_mb_s_60fps": fp32_mb * 60,
        "fp16_mb_s_60fps": fp16_mb * 60,
        "int8_mb_s_60fps": int8_mb * 60,
        "param_reduction_percent": (1 - param_count / baseline) * 100,
    }


def main():
    parser = ArgumentParser()
    parser.add_argument("--out_csv", default="experiments/representative_selection/selection_resources.csv")
    args = parser.parse_args()

    baseline = 300 * sum(LAYERS.values())
    medium = LAYERS["L1"] + LAYERS["L2"] + 6 * LAYERS["L3"] + 300 * (LAYERS["L4"] + LAYERS["L5"])
    aggressive = LAYERS["L1"] + LAYERS["L2"] + LAYERS["L3"] + 6 * LAYERS["L4"] + 300 * LAYERS["L5"]

    rows = [row("baseline", baseline, baseline)]
    for selection in ["spatial", "mean", "medoid"]:
        rows.append(row(f"{selection}_medium", medium, baseline))
        rows.append(row(f"{selection}_aggressive", aggressive, baseline))

    with open(args.out_csv, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    for item in rows:
        print(item)


if __name__ == "__main__":
    main()
