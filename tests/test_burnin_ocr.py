"""
Tests that read real burned-in text from a generated video.

These need the burn-in packages in requirements.txt (and Pillow, to draw the
text) and are skipped without them.
"""

import os
import subprocess
import sys

import pytest

pytest.importorskip('cv2')
pytest.importorskip('PIL')
pytest.importorskip('onnxruntime')
pytest.importorskip('rapidocr')

from burnin_helpers import make_burnin_video  # noqa: E402
from burnin_ocr.autodetect import detect_boxes  # noqa: E402
from burnin_ocr.engine import create_engine  # noqa: E402
from burnin_ocr.regions import Box, format_box  # noqa: E402
from burnin_ocr.scanner import read_report, scan_video  # noqa: E402
from burnin_ocr.video import VideoReader  # noqa: E402
from conftest import REPO_ROOT, list_files, read_file, write_file  # noqa: E402

SHOTS = [('A001_C002_2209AB.mov', '230915_T01.WAV'),
         ('GX014234.MP4', 'DRUMS_Tr12.wav'),
         ('Scene12_Take03_CamA.R3D', 'MIX_FINAL_v03.wav')]
ALL_NAMES = sorted(name for shot in SHOTS for name in shot)
FRAME_SIZE = (1280, 720)

# Boxes around where make_burnin_video draws the two names
TOP_BOX = Box.from_pixels(20, 20, 700, 110, *FRAME_SIZE)
BOTTOM_BOX = Box.from_pixels(20, 610, 700, 700, *FRAME_SIZE)


@pytest.fixture(scope='module')
def engine():
    return create_engine()


@pytest.fixture(scope='module')
def video(tmp_path_factory):
    path = str(tmp_path_factory.mktemp('burnin') / 'reference.mp4')
    make_burnin_video(path, SHOTS, size=FRAME_SIZE)
    return path


def test_reads_the_names_in_the_given_boxes(video, engine):
    result = scan_video(video, [TOP_BOX, BOTTOM_BOX], engine)

    assert result.names == ALL_NAMES
    assert result.frame_count == 36
    first_frames = {sighting.name: sighting.first_frame for sighting in result.accepted}
    assert [first_frames[top_name] for top_name, _ in SHOTS] == [0, 12, 24]
    # Far fewer reads than frames: OCR only runs when the text may have changed
    assert result.read_count < 2 * 36 * 0.75


def test_semi_transparent_backing_reads_the_same_names(tmp_path, engine):
    path = str(tmp_path / 'half_opacity.mp4')
    make_burnin_video(path, SHOTS, size=FRAME_SIZE, backing=0.5)

    result = scan_video(path, [TOP_BOX], engine)

    assert result.names == sorted(top_name for top_name, _ in SHOTS)


def test_finds_the_name_boxes_and_not_the_timecode(video, engine):
    with VideoReader(video) as reader:
        fields = detect_boxes(reader, engine, sample_count=9)

    assert len(fields) == 2
    top, bottom = (field.box.to_pixels(*FRAME_SIZE) for field in fields)
    # Each box holds the start of its name, and neither reaches the timecode at the top right
    assert top[0] <= 40 and top[1] <= 45 and top[3] >= 75
    assert bottom[0] <= 40 and bottom[1] <= 635 and bottom[3] >= 665
    assert top[2] < 980 and bottom[2] < 980


def run_cli(*args):
    command = [sys.executable, os.path.join(REPO_ROOT, 'copy_file_list.py'), *args]
    return subprocess.run(command, capture_output=True, text=True, timeout=300)


def test_scan_only_writes_the_names_and_stops(video, tmp_path):
    log = str(tmp_path / 'logs' / 'log.txt')

    result = run_cli('-l', log, '--burn-in', video, '--burn-in-scan-only',
                     '--burn-in-box', format_box(TOP_BOX), '--burn-in-box', format_box(BOTTOM_BOX))

    assert result.returncode == 0, result.stdout + result.stderr
    lines = read_file(log + '.burnin.txt').splitlines()
    assert lines[0].startswith('# Names read from the burn-in of: ')
    assert lines[1:] == ALL_NAMES
    report = read_report(log + '.burnin.csv')
    assert sorted(row['Name'] for row in report if row['Status'] == 'accepted') == ALL_NAMES
    assert 'Burn-in names found: 6' in read_file(log)


def test_burn_in_video_copies_the_files_it_names(video, tmp_path):
    src, dest, log = str(tmp_path / 'src'), str(tmp_path / 'dest'), str(tmp_path / 'logs' / 'log.txt')
    for name in ALL_NAMES:
        write_file(os.path.join(src, 'card', name), name)
    write_file(os.path.join(src, 'card', 'NOT_IN_THE_VIDEO.mov'))

    # No boxes given, so they are found automatically
    result = run_cli('-s', src, '-d', dest, '-l', log, '--burn-in', video, '-p')

    assert result.returncode == 0, result.stdout + result.stderr
    assert list_files(dest) == ALL_NAMES
    assert 'Burn-in Box Detection Progress: ' in result.stdout
    assert 'Burn-in Scan Progress: ' in result.stdout
    log_text = read_file(log)
    assert 'auto-detected' in log_text
    assert f"Burn-in video scanned: {video}" in log_text
    assert read_file(log + '.burnin.txt').splitlines()[1:] == ALL_NAMES
