"""Dialog for checking the names read from a burn-in before files are copied."""

from PyQt5.QtCore import Qt
from PyQt5.QtGui import QColor
from PyQt5.QtWidgets import (
    QAbstractItemView, QDialog, QDialogButtonBox, QHBoxLayout, QHeaderView, QLabel, QPushButton,
    QTableWidget, QTableWidgetItem, QVBoxLayout
)

COLUMNS = ["Name", "Box", "First Seen", "Frames Seen", "Confidence", "Note"]

# Names read with less confidence than this are pointed out
LOW_CONFIDENCE = 0.90


class ReviewDialog(QDialog):
    """
    Lists the names read from a burn-in so they can be checked and edited before copying.

    Names that were accepted start ticked. Spellings that were merged into
    another name or rejected as misreads are listed unticked, so that one can
    be ticked if it turns out to be right.

    Args:
        rows: Rows of the burn-in report, as read by burnin_ocr.scanner.read_report
        video_name: Name of the video the names were read from
        parent: Parent widget
    """

    def __init__(self, rows, video_name: str = '', parent=None):
        super().__init__(parent)
        self.setWindowTitle("Review Burn-in Names")
        self.resize(1000, 600)

        layout = QVBoxLayout(self)

        accepted = sum(1 for row in rows if row.get('Status') == 'accepted')
        source = f" from {video_name}" if video_name else ""
        instructions = QLabel(
            f"{accepted} name{'s were' if accepted != 1 else ' was'} read{source}. Only ticked names are searched for. "
            "Double-click a name to correct it. Spellings merged into another name are listed unticked: "
            "tick one if it is really a different file. Readings rejected as misreads are listed unticked too.")
        instructions.setWordWrap(True)
        layout.addWidget(instructions)

        self.table = QTableWidget(0, len(COLUMNS))
        self.table.setHorizontalHeaderLabels(COLUMNS)
        self.table.horizontalHeader().setSectionResizeMode(0, QHeaderView.Stretch)
        for column in range(1, len(COLUMNS) - 1):
            self.table.horizontalHeader().setSectionResizeMode(column, QHeaderView.ResizeToContents)
        self.table.horizontalHeader().setSectionResizeMode(len(COLUMNS) - 1, QHeaderView.ResizeToContents)
        self.table.verticalHeader().setVisible(False)
        self.table.setSelectionBehavior(QAbstractItemView.SelectRows)
        layout.addWidget(self.table, 1)

        # Accepted names first, then the spellings set aside, each in the order they appeared
        ordered = [row for row in rows if row.get('Status') == 'accepted']
        ordered += [row for row in rows if row.get('Status') != 'accepted']
        for row in ordered:
            self._add_row(row)

        buttons_layout = QHBoxLayout()
        add_button = QPushButton("Add Name")
        add_button.setToolTip("Add a name the burn-in scan missed")
        add_button.clicked.connect(self.add_name)
        remove_button = QPushButton("Remove Selected")
        remove_button.clicked.connect(self.remove_selected)
        tick_all_button = QPushButton("Tick All")
        tick_all_button.clicked.connect(lambda: self._tick_all(True))
        untick_all_button = QPushButton("Untick All")
        untick_all_button.clicked.connect(lambda: self._tick_all(False))
        self.count_label = QLabel()
        buttons_layout.addWidget(add_button)
        buttons_layout.addWidget(remove_button)
        buttons_layout.addWidget(tick_all_button)
        buttons_layout.addWidget(untick_all_button)
        buttons_layout.addStretch()
        buttons_layout.addWidget(self.count_label)
        layout.addLayout(buttons_layout)

        self.button_box = QDialogButtonBox(QDialogButtonBox.Ok | QDialogButtonBox.Cancel)
        self.button_box.button(QDialogButtonBox.Ok).setText("Continue")
        self.button_box.accepted.connect(self.accept)
        self.button_box.rejected.connect(self.reject)
        layout.addWidget(self.button_box)

        self.table.itemChanged.connect(self._update_count)
        self._update_count()

    def _add_row(self, row) -> None:
        """Add a row of the burn-in report to the table."""
        status = row.get('Status', '')
        is_accepted = status == 'accepted'
        position = self.table.rowCount()
        self.table.insertRow(position)

        name_item = QTableWidgetItem(row.get('Name', ''))
        name_item.setFlags(name_item.flags() | Qt.ItemIsUserCheckable | Qt.ItemIsEditable)
        name_item.setCheckState(Qt.Checked if is_accepted else Qt.Unchecked)
        name_item.setToolTip(row.get('Name', ''))
        self.table.setItem(position, 0, name_item)

        # The report's status, without its "rejected:" label
        note = '' if is_accepted else status.replace('rejected: ', '')
        for column, text in enumerate([row.get('Box', ''), row.get('First Seen', ''), row.get('Frames Seen', ''),
                                       row.get('Confidence', ''), note], start=1):
            item = QTableWidgetItem(text)
            item.setFlags(item.flags() & ~Qt.ItemIsEditable)
            self.table.setItem(position, column, item)

        try:
            low_confidence = float(row.get('Confidence', '')) < LOW_CONFIDENCE
        except ValueError:
            low_confidence = False
        if low_confidence:
            confidence_item = self.table.item(position, 4)
            confidence_item.setBackground(QColor('#ffd27f'))
            confidence_item.setForeground(QColor('#000000'))
            confidence_item.setToolTip("Read with low confidence: check this name")
            if is_accepted:
                self.table.item(position, 5).setText('low confidence')

        if not is_accepted:
            # Grey out the spellings that were set aside
            grey = self.palette().color(self.palette().Disabled, self.palette().Text)
            for column in range(len(COLUMNS)):
                if not (column == 4 and low_confidence):
                    self.table.item(position, column).setForeground(grey)

    def add_name(self) -> None:
        """Add an empty, ticked row and start editing its name."""
        self._add_row({'Name': '', 'Status': 'accepted'})
        position = self.table.rowCount() - 1
        self.table.item(position, 5).setText('added by hand')
        self.table.scrollToBottom()
        self.table.setCurrentCell(position, 0)
        self.table.editItem(self.table.item(position, 0))

    def remove_selected(self) -> None:
        """Remove the selected rows from the list."""
        rows = sorted({index.row() for index in self.table.selectedIndexes()}, reverse=True)
        for row in rows:
            self.table.removeRow(row)
        self._update_count()

    def _tick_all(self, ticked: bool) -> None:
        self.table.blockSignals(True)
        for row in range(self.table.rowCount()):
            self.table.item(row, 0).setCheckState(Qt.Checked if ticked else Qt.Unchecked)
        self.table.blockSignals(False)
        self._update_count()

    def _update_count(self, *_) -> None:
        count = len(self.names())
        self.count_label.setText(f"{count} name{'s' if count != 1 else ''} to search for")
        self.button_box.button(QDialogButtonBox.Ok).setEnabled(count > 0)

    def names(self):
        """The ticked names, in the order listed, without blanks or repeats."""
        names = []
        for row in range(self.table.rowCount()):
            item = self.table.item(row, 0)
            name = item.text().strip()
            if item.checkState() == Qt.Checked and name and name not in names:
                names.append(name)
        return names
