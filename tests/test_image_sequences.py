"""Tests for copying full image sequences when a matched file is one of their frames."""

import os

import pytest

import copy_file_list
from conftest import list_files, read_file, write_file


def make_frames(directory, prefix, frames, extension='.exr', width=4):
    """Create frame files like prefix + 0001 + extension and return their paths."""
    return [write_file(os.path.join(directory, f"{prefix}{frame:0{width}d}{extension}"), str(frame))
            for frame in frames]


@pytest.fixture
def detector(logger):
    return copy_file_list.ImageSequenceDetector(logger)


# --- ImageSequenceDetector ------------------------------------------------------

def test_detects_sequence_and_counts_gaps(tmp_path, detector):
    paths = make_frames(str(tmp_path), 'ZZ100_501.take_1.', [1001, 1002, 1003, 1005])

    sequence = detector.detect(paths[1])

    assert sequence.name == 'ZZ100_501.take_1'
    assert sequence.frames == paths
    assert (sequence.first_frame, sequence.last_frame, sequence.missing_frames) == (1001, 1005, 1)


def test_frames_sorted_numerically(tmp_path, detector):
    paths = make_frames(str(tmp_path), 'shot_', [1, 2, 10], width=1)

    assert detector.detect(paths[0]).frames == paths


def test_ignores_hidden_and_macos_metadata_files(tmp_path, detector):
    paths = make_frames(str(tmp_path), 'shot.', [1, 2])
    write_file(str(tmp_path / '._shot.0001.exr'))
    write_file(str(tmp_path / '.shot.0003.exr'))

    assert detector.detect(paths[0]).frames == paths
    assert detector.detect(str(tmp_path / '._shot.0001.exr')) is None


def test_version_number_in_name_is_not_the_frame_number(tmp_path, detector):
    v2 = make_frames(str(tmp_path), 'shot_v002.', [1001, 1002])
    make_frames(str(tmp_path), 'shot_v003.', [1001, 1002])

    sequence = detector.detect(v2[0])

    assert sequence.name == 'shot_v002'
    assert sequence.frames == v2


def test_padding_width_must_match(tmp_path, detector):
    four = make_frames(str(tmp_path), 'shot.', [1, 2], width=4)
    make_frames(str(tmp_path), 'shot.', [3, 4], width=5)

    assert detector.detect(four[0]).frames == four


def test_extension_case_is_ignored(tmp_path, detector):
    paths = [write_file(str(tmp_path / 'shot.0001.EXR')), write_file(str(tmp_path / 'shot.0002.exr'))]

    assert len(detector.detect(paths[0]).frames) == 2


@pytest.mark.parametrize('names', [
    ['A001_C001_001.R3D', 'A001_C001_002.R3D'],  # RED spanned clip
    ['clip_001.mov', 'clip_002.mov'],
    ['IMG_0001.jpg', 'IMG_0002.jpg'],              # Photos, not a sequence
    ['IMG_0001.JPEG', 'IMG_0002.JPEG'],
])
def test_non_sequence_extensions_are_not_expanded(tmp_path, detector, names):
    paths = [write_file(str(tmp_path / name)) for name in names]

    assert detector.detect(paths[0]) is None


def test_single_frame_is_not_a_sequence(tmp_path, detector):
    path = write_file(str(tmp_path / 'still.0001.exr'))

    assert detector.detect(path) is None


def test_frames_named_only_by_number_use_folder_name(tmp_path, detector):
    paths = make_frames(str(tmp_path / 'plate_bg'), '', [1, 2])

    assert detector.detect(paths[0]).name == 'plate_bg'


# --- Both implementations -----------------------------------------------------

def test_sequence_copied_into_subfolder(tool):
    make_frames(os.path.join(tool.src, 'shots'), 'ZZ100_501.take_1.', [1001, 1002, 1003])
    write_file(os.path.join(tool.src, 'shots', '._ZZ100_501.take_1.1001.exr'))
    write_file(os.path.join(tool.src, 'clip.mov'))

    tool.run(['ZZ100_501.take_1.1001.exr', 'clip.mov'])

    assert list_files(tool.dest) == [
        'ZZ100_501.take_1/ZZ100_501.take_1.1001.exr',
        'ZZ100_501.take_1/ZZ100_501.take_1.1002.exr',
        'ZZ100_501.take_1/ZZ100_501.take_1.1003.exr',
        'clip.mov',
    ]
    assert 'Image sequences: 1 (3 frames)' in tool.log_text()


def test_several_frames_of_one_sequence_expand_once(tool):
    make_frames(tool.src, 'shot.', [1, 2, 3])

    tool.run(['shot.0001.exr', 'shot.0003.exr'])

    assert len(list_files(tool.dest)) == 3
    assert 'Image sequences: 1 (3 frames)' in tool.log_text()


def test_missing_frames_are_logged(tool):
    make_frames(tool.src, 'shot.', [1, 2, 5])

    tool.run(['shot.0001.exr'])

    assert 'WARNING: 2 frame' in tool.log_text()


def test_jpeg_files_are_copied_alone(tool):
    write_file(os.path.join(tool.src, 'IMG_0001.jpg'))
    write_file(os.path.join(tool.src, 'IMG_0002.jpg'))

    tool.run(['IMG_0001.jpg'])

    assert list_files(tool.dest) == ['IMG_0001.jpg']


def test_exclude_patterns_apply_to_frames(tool, tmp_path):
    make_frames(tool.src, 'shot.', [1, 2])
    write_file(os.path.join(tool.src, 'shot.0003.exr'))
    exclude_file = write_file(str(tmp_path / 'exclude.txt'), 'shot.0003.exr\n')

    tool.run(['shot.0001.exr'], '-x', exclude_file)

    assert list_files(tool.dest) == ['shot/shot.0001.exr', 'shot/shot.0002.exr']


def test_no_image_sequences_copies_matched_file_only(tool):
    make_frames(tool.src, 'shot.', [1, 2, 3])

    tool.run(['shot.0002.exr'], '--no-image-sequences')

    assert list_files(tool.dest) == ['shot.0002.exr']
    assert read_file(os.path.join(tool.dest, 'shot.0002.exr')) == '2'
