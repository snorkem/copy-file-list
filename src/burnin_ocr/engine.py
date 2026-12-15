"""OCR engines: finding and reading text in images."""

from typing import List, NamedTuple, Tuple

from . import require


class Rect(NamedTuple):
    """A rectangle in pixels."""
    left: int
    top: int
    right: int
    bottom: int

    @property
    def width(self) -> int:
        return self.right - self.left

    @property
    def height(self) -> int:
        return self.bottom - self.top


class TextLine(NamedTuple):
    """A line of text found in an image."""
    rect: Rect
    text: str
    confidence: float


class OCREngine:
    """Interface for OCR engines."""

    def find_lines(self, image) -> List[Rect]:
        """Return the bounds of each line of text in a small image, top to bottom."""
        raise NotImplementedError

    def read_line(self, image) -> Tuple[str, float]:
        """Read an image holding a single line of text. Returns (text, confidence)."""
        raise NotImplementedError

    def find_text(self, image) -> List[TextLine]:
        """Find and read all text in a full frame."""
        raise NotImplementedError


def group_pieces(pieces: List[Rect]) -> List[List[int]]:
    """
    Group pieces of text that sit side by side on the same row.

    Text detectors often split a filename at underscores or spaces. Pieces on
    the same row belong together unless the gap between them is wide enough
    to mean they are separate fields.

    Args:
        pieces: Bounds of the detected pieces of text

    Returns:
        Groups of indexes into pieces, each ordered left to right
    """
    groups = []  # [bounds of the group, indexes of its pieces]
    for index in sorted(range(len(pieces)), key=lambda i: pieces[i].left):
        piece = pieces[index]
        for group in groups:
            line = group[0]
            overlap = min(piece.bottom, line.bottom) - max(piece.top, line.top)
            same_row = overlap > 0.5 * min(piece.height, line.height)
            gap = piece.left - line.right
            if same_row and gap < 1.5 * max(piece.height, line.height):
                group[0] = union(line, piece)
                group[1].append(index)
                break
        else:
            groups.append([piece, [index]])
    return [indexes for _, indexes in groups]


def union(first: Rect, second: Rect) -> Rect:
    """Return the smallest rectangle holding both rectangles."""
    return Rect(min(first.left, second.left), min(first.top, second.top),
                max(first.right, second.right), max(first.bottom, second.bottom))


def group_into_lines(pieces: List[Rect]) -> List[Rect]:
    """Join pieces of text into lines, sorted top to bottom, then left to right."""
    lines = []
    for indexes in group_pieces(pieces):
        line = pieces[indexes[0]]
        for index in indexes[1:]:
            line = union(line, pieces[index])
        lines.append(line)
    return sorted(lines, key=lambda rect: (rect.top, rect.left))


class RapidOCREngine(OCREngine):
    """OCR with RapidOCR (PP-OCR models run by ONNX Runtime)."""

    # Longest side, in pixels, a burn-in box is scaled down to before detection.
    # The detector's default instead enlarges small images, which makes
    # detection inside a box many times slower than on a full frame.
    BOX_DETECTION_SIZE = 960

    def __init__(self):
        require('onnxruntime')
        rapidocr = require('rapidocr')
        self.numpy = require('numpy')
        quiet = {'Global.log_level': 'critical'}
        self.box_engine = rapidocr.RapidOCR(params={
            **quiet, 'Det.limit_type': 'max', 'Det.limit_side_len': self.BOX_DETECTION_SIZE})
        self._rapidocr = rapidocr
        self._quiet = quiet
        self._frame_engine = None  # Created on first use; only auto-detect needs it

    def find_lines(self, image) -> List[Rect]:
        result = self.box_engine(image, use_det=True, use_cls=False, use_rec=False)
        return group_into_lines(self._rects(result))

    def read_line(self, image) -> Tuple[str, float]:
        result = self.box_engine(image, use_det=False, use_cls=False, use_rec=True)
        if not result.txts:
            return '', 0.0
        return result.txts[0].strip(), float(result.scores[0])

    def find_text(self, image) -> List[TextLine]:
        if self._frame_engine is None:
            self._frame_engine = self._rapidocr.RapidOCR(params=self._quiet)
        result = self._frame_engine(image, use_det=True, use_cls=False, use_rec=True)
        if not result.txts:
            return []
        return [TextLine(rect, text.strip(), float(score))
                for rect, text, score in zip(self._rects(result), result.txts, result.scores)]

    def _rects(self, result) -> List[Rect]:
        """Convert the four-cornered boxes RapidOCR returns into rectangles."""
        if result.boxes is None or len(result.boxes) == 0:
            return []
        rects = []
        for corners in result.boxes:
            corners = self.numpy.asarray(corners)
            left, top = corners.min(axis=0)
            right, bottom = corners.max(axis=0)
            rects.append(Rect(int(left), int(top), int(right) + 1, int(bottom) + 1))
        return rects


def create_engine() -> OCREngine:
    """
    Create the OCR engine.

    Raises:
        MissingDependencyError: If the OCR packages are not installed
    """
    return RapidOCREngine()
