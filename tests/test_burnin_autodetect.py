"""Tests for finding the burn-in boxes automatically, with a pretend OCR engine."""

import pytest

pytest.importorskip('numpy')
pytest.importorskip('cv2')

from burnin_helpers import FRAME_HEIGHT, FRAME_WIDTH, FakeEngine, FakeReader, draw_frame, text_rect  # noqa: E402
from burnin_ocr.autodetect import (detect_boxes, detect_fields, detect_name_fields,  # noqa: E402
                                   keep_most_seen, left_out_message)

NAMES = ['A001_C001.mov', 'B002_C014_take3.mov', 'C003_C007.mov', 'D004_C001_pickup.mov']
TIMECODES = [f"01:00:00:{frame:02d}" for frame in range(24)]
NAME_POSITION = (40, 60)


def video(texts_for_frame, frame_count=48):
    """A pretend video whose frames hold the texts returned by texts_for_frame(frame_index)."""
    return FakeReader([draw_frame(texts_for_frame(frame)) for frame in range(frame_count)])


def pixels(box):
    return box.to_pixels(FRAME_WIDTH, FRAME_HEIGHT)


def contains(box, rect):
    left, top, right, bottom = pixels(box)
    return left <= rect.left and top <= rect.top and right >= rect.right and bottom >= rect.bottom


def overlaps(box, rect):
    left, top, right, bottom = pixels(box)
    return left < rect.right and rect.left < right and top < rect.bottom and rect.top < bottom


def test_finds_the_name_box_and_leaves_out_the_timecode():
    timecode_position = (400, 60)
    reader = video(lambda frame: {NAME_POSITION: NAMES[frame // 12], timecode_position: TIMECODES[frame % 24]})

    fields = detect_boxes(reader, FakeEngine(NAMES + TIMECODES))

    assert [field.kind for field in fields] == ['name']
    # The box has room for every name, and stops short of the timecode beside it
    assert all(contains(fields[0].box, text_rect(NAME_POSITION, name)) for name in NAMES)
    assert not overlaps(fields[0].box, text_rect(timecode_position, TIMECODES[0]))


def test_fields_are_classified():
    reader = video(lambda frame: {NAME_POSITION: NAMES[frame // 12], (40, 140): TIMECODES[frame % 24],
                                  (40, 220): 'PROPERTY OF STUDIO', (40, 300): f"{frame:06d}"})
    engine = FakeEngine(NAMES + TIMECODES + ['PROPERTY OF STUDIO'] + [f"{frame:06d}" for frame in range(48)])

    fields = detect_fields(reader, engine)

    assert [field.kind for field in fields] == ['name', 'timecode', 'static', 'other']


def test_text_in_the_picture_is_not_a_burn_in():
    # A sign in the picture, on screen for a moment
    reader = video(lambda frame: {NAME_POSITION: NAMES[frame // 12],
                                  **({(300, 200): 'EXIT_SIGN'} if 20 <= frame < 26 else {})})

    fields = detect_boxes(reader, FakeEngine(NAMES + ['EXIT_SIGN']))

    assert len(fields) == 1
    assert contains(fields[0].box, text_rect(NAME_POSITION, NAMES[0]))


def test_box_stops_short_of_text_above_and_below_it():
    counter_position = (40, 20)
    timecode_position = (40, 100)
    reader = video(lambda frame: {NAME_POSITION: NAMES[frame // 12], counter_position: f"{frame:06d}",
                                  timecode_position: TIMECODES[frame % 24]})
    engine = FakeEngine(NAMES + TIMECODES + [f"{frame:06d}" for frame in range(48)])

    fields = detect_boxes(reader, engine)

    assert len(fields) == 1
    assert not overlaps(fields[0].box, text_rect(counter_position, '000000'))
    assert not overlaps(fields[0].box, text_rect(timecode_position, TIMECODES[0]))


def test_video_of_a_single_clip_uses_the_name_that_never_changes():
    reader = video(lambda frame: {NAME_POSITION: 'A001_C001.mov', (40, 300): TIMECODES[frame % 24]})

    fields = detect_boxes(reader, FakeEngine(['A001_C001.mov'] + TIMECODES))

    assert [(field.kind, field.example) for field in fields] == [('static', 'A001_C001.mov')]


def test_every_name_field_is_kept_sorted_by_position():
    rows = [20, 90, 160, 230, 300]
    names = {row: [f"R{row}_{shot}.mov" for shot in range(4)] for row in rows}
    reader = video(lambda frame: {(40, row): names[row][frame // 12] for row in rows})

    fields = detect_boxes(reader, FakeEngine(sum(names.values(), [])))

    assert len(fields) == 5
    tops = [pixels(field.box)[1] for field in fields]
    assert tops == sorted(tops)


def test_fields_over_the_limit_are_left_out_least_seen_first():
    # The middle row is only on screen for half of the video
    rows = [20, 160, 300]
    names = {row: [f"R{row}_{shot}.mov" for shot in range(4)] for row in rows}
    reader = video(lambda frame: {(40, row): names[row][frame // 12] for row in rows
                                  if row != 160 or 12 <= frame < 36})

    found = detect_name_fields(reader, FakeEngine(sum(names.values(), [])))
    kept = keep_most_seen(found, max_boxes=2)

    assert len(found) == 3
    assert len(kept) == 2
    assert contains(kept[0].box, text_rect((40, 20), names[20][0]))
    assert contains(kept[1].box, text_rect((40, 300), names[300][0]))


def test_left_out_message_says_how_many_name_fields_were_not_kept():
    assert left_out_message(0) == ''
    assert left_out_message(1) == ('1 more name field was found than the 12 that can be scanned, and was left out. '
                                   'Set the burn-in boxes by hand to choose which are read.')
    assert left_out_message(3, max_boxes=2) == (
        '3 more name fields were found than the 2 that can be scanned, and were left out. '
        'Set the burn-in boxes by hand to choose which are read.')
