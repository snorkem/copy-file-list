"""Dialog for marking where the burned-in names are in a video frame."""

from PyQt5.QtCore import QObject, QPointF, QRectF, Qt, QThread, QTimer, pyqtSignal, pyqtSlot
from PyQt5.QtGui import QColor, QFont, QImage, QPainter, QPen, QPixmap
from PyQt5.QtWidgets import (
    QAbstractItemView, QDialog, QDialogButtonBox, QHBoxLayout, QHeaderView, QLabel, QMessageBox,
    QPushButton, QSizePolicy, QSlider, QTableWidget, QTableWidgetItem, QVBoxLayout, QWidget
)

from burnin_ocr.autodetect import left_out_message
from burnin_ocr.regions import Box, MAX_BOXES, format_box
from burnin_ocr.video import VideoReader, frame_to_timecode

# One colour per box, used for its outline and its row in the table. All are
# light enough to show against a dark picture and to carry black text.
BOX_COLORS = ['#ffcc00', '#00d0ff', '#ff5fa2', '#7dff6a', '#ff8c1a', '#b18cff',
              '#00e6b0', '#ff5a4f', '#c8f03c', '#6ea8ff', '#f0a0ff', '#e6e6e6']

# Smallest box that can be drawn, as a fraction of the frame
MIN_BOX_SIZE = 0.01


class FramePreview(QWidget):
    """Shows a video frame and lets burn-in boxes be drawn, moved, resized and deleted on it."""

    boxes_changed = pyqtSignal()
    selection_changed = pyqtSignal(int)
    limit_reached = pyqtSignal()

    HANDLE_SIZE = 10  # Size in pixels of the corner handles of the selected box

    def __init__(self, parent=None):
        super().__init__(parent)
        self.pixmap = None
        self.boxes = []      # Box per burn-in box, as fractions of the frame
        self.selected = -1
        self._drag = None    # (kind, start point, box when the drag started, corner being dragged)
        self.setMinimumSize(480, 270)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Expanding)
        self.setMouseTracking(True)
        self.setFocusPolicy(Qt.StrongFocus)

    def set_frame(self, frame) -> None:
        """Show a frame, given as a BGR image."""
        height, width = frame.shape[:2]
        rgb = frame[:, :, ::-1].copy()
        image = QImage(rgb.data, width, height, 3 * width, QImage.Format_RGB888)
        self.pixmap = QPixmap.fromImage(image)
        self.update()

    def set_boxes(self, boxes) -> None:
        self.boxes = list(boxes)
        self.select(min(self.selected, len(self.boxes) - 1))
        self.boxes_changed.emit()
        self.update()

    def select(self, index: int) -> None:
        if index != self.selected:
            self.selected = index
            self.selection_changed.emit(index)
            self.update()

    def delete_selected(self) -> None:
        if 0 <= self.selected < len(self.boxes):
            del self.boxes[self.selected]
            self.select(-1)
            self.boxes_changed.emit()
            self.update()

    def image_rect(self) -> QRectF:
        """The part of the widget the frame is drawn in, keeping its shape."""
        if self.pixmap is None or self.pixmap.isNull():
            return QRectF(self.rect())
        scale = min(self.width() / self.pixmap.width(), self.height() / self.pixmap.height())
        width, height = self.pixmap.width() * scale, self.pixmap.height() * scale
        return QRectF((self.width() - width) / 2, (self.height() - height) / 2, width, height)

    def box_rect(self, box: Box) -> QRectF:
        """Where a box is drawn in the widget."""
        area = self.image_rect()
        return QRectF(area.x() + box.x * area.width(), area.y() + box.y * area.height(),
                      box.width * area.width(), box.height * area.height())

    def _fraction(self, point) -> QPointF:
        """Convert a point in the widget to fractions of the frame, kept inside it."""
        area = self.image_rect()
        return QPointF(min(1.0, max(0.0, (point.x() - area.x()) / max(1.0, area.width()))),
                       min(1.0, max(0.0, (point.y() - area.y()) / max(1.0, area.height()))))

    def _corner_at(self, point):
        """Return which corner handle of the selected box is at a point, as (x_side, y_side), or None."""
        if not 0 <= self.selected < len(self.boxes):
            return None
        rect = self.box_rect(self.boxes[self.selected])
        for x_side, x in ((0, rect.left()), (1, rect.right())):
            for y_side, y in ((0, rect.top()), (1, rect.bottom())):
                if abs(point.x() - x) <= self.HANDLE_SIZE and abs(point.y() - y) <= self.HANDLE_SIZE:
                    return x_side, y_side
        return None

    def _box_at(self, point) -> int:
        """Return the index of the box at a point, or -1. The selected box is checked first."""
        order = sorted(range(len(self.boxes)), key=lambda index: index != self.selected)
        for index in order:
            if self.box_rect(self.boxes[index]).contains(QPointF(point)):
                return index
        return -1

    def tag_rect(self, index: int) -> QRectF:
        """
        Where the number tag of a box is drawn, in widget pixels.

        The tag sits above the top left corner of the box so that it does not
        cover the name. A box at the top of the frame has no room there, so its
        tag goes under its bottom right corner, clear of the tag of a box
        stacked right below it.
        """
        rect = self.box_rect(self.boxes[index])
        width, height = (22 if index < 9 else 30), 20
        if rect.top() - height >= self.image_rect().top():
            return QRectF(rect.left(), rect.top() - height, width, height)
        return QRectF(rect.right() - width, rect.bottom(), width, height)

    def paintEvent(self, event) -> None:
        painter = QPainter(self)
        painter.fillRect(self.rect(), QColor('#202020'))
        if self.pixmap is not None:
            painter.setRenderHint(QPainter.SmoothPixmapTransform)
            painter.drawPixmap(self.image_rect(), self.pixmap, QRectF(self.pixmap.rect()))

        font = QFont(painter.font())
        font.setBold(True)
        painter.setFont(font)
        for index, box in enumerate(self.boxes):
            rect = self.box_rect(box)
            color = QColor(BOX_COLORS[index % len(BOX_COLORS)])
            painter.setPen(QPen(color, 3 if index == self.selected else 2))
            painter.setBrush(Qt.NoBrush)
            painter.drawRect(rect)

            tag = self.tag_rect(index)
            painter.fillRect(tag, color)
            painter.setPen(QColor('#000000'))
            painter.drawText(tag, Qt.AlignCenter, str(index + 1))

            if index == self.selected:
                half = self.HANDLE_SIZE / 2
                for corner in (rect.topLeft(), rect.topRight(), rect.bottomLeft(), rect.bottomRight()):
                    painter.fillRect(QRectF(corner.x() - half, corner.y() - half,
                                            self.HANDLE_SIZE, self.HANDLE_SIZE), color)
        painter.end()

    def mousePressEvent(self, event) -> None:
        if event.button() != Qt.LeftButton:
            return
        self.setFocus()
        point = event.pos()
        corner = self._corner_at(point)
        if corner is not None:
            self._drag = ('resize', self._fraction(point), self.boxes[self.selected], corner)
            return

        index = self._box_at(point)
        if index >= 0:
            self.select(index)
            self._drag = ('move', self._fraction(point), self.boxes[index], None)
        elif len(self.boxes) >= MAX_BOXES:
            self.limit_reached.emit()
        elif self.image_rect().contains(QPointF(point)):
            start = self._fraction(point)
            self.boxes.append(Box(start.x(), start.y(), 0.0, 0.0))
            self.select(len(self.boxes) - 1)
            self._drag = ('new', start, self.boxes[-1], None)

    def mouseMoveEvent(self, event) -> None:
        point = event.pos()
        if self._drag is None:
            # Show what a click here would do
            if self._corner_at(point) is not None:
                self.setCursor(Qt.SizeFDiagCursor if len(set(self._corner_at(point))) == 1 else Qt.SizeBDiagCursor)
            elif self._box_at(point) >= 0:
                self.setCursor(Qt.SizeAllCursor)
            else:
                self.setCursor(Qt.CrossCursor)
            return

        self._drag_to(point)

    def _drag_to(self, point) -> None:
        """Move, resize or draw the box being dragged so that it follows the pointer."""
        kind, start, original, corner = self._drag
        now = self._fraction(point)
        if kind == 'move':
            x = min(1.0 - original.width, max(0.0, original.x + now.x() - start.x()))
            y = min(1.0 - original.height, max(0.0, original.y + now.y() - start.y()))
            box = Box(x, y, original.width, original.height)
        else:
            if kind == 'new':
                fixed = start
            else:
                # The corner opposite the one being dragged stays where it is
                fixed = QPointF(original.x + (0 if corner[0] else original.width),
                                original.y + (0 if corner[1] else original.height))
            box = Box(min(fixed.x(), now.x()), min(fixed.y(), now.y()),
                      abs(now.x() - fixed.x()), abs(now.y() - fixed.y()))
        self.boxes[self.selected] = box
        self.update()

    def mouseReleaseEvent(self, event) -> None:
        if event.button() != Qt.LeftButton or self._drag is None:
            return
        # Finish at the point of release, in case the last movement was not reported
        self._drag_to(event.pos())
        kind = self._drag[0]
        self._drag = None
        box = self.boxes[self.selected]
        if box.width < MIN_BOX_SIZE or box.height < MIN_BOX_SIZE:
            if kind == 'new':
                # A click or a tiny drag is not a box
                del self.boxes[self.selected]
                self.select(-1)
            else:
                self.boxes[self.selected] = Box(box.x, box.y, max(box.width, MIN_BOX_SIZE),
                                                max(box.height, MIN_BOX_SIZE))
        self.boxes_changed.emit()
        self.update()

    def keyPressEvent(self, event) -> None:
        if event.key() in (Qt.Key_Delete, Qt.Key_Backspace):
            self.delete_selected()
        else:
            super().keyPressEvent(event)


class _Cancelled(Exception):
    """Raised inside the worker to stop a detection that is no longer wanted."""


class OcrWorker(QObject):
    """Runs OCR away from the interface thread: test reads of the boxes and box detection."""

    read_done = pyqtSignal(list)          # Text read in each box
    detected = pyqtSignal(list, int)      # Boxes found, and name fields left out for being over the limit
    detect_progress = pyqtSignal(int, int)
    failed = pyqtSignal(str)

    def __init__(self):
        super().__init__()
        self.engine = None
        self.cancelled = False

    def _engine(self):
        if self.engine is None:
            from burnin_ocr.engine import create_engine
            self.engine = create_engine()
        return self.engine

    @pyqtSlot(object, list)
    def read(self, frame, boxes) -> None:
        """Read the names in each box of one frame."""
        try:
            from burnin_ocr.tracker import read_box
            engine = self._engine()
            texts = []
            for box in boxes:
                names = read_box(frame, box, engine)
                texts.append(' | '.join(name for name, _ in names) if names else '(no name found here)')
            self.read_done.emit(texts)
        except Exception as e:
            self.failed.emit(str(e))

    @pyqtSlot(str)
    def detect(self, video_path: str) -> None:
        """Find the burn-in boxes of a video."""
        def progress(done: int, total: int) -> None:
            if self.cancelled:
                raise _Cancelled()
            self.detect_progress.emit(done, total)

        try:
            from burnin_ocr.autodetect import detect_name_fields, keep_most_seen
            engine = self._engine()
            with VideoReader(video_path) as reader:
                found = detect_name_fields(reader, engine, progress=progress)
            fields = keep_most_seen(found)
            self.detected.emit([field.box for field in fields], len(found) - len(fields))
        except _Cancelled:
            pass
        except Exception as e:
            self.failed.emit(str(e))


class BurnInBoxDialog(QDialog):
    """
    Dialog for marking where the burned-in names are in the frame.

    Args:
        video_path: The video to show
        boxes: Boxes to start with
        parent: Parent widget

    Raises:
        ValueError: If the video cannot be opened
        MissingDependencyError: If the video packages are not installed
    """

    read_requested = pyqtSignal(object, list)
    detect_requested = pyqtSignal(str)

    def __init__(self, video_path: str, boxes=None, parent=None):
        super().__init__(parent)
        self.setWindowTitle("Set Burn-in Boxes")
        self.resize(1000, 780)
        self.video_path = video_path
        self.reader = VideoReader(video_path)
        self.frame = None
        self._read_running = False
        self._read_wanted = False
        self._detecting = False
        self._ocr_available = True

        layout = QVBoxLayout(self)

        instructions = QLabel(
            f"Drag on the picture to draw a box around each burned-in file name (up to {MAX_BOXES}). "
            "Leave room for longer names. Drag a box to move it, or a corner to resize it. "
            "With no boxes set, the names are looked for automatically when the scan starts.")
        instructions.setWordWrap(True)
        layout.addWidget(instructions)

        self.preview = FramePreview()
        layout.addWidget(self.preview, 1)

        # Frame slider
        slider_layout = QHBoxLayout()
        self.frame_slider = QSlider(Qt.Horizontal)
        self.frame_slider.setRange(0, max(0, self.reader.frame_count - 1))
        self.frame_slider.setEnabled(self.reader.frame_count > 1)
        self.frame_label = QLabel()
        self.frame_label.setMinimumWidth(230)
        slider_layout.addWidget(QLabel("Frame:"))
        slider_layout.addWidget(self.frame_slider, 1)
        slider_layout.addWidget(self.frame_label)
        layout.addLayout(slider_layout)

        # Boxes and what is read in each on the frame shown
        self.box_table = QTableWidget(0, 3)
        self.box_table.setHorizontalHeaderLabels(["Box", "Position (X,Y,W,H)", "Reads on This Frame"])
        self.box_table.horizontalHeader().setSectionResizeMode(0, QHeaderView.ResizeToContents)
        self.box_table.horizontalHeader().setSectionResizeMode(1, QHeaderView.ResizeToContents)
        self.box_table.horizontalHeader().setSectionResizeMode(2, QHeaderView.Stretch)
        self.box_table.verticalHeader().setVisible(False)
        self.box_table.setEditTriggers(QAbstractItemView.NoEditTriggers)
        self.box_table.setSelectionBehavior(QAbstractItemView.SelectRows)
        self.box_table.setSelectionMode(QAbstractItemView.SingleSelection)
        self.box_table.setFixedHeight(150)
        layout.addWidget(self.box_table)

        # Box buttons
        buttons_layout = QHBoxLayout()
        self.detect_button = QPushButton("Auto-Detect")
        self.detect_button.setToolTip("Look through the video for text that stays in place and changes like a file name")
        self.delete_button = QPushButton("Delete Box")
        self.clear_button = QPushButton("Clear All")
        self.status_label = QLabel()
        self.status_label.setWordWrap(True)  # The auto-detect messages can run long
        buttons_layout.addWidget(self.detect_button)
        buttons_layout.addWidget(self.delete_button)
        buttons_layout.addWidget(self.clear_button)
        buttons_layout.addWidget(self.status_label, 1)
        layout.addLayout(buttons_layout)

        button_box = QDialogButtonBox(QDialogButtonBox.Ok | QDialogButtonBox.Cancel)
        button_box.accepted.connect(self.accept)
        button_box.rejected.connect(self.reject)
        layout.addWidget(button_box)

        # OCR runs on its own thread so the dialog stays responsive
        self.worker_thread = QThread(self)
        self.worker = OcrWorker()
        self.worker.moveToThread(self.worker_thread)
        self.read_requested.connect(self.worker.read)
        self.detect_requested.connect(self.worker.detect)
        self.worker.read_done.connect(self._read_finished)
        self.worker.detected.connect(self._detect_finished)
        self.worker.detect_progress.connect(self._detect_progress)
        self.worker.failed.connect(self._ocr_failed)
        self.worker_thread.start()

        # Wait for the boxes and the slider to settle before reading
        self.read_timer = QTimer(self)
        self.read_timer.setSingleShot(True)
        self.read_timer.setInterval(300)
        self.read_timer.timeout.connect(self._request_read)

        self.frame_slider.valueChanged.connect(self.show_frame)
        self.preview.boxes_changed.connect(self._boxes_changed)
        self.preview.selection_changed.connect(self._selection_changed)
        self.preview.limit_reached.connect(
            lambda: self.status_label.setText(f"At most {MAX_BOXES} boxes can be set. Delete one to draw another."))
        self.box_table.itemSelectionChanged.connect(self._table_selection_changed)
        self.detect_button.clicked.connect(self.auto_detect)
        self.delete_button.clicked.connect(self.preview.delete_selected)
        self.clear_button.clicked.connect(lambda: self.preview.set_boxes([]))

        self.preview.set_boxes(boxes or [])
        # Start in the middle, where a burn-in is more likely than on the first frame
        middle = self.reader.frame_count // 2
        if middle == self.frame_slider.value():
            self.show_frame(middle)
        else:
            self.frame_slider.setValue(middle)

    def boxes(self):
        """The boxes set in the dialog."""
        return list(self.preview.boxes)

    def show_frame(self, frame_index: int) -> None:
        """Show a frame of the video."""
        frame = self.reader.read_frame(frame_index)
        if frame is None:
            self.frame_label.setText(f"Frame {frame_index + 1} could not be read")
            return
        self.frame = frame
        self.preview.set_frame(frame)
        timecode = frame_to_timecode(frame_index, self.reader.fps)
        self.frame_label.setText(f"{timecode}  (frame {frame_index + 1} of {max(1, self.reader.frame_count)})")
        self.read_timer.start()

    def auto_detect(self) -> None:
        """Look for the burn-in boxes in the video."""
        if self.preview.boxes:
            reply = QMessageBox.question(
                self, "Auto-Detect", "Replace the boxes already set with the ones found automatically?",
                QMessageBox.Yes | QMessageBox.No, QMessageBox.No)
            if reply != QMessageBox.Yes:
                return
        self._detecting = True
        self.detect_button.setEnabled(False)
        self.status_label.setText("Looking for burn-in names...")
        self.detect_requested.emit(self.video_path)

    def _detect_progress(self, done: int, total: int) -> None:
        self.status_label.setText(f"Looking for burn-in names... {done * 100 // max(1, total)}%")

    def _detect_finished(self, boxes, left_out: int = 0) -> None:
        self._detecting = False
        self.detect_button.setEnabled(True)
        if boxes:
            self.preview.set_boxes(boxes)
            count = len(boxes)
            status = f"Found {count} box{'es' if count != 1 else ''}. Check them against the picture."
            if left_out:
                status += f" {left_out_message(left_out)}"
            self.status_label.setText(status)
        else:
            self.status_label.setText("No burn-in names were found. Draw the boxes by hand.")

    def _ocr_failed(self, message: str) -> None:
        self._detecting = False
        self._read_running = False
        self._ocr_available = False
        self.detect_button.setEnabled(False)
        self.status_label.setText(message)
        for row in range(self.box_table.rowCount()):
            self.box_table.item(row, 2).setText("(not available)")

    def _boxes_changed(self) -> None:
        """Rebuild the table when boxes are added, changed or removed."""
        boxes = self.preview.boxes
        self.box_table.blockSignals(True)
        self.box_table.setRowCount(len(boxes))
        for row, box in enumerate(boxes):
            number = QTableWidgetItem(f" {row + 1} ")
            number.setBackground(QColor(BOX_COLORS[row % len(BOX_COLORS)]))
            number.setForeground(QColor('#000000'))
            number.setTextAlignment(Qt.AlignCenter)
            self.box_table.setItem(row, 0, number)
            self.box_table.setItem(row, 1, QTableWidgetItem(format_box(box)))
            self.box_table.setItem(row, 2, QTableWidgetItem("" if self._ocr_available else "(not available)"))
        self.box_table.blockSignals(False)
        self._selection_changed(self.preview.selected)
        self.status_label.setText("" if boxes or self._detecting else "No boxes set: they will be found automatically.")
        self.read_timer.start()

    def _selection_changed(self, index: int) -> None:
        self.box_table.blockSignals(True)
        if 0 <= index < self.box_table.rowCount():
            self.box_table.selectRow(index)
        else:
            self.box_table.clearSelection()
        self.box_table.blockSignals(False)
        self.delete_button.setEnabled(index >= 0)

    def _table_selection_changed(self) -> None:
        rows = self.box_table.selectionModel().selectedRows()
        self.preview.select(rows[0].row() if rows else -1)

    def _request_read(self) -> None:
        """Ask for the boxes to be read on the frame shown."""
        if not self._ocr_available or self.frame is None or not self.preview.boxes:
            return
        if self._read_running:
            # Read again when the read in progress is done
            self._read_wanted = True
            return
        self._read_running = True
        self._read_boxes = list(self.preview.boxes)
        self.read_requested.emit(self.frame, self._read_boxes)

    def _read_finished(self, texts) -> None:
        self._read_running = False
        if self._read_wanted:
            self._read_wanted = False
            self._request_read()
        if self._read_boxes == self.preview.boxes:
            for row, text in enumerate(texts):
                self.box_table.item(row, 2).setText(text)

    def done(self, result: int) -> None:
        """Stop the OCR thread and release the video when the dialog closes."""
        self.read_timer.stop()
        self.worker.cancelled = True
        self.worker_thread.quit()
        self.worker_thread.wait()
        self.reader.close()
        super().done(result)
