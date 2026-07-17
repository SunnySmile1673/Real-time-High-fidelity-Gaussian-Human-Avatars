"""Make simple visual comparison figures for the codebook experiment.

This script reads rendered images that already exist:

- ground truth, the real target picture
- baseline, the original checkpoint render
- sh_only, only SH basis replaced by codebook reconstruction
- sh_opacity, SH plus opacity replaced
- sh_opacity_scaling, SH plus opacity plus scaling replaced

Then it puts them side by side in one PNG.  It is like laying several printed
photos on a table so a person can compare them with their eyes.
"""

from __future__ import annotations

from pathlib import Path
from typing import List

from PIL import Image, ImageDraw, ImageFont


METHODS = [
    ("gt", "Ground Truth"),
    ("baseline", "Baseline"),
    ("sh_only", "SH only"),
    ("sh_opacity", "SH + opacity"),
    ("sh_opacity_scaling", "SH + opacity + scaling"),
]


def load_image(experiment_dir: Path, method: str, frame_name: str) -> Image.Image:
    """Open one image from the render folders."""
    if method == "gt":
        path = experiment_dir / "renders" / "baseline" / "gt" / frame_name
    else:
        path = experiment_dir / "renders" / method / "result" / frame_name
    return Image.open(path).convert("RGB")


def make_one_figure(experiment_dir: Path, frame_name: str, out_path: Path) -> None:
    """Create one horizontal comparison figure."""
    images: List[Image.Image] = [load_image(experiment_dir, method, frame_name) for method, _ in METHODS]

    # Big render frames are too large for a quick report image, so shrink each
    # panel to a fixed width.  The original render PNG files remain untouched.
    panel_width = 320
    resized = []
    for image in images:
        scale = panel_width / image.width
        panel_height = int(image.height * scale)
        resized.append(image.resize((panel_width, panel_height), Image.Resampling.LANCZOS))

    label_height = 34
    gap = 8
    width = len(resized) * panel_width + (len(resized) - 1) * gap
    height = max(img.height for img in resized) + label_height
    canvas = Image.new("RGB", (width, height), "white")
    draw = ImageDraw.Draw(canvas)
    font = ImageFont.load_default()

    x = 0
    for image, (_, label) in zip(resized, METHODS):
        canvas.paste(image, (x, label_height))
        draw.text((x + 8, 10), label, fill=(0, 0, 0), font=font)
        x += panel_width + gap

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)


def main() -> None:
    experiment_dir = Path("/root/autodl-tmp/mmlphuman/codebook_experiment")
    out_dir = experiment_dir / "figures"
    for frame_name in ["00000000.png", "00000020.png", "00000040.png", "00000060.png"]:
        make_one_figure(experiment_dir, frame_name, out_dir / f"comparison_{frame_name}")


if __name__ == "__main__":
    main()

