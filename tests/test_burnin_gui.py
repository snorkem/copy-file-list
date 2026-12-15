"""Tests for the burn-in parts of the GUI, run without a display."""

import os

import pytest

os.environ.setdefault('QT_QPA_PLATFORM', 'offscreen')

pytest.importorskip('PyQt5')

from PyQt5.QtCore import QPoint, Qt  # noqa: E402
from PyQt5.QtTest import QTest  # noqa: E402
from PyQt5.QtWidgets import QApplication, QDialog  # noqa: E402

import copy_file_list_gui  # noqa: E402
from burnin_ocr.regions import Box  # noqa: E402
from conftest import REPO_ROOT, list_files, read_file, write_file  # noqa: E402
from gui.review_dialog import ReviewDialog  # noqa: E402

REPORT_ROWS = [
    {'Name': 'A001_C002.mov', 'Box': '1', 'First Seen': '00:00:00:00', 'Frames Seen': '48',
     'Confidence': '1.00', 'Status': 'accepted'},
    {'Name': 'SND_0018.BWF', 'Box': '2', 'First Seen': '00:00:00:06', 'Frames Seen': '7',
     'Confidence': '0.96', 'Status': 'merged into SND_0O18.BWF'},
    {'Name': 'SND_0O18.BWF', 'Box': '2', 'First Seen': '00:00:00:00', 'Frames Seen': '41',
     'Confidence': '0.85', 'Status': 'accepted'},
    {'Name': 'IMG_1100.dng', 'Box': '1', 'First Seen': '00:00:01:23', 'Frames Seen': '2',
     'Confidence': '0.95', 'Status': 'rejected: not read consistently'},
]


@pytest.fixture(scope='module')
def app():
    return QApplication.instance() or QApplication([])


@pytest.fixture
def window(app, tmp_path):
    window = copy_file_list_gui.CopyFileListGUI()
    window.source_list.clear()
    window.dest_list.clear()
    window.source_list.addItem(str(tmp_path / 'src'))
    window.dest_list.addItem(str(tmp_path / 'dest'))
    window.log_edit.setText(str(tmp_path / 'logs' / 'log.txt'))
    yield window
    window.update_timer.stop()


# --- Main window ----------------------------------------------------------------

def test_burn_in_widgets_follow_the_input_method(window):
    assert not any(widget.isEnabled() for widget in window.burn_in_widgets)

    window.input_method_buttons.button(2).click()

    assert all(widget.isEnabled() for widget in window.burn_in_widgets)
    assert not any(widget.isEnabled() for widget in window.file_list_widgets + window.edl_widgets)


def test_commands_for_a_burn_in_video(window):
    window.input_method_buttons.button(2).click()
    window.burn_in_edit.setText('/media/reference.mov')
    window.burn_in_boxes = [Box(0.02, 0.03, 0.4, 0.08), Box(0.02, 0.88, 0.4, 0.08)]
    window.update_burn_in_boxes_label()
    window.dry_run_check.setChecked(True)
    boxes = ['--burn-in-box', '0.0200,0.0300,0.4000,0.0800', '--burn-in-box', '0.0200,0.8800,0.4000,0.0800']

    scan = window.build_scan_command()
    direct = window.build_command()
    after_review = window.build_command(names_file='/logs/log.txt.burnin.reviewed.txt')

    assert window.burn_in_boxes_label.text() == 'Burn-in boxes: 2 set'
    # Reading the names for review needs no source or destination
    assert scan == ['python3', 'copy_file_list.py', '-l', window.log_edit.text(),
                    '--burn-in', '/media/reference.mov', *boxes, '--burn-in-scan-only', '-p', '-n']
    assert direct[direct.index('--burn-in'):direct.index('--burn-in') + 6] == ['--burn-in', '/media/reference.mov', *boxes]
    assert '--burn-in-names' in after_review and '--burn-in' not in after_review
    assert '-s' in after_review and '-d' in after_review and '-n' in after_review


def test_no_boxes_means_they_are_found_automatically(window):
    window.input_method_buttons.button(2).click()
    window.burn_in_edit.setText('/media/reference.mov')

    assert window.burn_in_boxes_label.text() == 'Burn-in boxes: found automatically'
    assert '--burn-in-box' not in window.build_command()


def test_run_reviews_the_names_then_copies_the_ones_kept(window, tmp_path, monkeypatch):
    """The whole burn-in run, with the reading of the video stood in for by a prepared report."""
    monkeypatch.chdir(REPO_ROOT)
    src, dest, log = str(tmp_path / 'src'), str(tmp_path / 'dest'), window.log_edit.text()
    write_file(os.path.join(src, 'A001_C002.mov'))
    write_file(os.path.join(src, 'SND_0O18.BWF'))
    write_file(os.path.join(src, 'B002_C001.mov'))
    video = write_file(str(tmp_path / 'reference.mov'))
    window.input_method_buttons.button(2).click()
    window.burn_in_edit.setText(video)

    # Stand in for the scan: a command that only writes the report the scan would write
    report = write_file(log + '.burnin.csv', 'Name,Box,First Seen,First Frame,Frames Seen,Reads,Confidence,Status\n'
                        'A001_C002.mov,1,00:00:00:00,0,48,6,1.00,accepted\n'
                        'SND_0018.BWF,2,00:00:00:00,0,48,6,0.97,accepted\n'
                        'B002_C001.mov,1,00:00:02:00,48,48,6,1.00,accepted\n')
    monkeypatch.setattr(window, 'build_scan_command', lambda: ['python3', '-c', 'print("scanned")'])

    def review(dialog):
        # Untick one name, then continue
        dialog.table.item(2, 0).setCheckState(Qt.Unchecked)
        return QDialog.Accepted
    monkeypatch.setattr(ReviewDialog, 'exec_', review)

    window.run_script()
    for _ in range(300):
        QTest.qWait(100)
        if window.run_phase == 'copy' and 'completed' in window.status_label.text():
            break
    QTest.qWait(300)  # Let the last of the output reach the console

    assert os.path.exists(report)
    assert window.status_label.text() == 'Operation completed successfully'
    assert read_file(log + '.burnin.reviewed.txt').splitlines()[1:] == ['A001_C002.mov', 'SND_0018.BWF']
    # The name left unticked is not copied; the misread one is matched by look-alike characters
    assert list_files(dest) == ['A001_C002.mov', 'SND_0O18.BWF']
    console = window.console_widget.console_output.toPlainText()
    assert 'LOOK-ALIKE MATCH' in console
    # The output of reading the names comes before the copy starts
    assert console.index('scanned') < console.index('--burn-in-names')


def test_cancelling_the_review_copies_nothing(window, tmp_path, monkeypatch):
    monkeypatch.chdir(REPO_ROOT)
    write_file(os.path.join(str(tmp_path / 'src'), 'A001_C002.mov'))
    window.input_method_buttons.button(2).click()
    window.burn_in_edit.setText(write_file(str(tmp_path / 'reference.mov')))
    write_file(window.log_edit.text() + '.burnin.csv',
               'Name,Box,First Seen,First Frame,Frames Seen,Reads,Confidence,Status\n'
               'A001_C002.mov,1,00:00:00:00,0,48,6,1.00,accepted\n')
    monkeypatch.setattr(window, 'build_scan_command', lambda: ['python3', '-c', 'print("scanned")'])
    monkeypatch.setattr(ReviewDialog, 'exec_', lambda dialog: QDialog.Rejected)

    window.run_script()
    for _ in range(100):
        QTest.qWait(100)
        if 'cancelled' in window.status_label.text():
            break

    assert window.status_label.text() == 'Review cancelled. No files were copied.'
    assert not os.path.exists(str(tmp_path / 'dest'))


# --- Review dialog ----------------------------------------------------------------

def test_review_lists_accepted_names_ticked_and_misreads_unticked(app):
    dialog = ReviewDialog(REPORT_ROWS, 'reference.mov')

    rows = [(dialog.table.item(row, 0).text(), dialog.table.item(row, 0).checkState() == Qt.Checked,
             dialog.table.item(row, 5).text()) for row in range(dialog.table.rowCount())]
    assert rows == [('A001_C002.mov', True, ''),
                    ('SND_0O18.BWF', True, 'low confidence'),
                    ('SND_0018.BWF', False, 'merged into SND_0O18.BWF'),
                    ('IMG_1100.dng', False, 'not read consistently')]
    assert dialog.names() == ['A001_C002.mov', 'SND_0O18.BWF']
    assert dialog.count_label.text() == '2 names to search for'


def test_review_can_bring_back_a_merged_spelling_that_is_a_different_file(app):
    from PyQt5.QtWidgets import QLabel
    dialog = ReviewDialog(REPORT_ROWS)
    hint = ' '.join(label.text() for label in dialog.findChildren(QLabel))

    dialog.table.item(2, 0).setCheckState(Qt.Checked)

    assert 'Spellings merged into another name are listed unticked: tick one if it is really a different file.' in hint
    assert dialog.names() == ['A001_C002.mov', 'SND_0O18.BWF', 'SND_0018.BWF']


def test_review_edits_change_the_names_searched_for(app):
    dialog = ReviewDialog(REPORT_ROWS)

    dialog.table.item(0, 0).setText('A001_C003.mov')          # Correct a name
    dialog.table.item(1, 0).setCheckState(Qt.Unchecked)       # Leave one out
    dialog.table.item(3, 0).setCheckState(Qt.Checked)         # Bring a rejected spelling back
    dialog.add_name()                                         # Add one the scan missed
    dialog.table.item(4, 0).setText('  B002_C001.mov ')
    dialog.add_name()                                         # A row left blank is ignored

    assert dialog.names() == ['A001_C003.mov', 'IMG_1100.dng', 'B002_C001.mov']
    assert dialog.count_label.text() == '3 names to search for'


def test_review_cannot_continue_with_no_names(app):
    dialog = ReviewDialog(REPORT_ROWS)
    continue_button = dialog.button_box.button(dialog.button_box.Ok)
    assert continue_button.isEnabled()

    dialog._tick_all(False)

    assert dialog.names() == []
    assert not continue_button.isEnabled()


def test_review_removes_selected_rows(app):
    dialog = ReviewDialog(REPORT_ROWS)

    dialog.table.selectRow(0)
    dialog.remove_selected()

    assert dialog.names() == ['SND_0O18.BWF']
    assert dialog.table.rowCount() == 3


# --- Box dialog ---------------------------------------------------------------------

@pytest.fixture
def preview(app):
    pytest.importorskip('numpy')
    import numpy
    from gui.burnin_dialog import FramePreview
    preview = FramePreview()
    preview.resize(640, 360)
    preview.set_frame(numpy.zeros((360, 640, 3), dtype=numpy.uint8))
    preview.show()
    return preview


def drag(widget, start, end):
    QTest.mousePress(widget, Qt.LeftButton, Qt.NoModifier, QPoint(*start))
    QTest.mouseMove(widget, QPoint(*end))
    QTest.mouseRelease(widget, Qt.LeftButton, Qt.NoModifier, QPoint(*end))


def approx_box(box):
    return tuple(round(value, 2) for value in box)


def test_dragging_on_the_picture_draws_a_box(preview):
    drag(preview, (64, 36), (320, 72))

    assert [approx_box(box) for box in preview.boxes] == [(0.1, 0.1, 0.4, 0.1)]
    assert preview.selected == 0


def test_box_can_be_moved_resized_and_deleted(preview):
    drag(preview, (64, 36), (320, 72))

    drag(preview, (192, 54), (256, 90))        # Drag the middle of the box
    assert approx_box(preview.boxes[0]) == (0.2, 0.2, 0.4, 0.1)

    drag(preview, (384, 108), (448, 144))      # Drag its bottom right corner
    assert approx_box(preview.boxes[0]) == (0.2, 0.2, 0.5, 0.2)

    QTest.keyClick(preview, Qt.Key_Delete)
    assert preview.boxes == []


def test_a_click_does_not_make_a_box(preview):
    drag(preview, (100, 100), (102, 101))

    assert preview.boxes == []


def test_no_more_than_twelve_boxes_can_be_drawn(preview):
    reached = []
    preview.limit_reached.connect(lambda: reached.append(True))

    for index in range(13):
        left, top = 20 + 320 * (index % 2), 10 + 50 * (index // 2)
        drag(preview, (left, top), (left + 180, top + 30))

    assert len(preview.boxes) == 12
    assert reached == [True]


def test_number_tags_of_boxes_stacked_at_the_top_of_the_frame_do_not_cover_each_other(preview):
    # The first box has no room above it for its tag, and the second sits right under it
    preview.set_boxes([Box(0.05, 0.02, 0.4, 0.1), Box(0.05, 0.14, 0.4, 0.1)])

    assert not preview.tag_rect(0).intersects(preview.tag_rect(1))


def test_number_tag_is_wide_enough_for_two_digits(preview):
    preview.set_boxes([Box(0.05, 0.2 + 0.06 * index, 0.2, 0.04) for index in range(10)])

    assert preview.tag_rect(9).width() > preview.tag_rect(0).width()


def grey_clip(tmp_path):
    """Write a short plain video and return its path."""
    cv2 = pytest.importorskip('cv2')
    import numpy
    path = str(tmp_path / 'grey.mp4')
    writer = cv2.VideoWriter(path, cv2.VideoWriter_fourcc(*'mp4v'), 24, (320, 180))
    for _ in range(12):
        writer.write(numpy.full((180, 320, 3), 90, dtype=numpy.uint8))
    writer.release()
    return path


def twelve_boxes():
    return [Box(0.05, 0.02 + 0.08 * index, 0.3, 0.06) for index in range(12)]


def test_each_of_twelve_boxes_has_its_own_colour(app, tmp_path):
    from gui.burnin_dialog import BurnInBoxDialog
    dialog = BurnInBoxDialog(grey_clip(tmp_path), twelve_boxes())
    try:
        colours = [dialog.box_table.item(row, 0).background().color().name() for row in range(12)]

        assert dialog.box_table.rowCount() == 12
        assert len(set(colours)) == 12
    finally:
        dialog.reject()


def test_box_dialog_says_when_auto_detect_left_name_fields_out(app, tmp_path):
    from gui.burnin_dialog import BurnInBoxDialog
    dialog = BurnInBoxDialog(grey_clip(tmp_path))
    try:
        dialog._detect_finished(twelve_boxes(), 2)

        assert dialog.boxes() == twelve_boxes()
        assert dialog.status_label.text() == (
            'Found 12 boxes. Check them against the picture. '
            '2 more name fields were found than the 12 that can be scanned, and were left out. '
            'Set the burn-in boxes by hand to choose which are read.')
    finally:
        dialog.reject()


def test_auto_detect_reports_the_name_fields_it_left_out(app, monkeypatch):
    pytest.importorskip('cv2')
    import gui.burnin_dialog as burnin_dialog
    from burnin_helpers import FakeEngine, FakeReader, thirteen_name_fields
    frames, names = thirteen_name_fields()
    monkeypatch.setattr(burnin_dialog, 'VideoReader', lambda video_path: FakeReader(frames))
    worker = burnin_dialog.OcrWorker()
    worker.engine = FakeEngine(names)
    found, errors = [], []
    worker.detected.connect(lambda boxes, left_out: found.append((len(boxes), left_out)))
    worker.failed.connect(errors.append)

    worker.detect('reference.mov')

    assert errors == []
    assert found == [(12, 1)]


def test_box_dialog_shows_the_video_and_returns_the_boxes(app, tmp_path):
    cv2 = pytest.importorskip('cv2')
    import numpy
    from gui.burnin_dialog import BurnInBoxDialog
    path = str(tmp_path / 'clip.mp4')
    writer = cv2.VideoWriter(path, cv2.VideoWriter_fourcc(*'mp4v'), 24, (320, 180))
    for _ in range(12):
        writer.write(numpy.full((180, 320, 3), 90, dtype=numpy.uint8))
    writer.release()

    dialog = BurnInBoxDialog(path, [Box(0.1, 0.1, 0.4, 0.1)])
    try:
        assert dialog.frame_slider.maximum() == 11
        assert dialog.frame_slider.value() == 6
        assert 'frame 7 of 12' in dialog.frame_label.text()
        assert dialog.box_table.rowCount() == 1
        assert dialog.box_table.item(0, 1).text() == '0.1000,0.1000,0.4000,0.1000'

        dialog.preview.set_boxes(dialog.boxes() + [Box(0.1, 0.8, 0.4, 0.1)])
        assert dialog.box_table.rowCount() == 2
        assert dialog.boxes() == [Box(0.1, 0.1, 0.4, 0.1), Box(0.1, 0.8, 0.4, 0.1)]
    finally:
        dialog.reject()


def test_box_dialog_reports_a_video_that_cannot_be_opened(app, tmp_path):
    pytest.importorskip('cv2')
    from gui.burnin_dialog import BurnInBoxDialog

    with pytest.raises(ValueError, match='Could not open video file'):
        BurnInBoxDialog(write_file(str(tmp_path / 'not_a_video.mov'), 'text'))
