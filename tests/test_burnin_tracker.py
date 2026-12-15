"""Tests for following the text of a burn-in box through a video, with a pretend OCR engine."""

import pytest

numpy = pytest.importorskip('numpy')
pytest.importorskip('cv2')

import sys  # noqa: E402

import copy_file_list  # noqa: E402
from burnin_helpers import (FRAME_HEIGHT, FRAME_WIDTH, FakeEngine, FakeReader, draw_frame,  # noqa: E402
                            thirteen_name_fields)
from burnin_ocr import scanner  # noqa: E402
from burnin_ocr.regions import Box  # noqa: E402
from burnin_ocr.tracker import BoxTracker  # noqa: E402
from conftest import read_file, write_file  # noqa: E402

NAME_POSITION = (40, 30)
WHOLE_FRAME = Box(0, 0, 1, 1)


def track(frames, engine, box=WHOLE_FRAME):
    """Run a tracker over frames and return it."""
    tracker = BoxTracker(box, 1, engine)
    for frame_index, frame in enumerate(frames):
        tracker.process(frame_index, frame)
    return tracker


def shots(names, frames_per_shot, background=None):
    """Frames showing each name in turn."""
    return [draw_frame({NAME_POSITION: name}, background) for name in names for _ in range(frames_per_shot)]


def seen(sightings):
    """Sightings as {name: (first_frame, frames_seen)}."""
    return {sighting.name: (sighting.first_frame, sighting.frames_seen) for sighting in sightings}


def test_reads_only_when_the_name_changes():
    names = ['A001_C001.mov', 'A001_C002.mov']
    engine = FakeEngine(names)

    tracker = track(shots(names, 30), engine)

    accepted, rejected = tracker.sightings()
    assert seen(accepted) == {'A001_C001.mov': (0, 30), 'A001_C002.mov': (30, 30)}
    assert rejected == []
    # The lines of text are only looked for when the text is new
    assert engine.find_calls == 2
    assert tracker.read_count < 15


def test_picture_moving_behind_the_text_adds_no_names():
    names = ['A001_C001.mov', 'B002_C014_take3.mov']
    engine = FakeEngine(names)
    frames = []
    for frame_index in range(80):
        # A bright bar sweeping across the frame, behind the text
        picture = numpy.zeros((FRAME_HEIGHT, FRAME_WIDTH, 3), dtype=numpy.uint8)
        bar = (frame_index * 23) % FRAME_WIDTH
        picture[:, bar:bar + 60] = 230
        frames.append(draw_frame({NAME_POSITION: names[frame_index // 40]}, picture))

    tracker = track(frames, engine)

    accepted, rejected = tracker.sightings()
    # The new name is still caught on its first frame
    assert seen(accepted) == {'A001_C001.mov': (0, 40), 'B002_C014_take3.mov': (40, 40)}
    assert rejected == []
    assert tracker.read_count < 40


def test_running_timecode_in_the_box_is_ignored():
    name = 'A001_C001.mov'
    timecodes = [f"01:00:00:{frame:02d}" for frame in range(24)]
    engine = FakeEngine([name] + timecodes)
    frames = [draw_frame({NAME_POSITION: name, (360, 30): timecodes[frame % 24]}) for frame in range(60)]

    tracker = track(frames, engine)

    accepted, rejected = tracker.sightings()
    assert seen(accepted) == {name: (0, 60)}
    assert rejected == []
    assert tracker.read_count < 15


def test_text_that_never_settles_is_rejected():
    counters = [f"F{frame:03d}" for frame in range(30)]
    engine = FakeEngine(counters)

    tracker = track([draw_frame({NAME_POSITION: counter}) for counter in counters], engine)

    accepted, rejected = tracker.sightings()
    assert accepted == []
    assert len(rejected) == 30


def test_spellings_ocr_cannot_tell_apart_count_as_one_name():
    flips = iter(range(1000))
    engine = FakeEngine(['MVI_0O1l.MXF'],
                        misread=lambda text: text if next(flips) % 2 else 'MVI_0O1I.MXF')

    tracker = track(shots(['MVI_0O1l.MXF'], 40), engine)

    accepted, rejected = tracker.sightings()
    assert sorted(sighting.name for sighting in accepted) == ['MVI_0O1I.MXF', 'MVI_0O1l.MXF']
    assert rejected == []
    # The flipping spelling is not mistaken for a stream of new names
    assert tracker.read_count < 12


def test_name_on_screen_for_three_frames_is_caught():
    engine = FakeEngine(['A001_C001.mov', 'FLASH_01.mov', 'BLINK_01.mov'])
    frames = (shots(['A001_C001.mov'], 20) + shots(['FLASH_01.mov'], 3) + shots(['A001_C001.mov'], 20)
              + shots(['BLINK_01.mov'], 1) + shots(['A001_C001.mov'], 20))

    accepted, rejected = track(frames, engine).sightings()

    assert seen(accepted) == {'A001_C001.mov': (0, 60), 'FLASH_01.mov': (20, 3)}
    # A single frame cannot be told from a misread, so it is reported but not used
    assert seen(rejected) == {'BLINK_01.mov': (43, 1)}


def test_name_appearing_in_an_empty_box_is_read():
    engine = FakeEngine(['A001_C001.mov'])
    frames = [draw_frame({}) for _ in range(20)] + shots(['A001_C001.mov'], 20)

    accepted, _ = track(frames, engine).sightings()

    assert seen(accepted) == {'A001_C001.mov': (20, 20)}


def test_only_the_box_is_read():
    engine = FakeEngine(['A001_C001.mov', 'OUTSIDE_THE_BOX.mov'])
    frames = [draw_frame({NAME_POSITION: 'A001_C001.mov', (40, 300): 'OUTSIDE_THE_BOX.mov'}) for _ in range(20)]

    accepted, _ = track(frames, engine, box=Box(0, 0, 1, 0.3)).sightings()

    assert seen(accepted) == {'A001_C001.mov': (0, 20)}


# --- scan_video ---------------------------------------------------------------

@pytest.fixture
def fake_video(monkeypatch):
    """Make scan_video read frames from memory instead of a video file."""
    def use(frames):
        monkeypatch.setattr(scanner, 'VideoReader', lambda video_path: FakeReader(frames))
    return use


def test_scan_pools_the_names_of_every_box(fake_video):
    top = ['A001_C001.mov', 'A001_C002.mov']
    bottom = ['230915_T01.WAV', '230915_T02.WAV']
    fake_video([draw_frame({(40, 30): top[frame // 20], (40, 300): bottom[frame // 20]}) for frame in range(40)])
    progress = []

    result = scanner.scan_video('reference.mov', [Box(0, 0, 1, 0.3), Box(0, 0.7, 1, 0.3)],
                                FakeEngine(top + bottom), progress=lambda done, total: progress.append((done, total)))

    assert result.names == sorted(top + bottom)
    assert {sighting.name: sighting.box_index for sighting in result.accepted} == {
        'A001_C001.mov': 1, 'A001_C002.mov': 1, '230915_T01.WAV': 2, '230915_T02.WAV': 2}
    assert result.frame_count == 40
    assert progress[0] == (1, 40) and progress[-1] == (40, 40)


def test_scan_reads_more_than_four_boxes(fake_video):
    rows = [10, 70, 130, 190, 250, 310]
    names = {row: [f"R{row}_A.mov", f"R{row}_B.mov"] for row in rows}
    fake_video([draw_frame({(40, row): names[row][frame // 20] for row in rows}) for frame in range(40)])
    boxes = [Box(0, index / 6, 1, 1 / 6) for index in range(6)]

    result = scanner.scan_video('reference.mov', boxes, FakeEngine(sum(names.values(), [])))

    assert result.names == sorted(sum(names.values(), []))
    assert {sighting.box_index for sighting in result.accepted} == {1, 2, 3, 4, 5, 6}


def test_scan_finds_the_boxes_when_none_are_given(fake_video):
    names = ['A001_C001.mov', 'B002_C014_take3.mov', 'C003_C007.mov', 'D004_C001_pickup.mov']
    timecodes = [f"01:00:00:{frame:02d}" for frame in range(24)]
    fake_video([draw_frame({(40, 30): names[frame // 12], (40, 300): timecodes[frame % 24]})
                for frame in range(48)])

    result = scanner.scan_video('reference.mov', None, FakeEngine(names + timecodes))

    assert result.names == sorted(names)
    assert len(result.boxes) == 1 and len(result.auto_detected) == 1
    assert scanner.describe_boxes(result)[0].startswith('Box 1: ')
    assert 'auto-detected' in scanner.describe_boxes(result)[0]
    assert result.fields_left_out == 0


def test_scan_counts_the_name_fields_it_had_to_leave_out(fake_video):
    frames, names = thirteen_name_fields()
    fake_video(frames)

    result = scanner.scan_video('reference.mov', None, FakeEngine(names))

    assert len(result.boxes) == 12
    assert len(result.names) == 24
    assert result.fields_left_out == 1


def test_cli_warns_about_the_name_fields_left_out(fake_video, monkeypatch, tmp_path):
    frames, names = thirteen_name_fields()
    fake_video(frames)
    monkeypatch.setattr(scanner, 'create_engine', lambda: FakeEngine(names))
    video = write_file(str(tmp_path / 'reference.mov'), 'stands in for a video')
    log = str(tmp_path / 'logs' / 'log.txt')
    monkeypatch.setattr(sys, 'argv', ['copy_file_list.py', '--burn-in', video, '--burn-in-scan-only', '-l', log])

    result = copy_file_list.FileProcessor(copy_file_list.parse_arguments()).run()

    assert result == 0
    assert ('Warning: 1 more name field was found than the 12 that can be scanned, and was left out.'
            in read_file(log))


def test_scan_with_no_text_to_find_is_an_error(fake_video):
    fake_video([draw_frame({}) for _ in range(24)])

    with pytest.raises(ValueError, match='No burn-in names were found'):
        scanner.scan_video('reference.mov', None, FakeEngine([]))
