"""Cut a trailer from the showcase clips: shots, captions, a title card, music.

    python3 -m tools.trailer tools/trailer/hattorio.toml
    python3 -m tools.trailer tools/trailer/hattorio.toml --print

The edit list is a TOML file: `tools/trailer/hattorio.toml` is the example,
and its header lists the keys. The tool builds one ffmpeg command. It trims
each shot from its clip and joins the shots with cuts, dissolves or dips to
black. It draws the captions and adds a title card. It fades the music in
and out, at the YouTube loudness of -14 LUFS.

Caption words go to ffmpeg through text files, so no word in a caption can
change the filter graph.
"""
from __future__ import annotations

import argparse
import shlex
import shutil
import subprocess
import sys
import tempfile
import tomllib
from dataclasses import dataclass
from pathlib import Path

FPS = 60
SIZE = (1920, 1080)
FADE = 0.5
CAPTION_FADE = 0.3
MUSIC_IN, MUSIC_OUT = 1.0, 4.0
ORANGE = "0xFF9F1A"
TRANSITIONS = {"cut": "fade", "dissolve": "fade", "dip": "fadeblack"}

# Font size, x, y and case for each kind of caption. A `story` caption tells
# the trailer in short lines. A `label` names one feature in the lower left.
# A `punch` is one or two big words in the middle.
KINDS = {
    "story": (44, "(w-text_w)/2", "h*0.62", str),
    "label": (26, "96", "h-128", str.upper),
    "punch": (120, "(w-text_w)/2", "(h-text_h)/2", str.upper),
}


def _num(value: float) -> str:
    return f"{value:g}"


def _path(value: str | Path) -> str:
    """A path as an ffmpeg filter option: escape the characters that end it."""
    return str(value).replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'")


@dataclass(frozen=True)
class Shot:
    clip: str
    start: float
    end: float
    into: str

    @property
    def length(self) -> float:
        return self.end - self.start

    @property
    def overlap(self) -> float:
        """How long this shot overlaps the one before it."""
        return 1 / FPS if self.into == "cut" else FADE


@dataclass(frozen=True)
class Caption:
    kind: str
    text: str
    at: float
    to: float


@dataclass(frozen=True)
class Edit:
    clips: Path
    font: str
    music: str | None
    shots: tuple[Shot, ...]
    captions: tuple[Caption, ...]
    title: str
    line: str
    title_length: float

    @classmethod
    def parse(cls, config: dict) -> "Edit":
        video = config["video"]
        shots = []
        for i, raw in enumerate(config["shot"]):
            into = raw.get("into", "cut")
            if into not in TRANSITIONS:
                raise ValueError(f"shot {i + 1}: into must be one of {sorted(TRANSITIONS)}")
            shot = Shot(raw["clip"], float(raw["from"]), float(raw["to"]), into)
            if shot.length <= shot.overlap:
                raise ValueError(f"shot {i + 1} is shorter than its transition")
            shots.append(shot)
        title = config["title"]
        edit = cls(
            clips=Path(video["clips"]).expanduser(),
            font=str(Path(video["font"]).expanduser()),
            music=str(Path(video["music"]).expanduser()) if video.get("music") else None,
            shots=tuple(shots),
            captions=tuple(Caption(c["kind"], c["text"], float(c["at"]), float(c["to"]))
                           for c in config.get("caption", [])),
            title=title["name"],
            line=title.get("line", ""),
            title_length=float(title.get("length", 6.0)),
        )
        for i, c in enumerate(edit.captions):
            if c.kind not in KINDS:
                raise ValueError(f"caption {i + 1}: kind must be one of {sorted(KINDS)}")
            if not 0 <= c.at < c.to <= edit.length:
                raise ValueError(f"caption {i + 1} ends at {_num(c.to)}, "
                                 f"but the trailer is {_num(edit.length)} s long")
        return edit

    @property
    def length(self) -> float:
        total = sum(s.length for s in self.shots) + self.title_length
        overlaps = sum(s.overlap for s in self.shots[1:]) + FADE
        return total - overlaps

    def offsets(self) -> list[float]:
        """When each transition starts: between shots, then into the title."""
        out, end = [], self.shots[0].length
        for shot in self.shots[1:]:
            start = end - shot.overlap
            out.append(start)
            end = start + shot.length
        out.append(end - FADE)
        return out

    def _caption(self, i: int, c: Caption, text_dir: Path | None) -> str:
        size, x, y, case = KINDS[c.kind]
        name = f"caption-{i}.txt"
        if text_dir is not None:
            (text_dir / name).write_text(case(c.text))
        a, b = _num(c.at), _num(c.to)
        alpha = (f"if(lt(t,{_num(c.at + CAPTION_FADE)}),(t-{a})/{_num(CAPTION_FADE)},"
                 f"if(gt(t,{_num(c.to - CAPTION_FADE)}),({b}-t)/{_num(CAPTION_FADE)},1))")
        text = _path((text_dir or Path(".")) / name)
        out = (f"drawtext=expansion=none:fontfile='{_path(self.font)}':textfile='{text}':fontsize={size}"
               f":fontcolor=white:shadowcolor=black@0.6:shadowx=2:shadowy=2"
               f":x={x}:y={y}:alpha='{alpha}':enable='between(t,{a},{b})'")
        if c.kind == "label":
            out += (f",drawbox=x=96:y=ih-88:w=40:h=3:color={ORANGE}:t=fill"
                    f":enable='between(t,{a},{b})'")
        return out

    def graph(self, text_dir: Path | None = None) -> str:
        """The ffmpeg filter graph. With `text_dir`, it writes the caption files."""
        w, h = SIZE
        parts = [f"[{i}:v]scale={w}:{h},fps={FPS},format=yuv420p,setpts=PTS-STARTPTS[s{i}]"
                 for i in range(len(self.shots))]
        n = len(self.shots)
        parts.append(f"color=black:s={w}x{h}:r={FPS}:d={_num(self.title_length)},"
                     f"format=yuv420p[s{n}]")
        last = "s0"
        offsets = self.offsets()
        for i, shot in enumerate(self.shots[1:] + (None,), start=1):
            kind = TRANSITIONS[shot.into] if shot else "fadeblack"
            length = shot.overlap if shot else FADE
            parts.append(f"[{last}][s{i}]xfade=transition={kind}:duration={_num(length)}"
                         f":offset={_num(offsets[i - 1])}[j{i}]")
            last = f"j{i}"
        title_at = offsets[-1] + FADE
        draw = [self._caption(i, c, text_dir) for i, c in enumerate(self.captions, start=1)]
        if text_dir is not None:
            (text_dir / "title.txt").write_text(self.title)
            (text_dir / "line.txt").write_text(self.line)
        folder = text_dir or Path(".")
        on = f"enable='gte(t,{_num(title_at)})'"
        draw.append(f"drawtext=expansion=none:fontfile='{_path(self.font)}':textfile='{_path(folder / 'title.txt')}'"
                    f":fontsize=120:fontcolor={ORANGE}:x=(w-text_w)/2:y=(h-text_h)/2-40:{on}")
        draw.append(f"drawtext=expansion=none:fontfile='{_path(self.font)}':textfile='{_path(folder / 'line.txt')}'"
                    f":fontsize=34:fontcolor=white:x=(w-text_w)/2:y=(h/2)+60:{on}")
        parts.append(f"[{last}]" + ",".join(draw) + "[v]")
        if self.music:
            end = self.length - MUSIC_OUT
            parts.append(f"[{n}:a]atrim=0:{_num(self.length)},asetpts=PTS-STARTPTS,"
                         f"afade=t=in:d={_num(MUSIC_IN)},afade=t=out:st={_num(end)}"
                         f":d={_num(MUSIC_OUT)},loudnorm=I=-14:TP=-1[a]")
        return ";".join(parts)

    def command(self, out: Path, text_dir: Path | None = None) -> list[str]:
        args = ["ffmpeg", "-nostdin", "-v", "error", "-y"]
        for shot in self.shots:
            args += ["-ss", _num(shot.start), "-t", _num(shot.length),
                     "-i", str(self.clips / shot.clip)]
        if self.music:
            args += ["-i", self.music]
        args += ["-filter_complex", self.graph(text_dir), "-map", "[v]"]
        args += ["-map", "[a]", "-c:a", "aac", "-b:a", "192k"] if self.music else ["-an"]
        args += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "18",
                 "-pix_fmt", "yuv420p", "-t", _num(self.length), str(out)]
        return args


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("edit", type=Path, help="the edit list, a TOML file")
    parser.add_argument("--out", type=Path, help="the trailer; default: [video] out")
    parser.add_argument("--print", action="store_true",
                        help="print the ffmpeg command, and write no files")
    args = parser.parse_args(argv)
    with args.edit.open("rb") as f:
        config = tomllib.load(f)
    edit = Edit.parse(config)
    out = (args.out or Path(config["video"].get("out", "trailer.mp4"))).expanduser()
    if args.print:
        # The command reads the caption files from the current folder, and
        # this run writes none of them.
        print(shlex.join(edit.command(out)))
        return 0
    missing = [s.clip for s in edit.shots if not (edit.clips / s.clip).is_file()]
    if missing:
        print(f"trailer: missing clips in {edit.clips}: {', '.join(missing)}", file=sys.stderr)
        return 2
    if shutil.which("ffmpeg") is None:
        print("trailer: ffmpeg is missing", file=sys.stderr)
        return 2
    with tempfile.TemporaryDirectory(prefix="trailer-") as tmp:
        command = edit.command(out, Path(tmp))
        print(f"trailer: {len(edit.shots)} shots, {len(edit.captions)} captions, "
              f"{edit.length:.1f} s -> {out}")
        return subprocess.run(command, check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
