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
    return {
        "method": method,
        "param_count": param_count,
        "fp32_mb": param_count * 4 / 1_000_000,
        "fp16_mb": param_count * 2 / 1_000_000,
        "int8_mb": param_count / 1_000_000,
        "param_reduction_percent": (1 - param_count / baseline) * 100,
    }


def main():
    parser = ArgumentParser()
    parser.add_argument("--out_csv", default="experiments/representative_mlp/param_counts.csv")
    args = parser.parse_args()

    baseline = 300 * sum(LAYERS.values())
    medium = 1 * (LAYERS["L1"] + LAYERS["L2"]) + 6 * LAYERS["L3"] + 300 * (LAYERS["L4"] + LAYERS["L5"])
    aggressive = 1 * (LAYERS["L1"] + LAYERS["L2"] + LAYERS["L3"]) + 6 * LAYERS["L4"] + 300 * LAYERS["L5"]

    rows = [
        row("baseline", baseline, baseline),
        row("representative_medium", medium, baseline),
        row("representative_aggressive", aggressive, baseline),
    ]
    with open(args.out_csv, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    for item in rows:
        print(
            "{method},{param_count},{fp32_mb:.6f},{fp16_mb:.6f},{int8_mb:.6f},{param_reduction_percent:.6f}".format(
                **item
            )
        )


if __name__ == "__main__":
    main()
