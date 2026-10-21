"""Turns the frames saved by demo_tour.gd into a GIF, timed as they were captured.

    python interactive-npc/tests/smoke/frames_to_gif.py <frames folder> docs/demo.gif [--width=760]

Needs Pillow (pip install pillow).
"""
import json
import sys
from pathlib import Path

from PIL import Image


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    width = next((int(a.split("=", 1)[1]) for a in sys.argv[1:] if a.startswith("--width=")), 760)
    if len(args) != 2:
        sys.exit(__doc__)
    frames_dir, out = Path(args[0]), Path(args[1])
    times = json.loads((frames_dir / "times.json").read_text())

    frames = []
    kept_times = []
    for i in range(len(times)):
        image = Image.open(frames_dir / f"frame_{i:05d}.png").convert("RGB")
        if not frames and max(image.convert("L").getextrema()) < 20:
            continue  # black frames before the window first draws
        kept_times.append(times[i])
        if image.width != width:
            image = image.resize((width, round(image.height * width / image.width)), Image.LANCZOS)
        frames.append(image)
    # Each frame shows until the next one was captured; the last for a second.
    durations = [max(20, b - a) for a, b in zip(kept_times, kept_times[1:])] + [1000]

    # One shared palette, taken from frames across the whole tour, keeps colors steady.
    sample = Image.new("RGB", (frames[0].width, frames[0].height * 4))
    for k, i in enumerate(range(0, len(frames), max(1, len(frames) // 4))[:4]):
        sample.paste(frames[i], (0, frames[0].height * k))
    palette = sample.quantize(colors=255, method=Image.Quantize.MEDIANCUT)
    paletted = [f.quantize(palette=palette, dither=Image.Dither.NONE) for f in frames]

    out.parent.mkdir(parents=True, exist_ok=True)
    paletted[0].save(out, save_all=True, append_images=paletted[1:], duration=durations, loop=0, optimize=True, disposal=1)
    print(f"{out}: {len(frames)} frames, {sum(durations) / 1000:.1f} s, {out.stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
