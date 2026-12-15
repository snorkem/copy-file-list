"""Tests for the burn-in rules that need no video or OCR: boxes, text clean-up and results."""

import pytest

from burnin_ocr.cleanup import clean_text, is_timecode, lookalike_key
from burnin_ocr.engine import Rect, group_into_lines
from burnin_ocr.regions import Box, format_box, parse_box, validate_boxes
from burnin_ocr.scanner import ScanResult, read_report, write_names, write_report
from burnin_ocr.tracker import Sighting
from burnin_ocr.video import frame_to_timecode


# --- Boxes --------------------------------------------------------------------

def test_box_text_round_trip():
    box = parse_box('0.02, 0.03,0.4,0.08')

    assert box == Box(0.02, 0.03, 0.4, 0.08)
    assert parse_box(format_box(box)) == box


def test_box_to_pixels_stays_inside_the_frame():
    assert Box(0.5, 0.5, 0.5, 0.5).to_pixels(1920, 1080) == (960, 540, 1920, 1080)
    assert Box.from_pixels(-20, 100, 480, 2000, 1920, 1080) == Box(0, 100 / 1080, 0.25, 980 / 1080)


@pytest.mark.parametrize('text', ['0.1,0.1,0.5', 'a,b,c,d', '0.1,0.1,0,0.2', '1.2,0.1,0.2,0.2',
                                  '0.6,0.1,0.5,0.2', '100,50,400,80'])
def test_invalid_box_is_rejected(text):
    with pytest.raises(ValueError):
        parse_box(text)


def test_more_than_four_boxes_is_rejected():
    validate_boxes([Box(0, 0, 0.1, 0.1)] * 4)
    with pytest.raises(ValueError):
        validate_boxes([Box(0, 0, 0.1, 0.1)] * 5)


# --- Text clean-up --------------------------------------------------------------

@pytest.mark.parametrize('text', ['01:00:09:00', '01;00;09;00', '00:00:09.609', '1:02:03:04'])
def test_timecodes_are_recognised(text):
    assert is_timecode(text)
    assert clean_text(text) == ''


@pytest.mark.parametrize('text', ['A001_C002_0101AB.mov', 'Interview Cam B.MP4', '230915_T01.WAV'])
def test_names_are_kept(text):
    assert not is_timecode(text)
    assert clean_text(text) == text


def test_clean_text_drops_timecode_sharing_the_line_and_extra_spaces():
    assert clean_text('  A001_C002.mov   01:00:09:00 ') == 'A001_C002.mov'
    assert clean_text('ab') == ''
    assert clean_text('--:--') == ''


def test_lookalike_key_folds_what_ocr_confuses():
    assert lookalike_key('MVI_0O1l_S5B8.MXF') == lookalike_key('mvi_OO1I_S5B8.mxf')
    assert lookalike_key('Interview Cam B.MP4') == lookalike_key('Interview CamB.MP4')
    assert lookalike_key('A001_C002.mov') != lookalike_key('A001_C003.mov')


def test_pieces_on_a_row_join_into_lines():
    pieces = [Rect(300, 10, 420, 50), Rect(10, 12, 150, 50), Rect(160, 10, 290, 52),   # one name, split
              Rect(900, 10, 1100, 50),                                                # far along the row
              Rect(10, 80, 200, 120)]                                                 # next row

    assert group_into_lines(pieces) == [Rect(10, 10, 420, 52), Rect(900, 10, 1100, 50), Rect(10, 80, 200, 120)]


def test_frame_to_timecode():
    assert frame_to_timecode(0, 24.0) == '00:00:00:00'
    assert frame_to_timecode(24 * 3661 + 5, 23.976) == '01:01:01:05'


# --- Scan results -----------------------------------------------------------------

def make_result(sightings, rejected=()):
    result = ScanResult('/media/reference.mov', [Box(0, 0, 0.5, 0.1)], [], 24.0, 480, 60, 3.2)
    result.add_sightings(list(sightings), list(rejected))
    result.merge_variants()
    return result


def test_brief_look_alike_spelling_merges_into_the_main_one():
    result = make_result([Sighting('SND_0O18.BWF', 1, 100, 40, 8, 0.97),
                          Sighting('SND_0018.BWF', 1, 106, 7, 3, 0.95)])

    assert result.names == ['SND_0O18.BWF']
    assert [(sighting.name, name) for sighting, name in result.merged] == [('SND_0018.BWF', 'SND_0O18.BWF')]


def test_look_alike_names_both_on_screen_for_long_are_both_kept():
    result = make_result([Sighting('TAKE_O1.wav', 1, 0, 48, 6, 0.99),
                          Sighting('TAKE_01.wav', 1, 48, 48, 6, 0.99)])

    assert result.names == ['TAKE_01.wav', 'TAKE_O1.wav']
    assert result.merged == []


def test_spellings_differing_only_by_case_always_merge():
    result = make_result([Sighting('Clip_A.mov', 1, 0, 50, 6, 0.99),
                          Sighting('CLIP_A.MOV', 2, 0, 45, 6, 0.99)])

    assert result.names == ['Clip_A.mov']


def test_same_name_in_two_boxes_is_listed_once():
    result = make_result([Sighting('A001_C002.mov', 1, 0, 48, 6, 0.99),
                          Sighting('A001_C002.mov', 2, 0, 48, 6, 0.99)])

    assert result.names == ['A001_C002.mov']


def test_names_file_reads_back_as_a_file_list(tmp_path):
    result = make_result([Sighting('B002_C001.mov', 1, 48, 48, 6, 0.99),
                          Sighting('A001_C002.mov', 1, 0, 48, 6, 0.99)])
    names_path = str(tmp_path / 'names.txt')

    write_names(result, names_path)

    lines = open(names_path).read().splitlines()
    assert lines[0].startswith('#') and '/media/reference.mov' in lines[0]
    assert lines[1:] == ['A001_C002.mov', 'B002_C001.mov']


def test_report_lists_every_name_with_its_status(tmp_path):
    result = make_result([Sighting('SND_0O18.BWF', 1, 100, 40, 8, 0.97),
                          Sighting('SND_0018.BWF', 1, 106, 7, 3, 0.95)],
                         rejected=[Sighting('5ND_OO1B', 2, 30, 1, 1, 0.41)])
    report_path = str(tmp_path / 'report.csv')

    write_report(result, report_path)

    rows = read_report(report_path)
    assert [(row['Name'], row['Box'], row['Status']) for row in rows] == [
        ('5ND_OO1B', '2', 'rejected: not read consistently'),
        ('SND_0O18.BWF', '1', 'accepted'),
        ('SND_0018.BWF', '1', 'merged into SND_0O18.BWF'),
    ]
    assert rows[1]['First Seen'] == '00:00:04:04'
    assert rows[1]['Frames Seen'] == '40'
