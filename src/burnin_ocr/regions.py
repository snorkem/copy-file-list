"""Burn-in boxes: the areas of the frame that are scanned for text."""

from typing import List, NamedTuple, Tuple

# Most burn-in boxes that can be scanned in one video. Each box adds to the
# time a scan takes, so the limit also keeps a scan from running far longer
# than the video itself.
MAX_BOXES = 12


class Box(NamedTuple):
    """An area of the frame, as fractions (0-1) of the frame's width and height."""
    x: float
    y: float
    width: float
    height: float

    def to_pixels(self, frame_width: int, frame_height: int) -> Tuple[int, int, int, int]:
        """Return the box as (left, top, right, bottom) pixel edges, kept inside the frame."""
        left = max(0, min(frame_width - 1, int(round(self.x * frame_width))))
        top = max(0, min(frame_height - 1, int(round(self.y * frame_height))))
        right = max(left + 1, min(frame_width, int(round((self.x + self.width) * frame_width))))
        bottom = max(top + 1, min(frame_height, int(round((self.y + self.height) * frame_height))))
        return left, top, right, bottom

    @classmethod
    def from_pixels(cls, left: float, top: float, right: float, bottom: float,
                    frame_width: int, frame_height: int) -> 'Box':
        """Create a box from pixel edges, kept inside the frame."""
        left, right = sorted((max(0.0, min(frame_width, left)), max(0.0, min(frame_width, right))))
        top, bottom = sorted((max(0.0, min(frame_height, top)), max(0.0, min(frame_height, bottom))))
        return cls(left / frame_width, top / frame_height,
                   (right - left) / frame_width, (bottom - top) / frame_height)


def parse_box(text: str) -> Box:
    """
    Parse a box written as "X,Y,W,H" in fractions of the frame.

    Args:
        text: Box text, e.g. "0.02,0.03,0.40,0.08"

    Returns:
        The parsed Box

    Raises:
        ValueError: If the text is not four numbers describing an area inside the frame
    """
    parts = [part.strip() for part in text.split(',')]
    if len(parts) != 4:
        raise ValueError(f"Burn-in box must be four numbers X,Y,W,H: {text}")
    try:
        x, y, width, height = (float(part) for part in parts)
    except ValueError:
        raise ValueError(f"Burn-in box must be four numbers X,Y,W,H: {text}")

    if not (0 <= x < 1 and 0 <= y < 1 and width > 0 and height > 0):
        raise ValueError(f"Burn-in box values must be fractions of the frame between 0 and 1: {text}")
    # Allow for rounding in boxes that reach the frame edge
    if x + width > 1.001 or y + height > 1.001:
        raise ValueError(f"Burn-in box extends outside the frame: {text}")
    return Box(x, y, min(width, 1 - x), min(height, 1 - y))


def format_box(box: Box) -> str:
    """Format a box as "X,Y,W,H", the form parse_box reads."""
    return ','.join(f"{value:.4f}" for value in box)


def validate_boxes(boxes: List[Box]) -> None:
    """Raise ValueError if there are more boxes than can be scanned."""
    if len(boxes) > MAX_BOXES:
        raise ValueError(f"At most {MAX_BOXES} burn-in boxes can be scanned, but {len(boxes)} were given")
