"""Tests for tools/trailer.py: the edit list and the ffmpeg filter graph."""
from pathlib import Path

import pytest

from tools import trailer

BASE = {
    "video": {"clips": "/clips", "font": "/fonts/title.ttf"},
    "shot": [
        {"clip": "nauvis-1.mp4", "from": 1.0, "to": 7.0},
        {"clip": "nauvis-3.mp4", "from": 0.0, "to": 5.0, "into": "dissolve"},
        {"clip": "nauvis-5.mp4", "from": 2.0, "to": 10.0, "into": "dip"},
    ],
    "title": {"name": "HATTORIO", "line": "A mod for Factorio 2.1", "length": 6.0},
}


def edit(**changes):
    config = {key: (list(value) if isinstance(value, list) else dict(value))
              for key, value in BASE.items()}
    config.update(changes)
    return trailer.Edit.parse(config)


def test_a_transition_overlaps_two_shots():
    # 6 + 5 + 8 seconds of shots and 6 of title, less 3 transitions of 0.5.
    assert edit().length == pytest.approx(25 - 1.5)


def test_each_transition_starts_where_the_shots_before_it_end():
    plan = edit()
    # The second shot starts 0.5 s before the first ends, and so on.
    assert plan.offsets() == pytest.approx([5.5, 10.0, 17.5])


def test_a_cut_is_one_frame_long():
    plan = edit(shot=[
        {"clip": "a.mp4", "from": 0.0, "to": 4.0},
        {"clip": "b.mp4", "from": 0.0, "to": 4.0, "into": "cut"},
    ])
    assert plan.offsets()[0] == pytest.approx(4 - 1 / 60)


def test_the_graph_joins_shots_with_the_right_transitions():
    graph = edit().graph()
    assert "transition=fade:duration=0.5:offset=5.5" in graph
    assert "transition=fadeblack:duration=0.5:offset=10" in graph
    # The title card dips from black.
    assert "transition=fadeblack:duration=0.5:offset=17.5" in graph


def test_a_caption_shows_only_between_its_times_and_fades():
    plan = edit(caption=[{"kind": "story", "text": "No two cells match.", "at": 2.0, "to": 5.0}])
    graph = plan.graph()
    assert "enable='between(t,2,5)'" in graph
    # The text fades in and out over 0.3 s.
    assert "if(lt(t,2.3),(t-2)/0.3" in graph


def test_caption_words_go_through_a_file_not_the_graph(tmp_path):
    plan = edit(caption=[{"kind": "punch", "text": "It's 100%: no 'escape'", "at": 2.0, "to": 4.0}])
    graph = plan.graph(text_dir=tmp_path)
    assert "100%" not in graph
    # ffmpeg reads % as the start of a code, also in a text file.
    assert graph.count("expansion=none") == graph.count("drawtext=")
    assert (tmp_path / "caption-1.txt").read_text() == "IT'S 100%: NO 'ESCAPE'"


def test_a_label_is_set_in_capitals_in_the_lower_left():
    plan = edit(caption=[{"kind": "label", "text": "Crosses bands", "at": 1.0, "to": 3.0}])
    graph = plan.graph()
    assert "x=96" in graph
    assert "drawbox" in graph  # the short orange rule under the label


def test_a_caption_after_the_end_is_refused():
    with pytest.raises(ValueError, match="ends at 30"):
        edit(caption=[{"kind": "story", "text": "x", "at": 28.0, "to": 30.0}])


def test_an_unknown_caption_kind_or_transition_is_refused():
    with pytest.raises(ValueError, match="kind"):
        edit(caption=[{"kind": "shout", "text": "x", "at": 1.0, "to": 2.0}])
    with pytest.raises(ValueError, match="into"):
        edit(shot=[{"clip": "a.mp4", "from": 0.0, "to": 4.0},
                   {"clip": "b.mp4", "from": 0.0, "to": 4.0, "into": "wipe"}])


def test_a_shot_shorter_than_its_transition_is_refused():
    with pytest.raises(ValueError, match="shorter"):
        edit(shot=[{"clip": "a.mp4", "from": 0.0, "to": 4.0},
                   {"clip": "b.mp4", "from": 0.0, "to": 0.4, "into": "dissolve"}])


def test_music_fades_in_and_out_and_meets_the_youtube_level():
    plan = edit(video={"clips": "/clips", "font": "/f.ttf", "music": "/m/track.flac"})
    args = plan.command(Path("/out.mp4"))
    graph = args[args.index("-filter_complex") + 1]
    assert "afade=t=in:d=1" in graph
    assert f"afade=t=out:st={plan.length - 4:g}:d=4" in graph
    assert "loudnorm=I=-14:TP=-1" in graph
    assert "/m/track.flac" in args


def test_without_music_the_trailer_is_silent():
    args = edit().command(Path("/out.mp4"))
    assert "-an" in args
    assert not any(a.startswith("[a") for a in args)


def test_each_shot_reads_only_its_part_of_the_clip():
    args = edit().command(Path("/out.mp4"))
    i = args.index("/clips/nauvis-5.mp4")
    assert args[i - 5:i] == ["-ss", "2", "-t", "8", "-i"]


def test_the_hattorio_edit_list_parses_and_runs_about_90_s():
    import tomllib
    path = Path(__file__).resolve().parents[1] / "trailer" / "hattorio.toml"
    with path.open("rb") as f:
        plan = trailer.Edit.parse(tomllib.load(f))
    assert 80 <= plan.length <= 95
