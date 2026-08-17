"""Make comparison figures for the fixed mixed-precision experiment."""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


METHODS = ["GT", "baseline", "conservative", "medium", "aggressive"]


def load_panel(experiment_dir: Path, method: str, frame_name: str, width: int = 260) -> Image.Image:
    if method == "GT":
        path = experiment_dir / "renders" / "baseline" / "gt" / frame_name
    else:
        path = experiment_dir / "renders" / method / "result" / frame_name
    img = Image.open(path).convert("RGB")
    scale = width / img.width
    return img.resize((width, int(img.height * scale)), Image.Resampling.LANCZOS)


def make_one(experiment_dir: Path, frame_name: str, out_path: Path) -> None:
    panels = [load_panel(experiment_dir, m, frame_name) for m in METHODS]
    label_h = 32
    gap = 8
    total_w = sum(p.width for p in panels) + gap * (len(panels) - 1)
    total_h = max(p.height for p in panels) + label_h
    canvas = Image.new("RGB", (total_w, total_h), "white")
    draw = ImageDraw.Draw(canvas)
    x = 0
    for method, panel in zip(METHODS, panels):
        draw.text((x + 6, 8), method, fill=(0, 0, 0))
        canvas.paste(panel, (x, label_h))
        x += panel.width + gap
    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)


def main() -> None:
    experiment_dir = Path("/root/autodl-tmp/mmlphuman/mixed_precision_quant_experiment")
    for frame in ["00000000.png", "00000020.png", "00000040.png", "00000060.png"]:
        make_one(experiment_dir, frame, experiment_dir / "figures" / f"comparison_{frame}")


if __name__ == "__main__":
    main()
