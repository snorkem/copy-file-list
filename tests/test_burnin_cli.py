"""Tests for the burn-in options of the Python CLI that need no OCR."""

import os
import subprocess
import sys

from conftest import REPO_ROOT, list_files, read_file, write_file


def run_cli(*args):
    command = [sys.executable, os.path.join(REPO_ROOT, 'copy_file_list.py'), *args]
    return subprocess.run(command, capture_output=True, text=True, timeout=120)


def layout(tmp_path):
    """Create source, destination and log locations and return their paths."""
    src, dest, log = str(tmp_path / 'src'), str(tmp_path / 'dest'), str(tmp_path / 'logs' / 'log.txt')
    os.makedirs(src)
    return src, dest, log


def test_burn_in_names_match_look_alike_characters(tmp_path):
    src, dest, log = layout(tmp_path)
    write_file(os.path.join(src, 'cardA', 'MVI_0O1l_S5B8.MXF'))
    write_file(os.path.join(src, 'cardA', 'Interview Cam B.MP4'))
    write_file(os.path.join(src, 'cardA', 'a001_c002.mov'))
    write_file(os.path.join(src, 'cardA', 'A001_C003.mov'))
    names = write_file(str(tmp_path / 'names.txt'),
                       '# Names read from the burn-in of: reference.mov\n'
                       'MVI_0O1I_S5B8.MXF\nInterview CamB.MP4\nA001_C002\nZ999_C001.mov\n')

    result = run_cli('-s', src, '-d', dest, '-l', log, '--burn-in-names', names)

    assert result.returncode == 0, result.stdout + result.stderr
    assert list_files(dest) == ['Interview Cam B.MP4', 'MVI_0O1l_S5B8.MXF', 'a001_c002.mov']
    log_text = read_file(log)
    # Each substitution is logged with the name read and the file used
    assert "LOOK-ALIKE MATCH: burn-in name 'MVI_0O1I_S5B8.MXF' matched file: " \
           f"{os.path.join(src, 'cardA', 'MVI_0O1l_S5B8.MXF')}" in log_text
    assert "LOOK-ALIKE MATCH: burn-in name 'Interview CamB.MP4' matched file: " in log_text
    # A name matched exactly (here ignoring case and extension) is not a substitution
    assert "burn-in name 'A001_C002'" not in log_text
    assert 'Burn-in names matched by look-alike characters: 2' in log_text
    assert read_file(log + '.missing.txt').splitlines()[-1] == 'Z999_C001.mov'


def test_look_alike_match_is_shown_in_a_dry_run(tmp_path):
    src, dest, log = layout(tmp_path)
    write_file(os.path.join(src, 'SND_0O18.BWF'))
    names = write_file(str(tmp_path / 'names.txt'), 'SND_0018.BWF\n')

    result = run_cli('-s', src, '-d', dest, '-l', log, '--burn-in-names', names, '-n')

    assert result.returncode == 0, result.stdout + result.stderr
    assert "LOOK-ALIKE MATCH: burn-in name 'SND_0018.BWF'" in result.stdout + result.stderr
    assert not os.path.exists(dest)


def test_file_list_does_not_match_look_alike_characters(tmp_path):
    src, dest, log = layout(tmp_path)
    write_file(os.path.join(src, 'MVI_0O1l_S5B8.MXF'))
    file_list = write_file(str(tmp_path / 'list.txt'), 'MVI_0O1I_S5B8.MXF\n')

    result = run_cli('-s', src, '-d', dest, '-l', log, '-f', file_list)

    assert result.returncode == 0, result.stdout + result.stderr
    assert list_files(dest) == []
    assert 'LOOK-ALIKE' not in read_file(log)


def test_burn_in_box_needs_a_burn_in_video(tmp_path):
    src, dest, log = layout(tmp_path)
    file_list = write_file(str(tmp_path / 'list.txt'), 'a.mov\n')

    result = run_cli('-s', src, '-d', dest, '-l', log, '-f', file_list, '--burn-in-box', '0,0,0.5,0.1')

    assert result.returncode == 2
    assert '--burn-in-box can only be used with --burn-in' in result.stderr


def test_source_and_destination_are_still_required_for_copying(tmp_path):
    _, _, log = layout(tmp_path)
    file_list = write_file(str(tmp_path / 'list.txt'), 'a.mov\n')

    result = run_cli('-l', log, '-f', file_list)

    assert result.returncode == 2
    assert 'the following arguments are required: -s/--source, -d/--dest' in result.stderr


def test_invalid_box_is_reported_before_scanning(tmp_path):
    src, dest, log = layout(tmp_path)
    video = write_file(str(tmp_path / 'reference.mov'), 'not really a video')

    result = run_cli('-s', src, '-d', dest, '-l', log, '--burn-in', video, '--burn-in-box', '0.6,0.1,0.5,0.2')

    assert result.returncode == 1
    assert 'Burn-in box extends outside the frame: 0.6,0.1,0.5,0.2' in result.stdout + result.stderr


def test_more_than_twelve_boxes_is_an_error(tmp_path):
    src, dest, log = layout(tmp_path)
    video = write_file(str(tmp_path / 'reference.mov'), 'not really a video')
    boxes = []
    for index in range(13):
        boxes += ['--burn-in-box', f"0.1,{index * 0.07:.2f},0.4,0.05"]

    result = run_cli('-s', src, '-d', dest, '-l', log, '--burn-in', video, *boxes)

    assert result.returncode == 1
    assert 'At most 12 burn-in boxes can be scanned, but 13 were given' in result.stdout + result.stderr


def test_help_states_the_box_limit():
    result = run_cli('--help')

    assert result.returncode == 0
    assert '(up to 12 boxes;' in result.stdout


def test_missing_burn_in_video_is_an_error(tmp_path):
    src, dest, log = layout(tmp_path)

    result = run_cli('-s', src, '-d', dest, '-l', log, '--burn-in', str(tmp_path / 'nowhere.mov'))

    assert result.returncode == 1
    assert 'Burn-in video does not exist' in result.stdout + result.stderr
