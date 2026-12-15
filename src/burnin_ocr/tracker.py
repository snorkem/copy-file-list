"""Following the text in one burn-in box through a video."""

from typing import List, NamedTuple, Tuple

from . import require
from .cleanup import clean_text, lookalike_key
from .engine import OCREngine, Rect
from .regions import Box


class Sighting(NamedTuple):
    """A name read from a burn-in box."""
    name: str
    box_index: int
    first_frame: int
    frames_seen: int
    reads: int
    confidence: float


class BoxTracker:
    """
    Follows the text in one burn-in box, reading it with OCR only when it changes.

    Every frame is compared with the frame of the last read, in two ways:

    - Have pixels of the name stopped being text-bright? Only pixels that
      have stayed text-bright since the name appeared are followed, so
      picture moving behind the text (with no backing, or a semi-transparent
      one) does not set this off, and a new name is caught on its first frame.
    - Has something text-bright appeared beside the name, or in an empty box?
      Moving picture can set this off, so reads started this way are spaced
      out while they keep finding the same text.

    A false alarm only costs an extra read; it cannot add a name.
    """

    # Frames between reads when nothing appears to change, as a safety net for
    # changes too small for the pixel comparison to notice
    SAFETY_INTERVAL = 12

    # Extra reads on the frames after the reading changes, to confirm it
    CONFIRM_READS = 2

    # A name must be read this many times in a row to count. A real name is
    # always read at least this often (the first read plus its confirmations);
    # a reading that keeps changing is a misread.
    MIN_RUN = CONFIRM_READS + 1

    # Brightness of the text used until some text has been read
    DEFAULT_TEXT_LEVEL = 240

    # Shares of the text's brightness: above BRIGHT_LEVEL a pixel counts as
    # text, below DARK_LEVEL as background, and the pixels followed as part of
    # a name start above GLYPH_LEVEL
    GLYPH_LEVEL = 0.9
    BRIGHT_LEVEL = 0.75
    DARK_LEVEL = 0.5

    def __init__(self, box: Box, box_index: int, engine: OCREngine):
        self.numpy = require('numpy')
        self.cv2 = require('cv2')
        self.box = box
        self.box_index = box_index
        self.engine = engine

        self.read_count = 0
        self.last_frame = -1
        self._reads = []  # (frame_index, [(name, confidence), ...]) for each read

        # State of the last read
        self._reference = None  # Brightness of the box at the last read
        self._name_rects = []  # Where the names were at the last read
        self._glyphs = None  # Pixels of the names: text-bright ever since the names appeared
        self._check_mask = None  # Pixels watched for new text
        self._bright = 0.0  # Brightness above which a pixel counts as text
        self._dark = 0.0  # Brightness below which a pixel counts as background
        self._min_pixels = 0  # Changed pixels needed to call the text changed
        self._last_key = None  # The last reading, with look-alike characters folded
        self._last_read_frame = -1
        self._confirm_left = 0
        self._backoff = 0  # Fewest frames between reads set off by new bright pixels
        self._kernel = self.numpy.ones((2, 2), self.numpy.uint8)

    def process(self, frame_index: int, frame) -> None:
        """
        Check one frame, reading the box if its text may have changed.

        Args:
            frame_index: Index of the frame in the video
            frame: The frame as a BGR image
        """
        left, top, right, bottom = self.box.to_pixels(frame.shape[1], frame.shape[0])
        crop = frame[top:bottom, left:right]
        # Brightest colour channel, so coloured text counts as bright
        brightness = crop.max(axis=2) if crop.ndim == 3 else crop

        since_read = frame_index - self._last_read_frame
        if self._reference is None:
            self._read(frame_index, crop, brightness, find_lines=True)
        elif self._confirm_left > 0 or since_read >= self.SAFETY_INTERVAL or self._name_gone(brightness):
            self._read(frame_index, crop, brightness, find_lines=False)
        elif since_read >= self._backoff and self._text_appeared(brightness):
            self._read(frame_index, crop, brightness, find_lines=True, spaced_out=True)
        self.last_frame = frame_index

    def _name_gone(self, brightness) -> bool:
        """Compare the box with the last read: have pixels of the names stopped being text-bright?"""
        gone = self._glyphs & (brightness < self._bright)
        return self.numpy.count_nonzero(gone) > self._min_pixels

    def _text_appeared(self, brightness) -> bool:
        """Compare the box with the last read: have dark pixels turned text-bright?"""
        appeared = (brightness > self._bright) & (self._reference < self._dark) & self._check_mask
        # Ignore isolated specks of noise
        appeared = self.cv2.morphologyEx(appeared.astype(self.numpy.uint8), self.cv2.MORPH_OPEN, self._kernel)
        return self.numpy.count_nonzero(appeared) > self._min_pixels

    def _read(self, frame_index: int, crop, brightness, find_lines: bool, spaced_out: bool = False) -> None:
        """
        Read the text in the box and make this frame the new reference.

        Args:
            frame_index: Index of the frame in the video
            crop: The box cut from the frame
            brightness: Brightness of each pixel of the box
            find_lines: Look for the lines of text again, rather than first
                trying the places they were in at the last read
            spaced_out: The read was set off by new bright pixels, so wait
                longer before the next one if the text turns out unchanged
        """
        names = None
        if not find_lines and self._name_rects:
            # Read the same lines again. Finding the lines is the slow part
            # and is only repeated if the text differs.
            names = self._read_lines(crop, self._name_rects)[0]
            if self._key(names) != self._last_key:
                names = None
        if names is None:
            names, name_rects, other_rects = self._read_lines(crop, self.engine.find_lines(crop))
            same_text = self._key(names) == self._last_key
            self._set_regions(brightness, name_rects, other_rects, keep_glyphs=same_text)
        else:
            # Same text: keep following only the pixels that are still text-bright
            self._glyphs &= brightness > self._bright
        self._reference = brightness.copy()
        self.read_count += 1

        key = self._key(names)
        if key != self._last_key:
            # Confirm a new reading on the next frames before trusting it
            self._confirm_left = self.CONFIRM_READS
            self._backoff = 0
        else:
            self._confirm_left = max(0, self._confirm_left - 1)
            if spaced_out:
                self._backoff = min(self.SAFETY_INTERVAL, max(2, self._backoff * 2))

        self._last_key = key
        self._last_read_frame = frame_index
        self._reads.append((frame_index, list(names.items())))

    @staticmethod
    def _key(names) -> tuple:
        """Fold a reading so that spellings OCR cannot tell apart count as the same text."""
        return tuple(lookalike_key(name) for name in names)

    def _read_lines(self, crop, rects: List[Rect]) -> Tuple[dict, List[Rect], List[Rect]]:
        """
        Read lines of text in the box.

        Returns:
            Tuple (names, name_rects, other_rects): the names read mapped to
            their confidence, where they are, and where other text
            (timecodes and the like) is
        """
        height, width = crop.shape[:2]
        names, name_rects, other_rects = {}, [], []
        for rect in rects:
            pad = max(4, rect.height // 6)
            line = crop[max(0, rect.top - pad):min(height, rect.bottom + pad),
                        max(0, rect.left - pad):min(width, rect.right + pad)]
            text, confidence = self.engine.read_line(line)
            name = clean_text(text)
            if name:
                names.setdefault(name, confidence)
                name_rects.append(rect)
            else:
                other_rects.append(rect)
        return names, name_rects, other_rects

    def _set_regions(self, brightness, name_rects: List[Rect], other_rects: List[Rect],
                     keep_glyphs: bool) -> None:
        """
        Remember where the text is, and so where to look for changes.

        Args:
            brightness: Brightness of each pixel of the box
            name_rects: Where the names are
            other_rects: Where other text (timecodes and the like) is
            keep_glyphs: The names are the same as at the last read, so keep
                what has been learned about which pixels belong to them
        """
        height, width = brightness.shape
        self._name_rects = name_rects

        # Set the brightness thresholds from the text just read
        if name_rects:
            text_pixels = self.numpy.concatenate(
                [brightness[rect.top:rect.bottom, rect.left:rect.right].ravel() for rect in name_rects])
            text_level = float(self.numpy.percentile(text_pixels, 95)) if text_pixels.size else self.DEFAULT_TEXT_LEVEL
            line_height = max(rect.height for rect in name_rects)
        else:
            text_level = self.DEFAULT_TEXT_LEVEL
            line_height = height
        self._bright = self.BRIGHT_LEVEL * text_level
        self._dark = self.DARK_LEVEL * text_level
        # About a quarter of one character's strokes
        self._min_pixels = max(6, int((line_height / 12) ** 2))

        # The pixels of the names: those well above the text threshold, so
        # that video noise does not carry them across it. Bright picture
        # behind the text is in here too at first, and drops out as it moves.
        glyphs = self.numpy.zeros(brightness.shape, dtype=bool)
        for rect in name_rects:
            glyphs[rect.top:rect.bottom, rect.left:rect.right] = \
                brightness[rect.top:rect.bottom, rect.left:rect.right] > self.GLYPH_LEVEL * text_level
        if keep_glyphs and self._glyphs is not None:
            glyphs &= self._glyphs
        self._glyphs = glyphs

        # Watch for new text across the full width of each row holding a name,
        # since the next name may be longer. With no name on screen, watch the
        # whole box.
        mask = self.numpy.zeros(brightness.shape, dtype=bool)
        if not name_rects:
            mask[:] = True
        for rect in name_rects:
            pad = max(2, rect.height // 6)
            mask[max(0, rect.top - pad):min(height, rect.bottom + pad), :] = True
        # Running timecodes change every frame; leave them out
        for rect in other_rects:
            pad = max(2, rect.height // 6)
            mask[max(0, rect.top - pad):min(height, rect.bottom + pad),
                 max(0, rect.left - pad):min(width, rect.right + pad)] = False
        self._check_mask = mask

    def sightings(self) -> Tuple[List[Sighting], List[Sighting]]:
        """
        Summarise the reads into the names seen in this box.

        Returns:
            Tuple (accepted, rejected). Rejected names were not read
            consistently enough to be trusted.
        """
        totals = {}  # name -> [first_frame, frames_seen, reads, confidence_sum]
        runs = {}    # folded spelling -> reads in a row up to the current read
        longest_run = {}
        for position, (frame_index, names) in enumerate(self._reads):
            # A reading stands until the next read
            if position + 1 < len(self._reads):
                next_frame = self._reads[position + 1][0]
            else:
                next_frame = self.last_frame + 1
            # Spellings OCR cannot tell apart count towards the same run
            runs = {lookalike_key(name): runs.get(lookalike_key(name), 0) + 1 for name, _ in names}
            for key, run in runs.items():
                longest_run[key] = max(longest_run.get(key, 0), run)
            for name, confidence in names:
                total = totals.setdefault(name, [frame_index, 0, 0, 0.0])
                total[1] += next_frame - frame_index
                total[2] += 1
                total[3] += confidence

        accepted, rejected = [], []
        for name, (first_frame, frames_seen, reads, confidence_sum) in totals.items():
            sighting = Sighting(name, self.box_index, first_frame, frames_seen, reads, confidence_sum / reads)
            (accepted if longest_run[lookalike_key(name)] >= self.MIN_RUN else rejected).append(sighting)
        return accepted, rejected


def read_box(frame, box: Box, engine: OCREngine) -> List[Tuple[str, float]]:
    """
    Read the names in a burn-in box of a single frame.

    Args:
        frame: The frame as a BGR image
        box: The box to read
        engine: OCR engine to read it with

    Returns:
        List of (name, confidence) for each name found
    """
    tracker = BoxTracker(box, 0, engine)
    tracker.process(0, frame)
    return tracker._reads[0][1]
