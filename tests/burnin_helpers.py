"""Helpers for the burn-in tests: pretend text, a pretend OCR engine and generated videos."""

import zlib

from burnin_ocr.engine import OCREngine, Rect, TextLine

# Brightness of pretend text, and the level above which the pretend engine sees it
TEXT_LEVEL = 255
ENGINE_LEVEL = 240

FRAME_WIDTH = 640
FRAME_HEIGHT = 360


def pretend_text(text, height=24):
    """
    Draw a block standing for a line of text: an outline around a pattern unique to the text.

    Returns a 2D array, TEXT_LEVEL where the "text" is and 0 elsewhere. Its
    width grows with the length of the text.
    """
    import numpy
    random = numpy.random.RandomState(zlib.crc32(text.encode()))
    cells = random.rand(height // 4, 3 * len(text)) > 0.5
    block = numpy.kron(cells, numpy.ones((4, 4), dtype=bool))
    block[0, :] = block[-1, :] = True
    block[:, 0] = block[:, -1] = True
    return block.astype(numpy.uint8) * TEXT_LEVEL


def draw_frame(texts, background=None):
    """
    Build a frame holding pretend text.

    Args:
        texts: Dictionary mapping (x, y) positions to the text drawn there
        background: Frame to draw on (copied); black if not given
    """
    import numpy
    if background is None:
        frame = numpy.zeros((FRAME_HEIGHT, FRAME_WIDTH, 3), dtype=numpy.uint8)
    else:
        frame = background.copy()
    for (x, y), text in texts.items():
        block = pretend_text(text)
        height, width = block.shape
        area = frame[y:y + height, x:x + width]
        area[block > 0] = TEXT_LEVEL
    return frame


def text_rect(position, text):
    """Where draw_frame puts a text."""
    height, width = pretend_text(text).shape
    return Rect(position[0], position[1], position[0] + width, position[1] + height)


class FakeEngine(OCREngine):
    """
    Stands in for OCR: finds and "reads" the blocks drawn by pretend_text.

    Args:
        texts: Every text the frames may hold
        misread: Optional function called with each text read, returning what
            the engine reports instead
    """

    def __init__(self, texts, misread=None):
        self.known = {pretend_text(text).tobytes(): text for text in texts}
        self.misread = misread
        self.find_calls = 0
        self.read_calls = 0

    def _mask(self, image):
        import numpy
        brightness = image.max(axis=2) if image.ndim == 3 else image
        return (brightness > ENGINE_LEVEL).astype(numpy.uint8)

    def _find(self, image):
        import cv2
        contours, _ = cv2.findContours(self._mask(image), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        rects = [Rect(x, y, x + width, y + height) for x, y, width, height in map(cv2.boundingRect, contours)]
        return sorted(rects, key=lambda rect: (rect.top, rect.left))

    def _read(self, image):
        import numpy
        mask = self._mask(image)
        rows = numpy.flatnonzero(mask.any(axis=1))
        columns = numpy.flatnonzero(mask.any(axis=0))
        if not rows.size:
            return '', 0.0
        block = mask[rows[0]:rows[-1] + 1, columns[0]:columns[-1] + 1] * TEXT_LEVEL
        text = self.known.get(block.tobytes(), '')
        if text and self.misread:
            text = self.misread(text)
        return text, 0.99 if text else 0.0

    def find_lines(self, image):
        self.find_calls += 1
        return self._find(image)

    def read_line(self, image):
        self.read_calls += 1
        return self._read(image)

    def find_text(self, image):
        lines = []
        for rect in self._find(image):
            text, confidence = self._read(image[rect.top:rect.bottom, rect.left:rect.right])
            if text:
                lines.append(TextLine(rect, text, confidence))
        return lines


class FakeReader:
    """Stands in for VideoReader, serving frames held in memory."""

    def __init__(self, frames, fps=24.0):
        self.frame_list = frames
        self.fps = fps
        self.frame_count = len(frames)
        self.height, self.width = frames[0].shape[:2]

    def frames(self):
        return enumerate(self.frame_list)

    def sample_frames(self, count):
        count = min(count, self.frame_count)
        for sample in range(count):
            frame_index = int((sample + 0.5) * self.frame_count / count)
            yield frame_index, self.frame_list[frame_index]

    def __enter__(self):
        return self

    def __exit__(self, *exc_info):
        pass


def thirteen_name_fields():
    """
    Pretend frames with one more name field than can be scanned.

    Returns:
        Tuple (frames, names): 40 frames holding 13 rows of names that change
        once, and every name in them
    """
    rows = [3 + 27 * index for index in range(13)]
    names = {row: [f"R{row:03d}_A.mov", f"R{row:03d}_B.mov"] for row in rows}
    frames = [draw_frame({(40, row): names[row][frame // 20] for row in rows}) for frame in range(40)]
    return frames, sum(names.values(), [])


def make_burnin_video(path, shots, frames_per_shot=12, backing=1.0, size=(1280, 720), fps=24):
    """
    Write a video with real burned-in text, for tests of the real OCR engine.

    Each shot shows one name at the top left on a backing box, another at the
    bottom left straight over the picture, and a running timecode at the top
    right. The picture behind them moves.

    Args:
        path: Where to write the video (.mp4)
        shots: List of (top_name, bottom_name) pairs, one per shot
        frames_per_shot: Length of each shot in frames
        backing: Opacity of the box behind the top name, from 0 to 1
        size: Frame size as (width, height)
        fps: Frame rate

    Returns:
        Dictionary of the pixel positions (x, y) the names are drawn at: 'top' and 'bottom'
    """
    import cv2
    import numpy
    from PIL import Image, ImageDraw, ImageFont

    width, height = size
    font = ImageFont.load_default(size=36)
    positions = {'top': (40, 40), 'bottom': (40, height - 90)}
    writer = cv2.VideoWriter(path, cv2.VideoWriter_fourcc(*'mp4v'), fps, size)
    ramp = numpy.linspace(0, 4 * numpy.pi, width)

    frame_index = 0
    for top_name, bottom_name in shots:
        for _ in range(frames_per_shot):
            # A picture of soft moving bands, mid-grey on average
            bands = 110 + 70 * numpy.sin(ramp + frame_index / 3)
            picture = numpy.repeat(bands[numpy.newaxis, :], height, axis=0).astype(numpy.uint8)
            image = Image.fromarray(numpy.dstack([picture, picture // 2 + 40, 255 - picture])).convert('RGBA')

            overlay = Image.new('RGBA', image.size, (0, 0, 0, 0))
            draw = ImageDraw.Draw(overlay)
            left, top, right, bottom = draw.textbbox(positions['top'], top_name, font=font)
            draw.rectangle((left - 10, top - 10, right + 10, bottom + 10), fill=(0, 0, 0, int(255 * backing)))
            draw.text(positions['top'], top_name, font=font, fill=(255, 255, 255, 255))

            x, y = positions['bottom']
            draw.text((x + 2, y + 2), bottom_name, font=font, fill=(0, 0, 0, 255))
            draw.text((x, y), bottom_name, font=font, fill=(255, 255, 255, 255))

            timecode = f"01:00:{frame_index // fps:02d}:{frame_index % fps:02d}"
            left, top, right, bottom = draw.textbbox((width - 300, 40), timecode, font=font)
            draw.rectangle((left - 10, top - 10, right + 10, bottom + 10), fill=(0, 0, 0, 255))
            draw.text((width - 300, 40), timecode, font=font, fill=(255, 255, 255, 255))

            frame = numpy.asarray(Image.alpha_composite(image, overlay).convert('RGB'))
            writer.write(cv2.cvtColor(frame, cv2.COLOR_RGB2BGR))
            frame_index += 1
    writer.release()
    return positions
