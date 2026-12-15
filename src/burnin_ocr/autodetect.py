"""Finding the burn-in boxes in a video automatically."""

import math
import re
from typing import Callable, List, NamedTuple, Optional

from .cleanup import clean_text, is_timecode
from .engine import OCREngine, Rect, group_pieces, union
from .regions import Box, MAX_BOXES
from .video import VideoReader

# Frames sampled through the video to look for text
SAMPLE_COUNT = 20

# Share of the sampled frames text must appear in, at the same place, to count
# as a burn-in rather than text in the picture
MIN_PERSISTENCE = 0.3

# Text that looks like a filename: it has a digit, an underscore or an extension
FILENAME_HINT = re.compile(r'\d|_|\.\w{2,4}$')


class DetectedField(NamedTuple):
    """A place in the frame where text stays put through the video."""
    box: Box
    kind: str      # 'name', 'timecode', 'static' or 'other'
    seen_in: int   # Sampled frames the text appeared in
    samples: int   # Sampled frames examined
    example: str   # One of the texts read there


class _Cluster:
    """Text found at the same place in several sampled frames."""

    def __init__(self, rect: Rect, text: str, sample: int):
        self.rect = rect
        self.rects = [rect]
        self.texts = [text]
        self.samples = {sample}

    def matches(self, rect: Rect) -> bool:
        """Check whether text sits on the same row and overlaps this cluster."""
        centre_gap = abs((rect.top + rect.bottom) - (self.rect.top + self.rect.bottom)) / 2
        same_row = centre_gap < 0.6 * min(rect.height, self.rect.height)
        return same_row and rect.left < self.rect.right and self.rect.left < rect.right

    def add(self, rect: Rect, text: str, sample: int) -> None:
        self.rect = union(self.rect, rect)
        self.rects.append(rect)
        self.texts.append(text)
        self.samples.add(sample)

    def kind(self) -> str:
        """Classify the text: a name that changes, a timecode, static text or something else."""
        if sum(is_timecode(text) for text in self.texts) >= len(self.texts) / 2:
            return 'timecode'
        names = [clean_text(text) for text in self.texts]
        # Counters and other text with no letters are not names
        if sum(any(char.isalpha() for char in name) for name in names) < len(names) / 2:
            return 'other'
        if len(set(names)) == 1 and len(self.samples) > 1:
            return 'static'
        return 'name'

    def filename_score(self) -> float:
        """Share of the texts that look like filenames."""
        return sum(bool(FILENAME_HINT.search(text)) for text in self.texts) / len(self.texts)


def detect_fields(reader: VideoReader, engine: OCREngine, sample_count: int = SAMPLE_COUNT,
                  progress: Optional[Callable[[int, int], None]] = None) -> List[DetectedField]:
    """
    Find where text stays in the same place through a video.

    Args:
        reader: The video to examine
        engine: OCR engine used to find and read text
        sample_count: Number of frames to sample
        progress: Called with (samples_done, sample_count) after each sampled frame

    Returns:
        The fields found, sorted top to bottom, then left to right
    """
    clusters = []
    samples = 0
    for sample, (frame_index, frame) in enumerate(reader.sample_frames(sample_count)):
        samples += 1
        pieces = engine.find_text(frame)
        rects = [piece.rect for piece in pieces]
        for indexes in group_pieces(rects):
            rect = rects[indexes[0]]
            for index in indexes[1:]:
                rect = union(rect, rects[index])
            text = ' '.join(pieces[index].text for index in indexes)

            for cluster in clusters:
                if cluster.matches(rect):
                    cluster.add(rect, text, sample)
                    break
            else:
                clusters.append(_Cluster(rect, text, sample))
        if progress:
            progress(sample + 1, sample_count)

    # Burn-ins stay put; text in the picture comes and goes
    needed = max(2, math.ceil(MIN_PERSISTENCE * samples)) if samples > 1 else 1
    clusters = [cluster for cluster in clusters if len(cluster.samples) >= needed]

    fields = []
    for cluster in clusters:
        box = _box_for(cluster, clusters, reader.width, reader.height)
        fields.append(DetectedField(box, cluster.kind(), len(cluster.samples), samples, cluster.texts[0]))
    return sorted(fields, key=lambda field: (round(field.box.y, 2), field.box.x))


def detect_name_fields(reader: VideoReader, engine: OCREngine, sample_count: int = SAMPLE_COUNT,
                       progress: Optional[Callable[[int, int], None]] = None) -> List[DetectedField]:
    """
    Find every field that holds names.

    Timecodes and counters are left out. Text that never changes (a watermark
    or sequence name) is only used when no field changes, as in a video of a
    single clip.

    Args:
        reader: The video to examine
        engine: OCR engine used to find and read text
        sample_count: Number of frames to sample
        progress: Called with (samples_done, sample_count) after each sampled frame

    Returns:
        The name fields found, sorted top to bottom, then left to right
    """
    fields = detect_fields(reader, engine, sample_count, progress)
    names = [field for field in fields if field.kind == 'name']
    if not names:
        names = [field for field in fields
                 if field.kind == 'static' and FILENAME_HINT.search(field.example)]
    return names


def keep_most_seen(fields: List[DetectedField], max_boxes: int = MAX_BOXES) -> List[DetectedField]:
    """
    Cut a list of fields down to the most that can be scanned.

    Args:
        fields: The fields found
        max_boxes: Most fields to keep

    Returns:
        Up to max_boxes fields, the ones seen most often, sorted top to
        bottom, then left to right
    """
    kept = sorted(fields, key=lambda field: -field.seen_in)[:max_boxes]
    return sorted(kept, key=lambda field: (round(field.box.y, 2), field.box.x))


def left_out_message(left_out: int, max_boxes: int = MAX_BOXES) -> str:
    """
    Say that more name fields were found than can be scanned.

    Args:
        left_out: Number of name fields that were not kept
        max_boxes: Most fields that can be scanned

    Returns:
        The message, or an empty string if no field was left out
    """
    if left_out <= 0:
        return ''
    found = '1 more name field was found' if left_out == 1 else f"{left_out} more name fields were found"
    return (f"{found} than the {max_boxes} that can be scanned, and {'was' if left_out == 1 else 'were'} left out. "
            f"Set the burn-in boxes by hand to choose which are read.")


def detect_boxes(reader: VideoReader, engine: OCREngine, max_boxes: int = MAX_BOXES,
                 sample_count: int = SAMPLE_COUNT,
                 progress: Optional[Callable[[int, int], None]] = None) -> List[DetectedField]:
    """
    Find the burn-in boxes that hold names.

    Args:
        reader: The video to examine
        engine: OCR engine used to find and read text
        max_boxes: Most boxes to return
        sample_count: Number of frames to sample
        progress: Called with (samples_done, sample_count) after each sampled frame

    Returns:
        Up to max_boxes name fields, sorted top to bottom, then left to right
    """
    return keep_most_seen(detect_name_fields(reader, engine, sample_count, progress), max_boxes)


def _box_for(cluster: _Cluster, clusters: List[_Cluster], frame_width: int, frame_height: int) -> Box:
    """Build the box to scan for a cluster, with room for names longer than those sampled."""
    rect = cluster.rect
    line_height = max(member.height for member in cluster.rects)
    pad = 0.5 * line_height

    # Names grow away from the edge they are aligned to
    left_spread = max(member.left for member in cluster.rects) - min(member.left for member in cluster.rects)
    right_spread = max(member.right for member in cluster.rects) - min(member.right for member in cluster.rects)
    room = 0.4 * rect.width
    grow_left = room if left_spread > line_height else 0
    grow_right = room if right_spread > line_height else 0
    if not grow_left and not grow_right:
        grow_left = grow_right = room / 2

    left = rect.left - pad - grow_left
    right = rect.right + pad + grow_right
    top = rect.top - pad
    bottom = rect.bottom + pad

    # Stop short of other fields, such as a timecode beside or under the name
    for other in clusters:
        if other is cluster:
            continue
        same_row = other.rect.top < rect.bottom and rect.top < other.rect.bottom
        same_column = other.rect.left < right and left < other.rect.right
        if same_row and other.rect.right <= rect.left:
            left = max(left, (other.rect.right + rect.left) / 2)
        elif same_row and other.rect.left >= rect.right:
            right = min(right, (other.rect.left + rect.right) / 2)
        elif same_column and other.rect.bottom <= rect.top:
            top = max(top, (other.rect.bottom + rect.top) / 2)
        elif same_column and other.rect.top >= rect.bottom:
            bottom = min(bottom, (other.rect.top + rect.bottom) / 2)

    return Box.from_pixels(left, top, right, bottom, frame_width, frame_height)
