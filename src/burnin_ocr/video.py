"""Reading frames from a video file."""

from typing import Iterator, Optional, Tuple

from . import require


class VideoReader:
    """Reads frames from a video file with OpenCV."""

    def __init__(self, video_path: str):
        self.cv2 = require('cv2')
        self.video_path = video_path
        self.capture = self.cv2.VideoCapture(video_path)
        if not self.capture.isOpened():
            raise ValueError(f"Could not open video file: {video_path}")

        self.fps = self.capture.get(self.cv2.CAP_PROP_FPS) or 0.0
        # Some containers report no frame count; 0 means unknown
        self.frame_count = max(0, int(self.capture.get(self.cv2.CAP_PROP_FRAME_COUNT)))
        self.width = int(self.capture.get(self.cv2.CAP_PROP_FRAME_WIDTH))
        self.height = int(self.capture.get(self.cv2.CAP_PROP_FRAME_HEIGHT))

    def frames(self) -> Iterator[Tuple[int, 'numpy.ndarray']]:
        """Yield (frame_index, frame) for every frame, from the start of the video."""
        self.capture.set(self.cv2.CAP_PROP_POS_FRAMES, 0)
        frame_index = 0
        while True:
            success, frame = self.capture.read()
            if not success:
                break
            yield frame_index, frame
            frame_index += 1

    def read_frame(self, frame_index: int) -> Optional['numpy.ndarray']:
        """Return the frame at an index, or None if it cannot be read."""
        self.capture.set(self.cv2.CAP_PROP_POS_FRAMES, max(0, frame_index))
        success, frame = self.capture.read()
        return frame if success else None

    def sample_frames(self, count: int) -> Iterator[Tuple[int, 'numpy.ndarray']]:
        """Yield up to count (frame_index, frame) pairs spread evenly through the video."""
        if self.frame_count <= 0:
            # Unknown length: fall back to the first frames that can be read
            for frame_index, frame in self.frames():
                if frame_index >= count:
                    break
                yield frame_index, frame
            return

        count = min(count, self.frame_count)
        for sample in range(count):
            # Sample the middle of each equal stretch of the video
            frame_index = int((sample + 0.5) * self.frame_count / count)
            frame = self.read_frame(frame_index)
            if frame is not None:
                yield frame_index, frame

    def close(self) -> None:
        self.capture.release()

    def __enter__(self) -> 'VideoReader':
        return self

    def __exit__(self, *exc_info) -> None:
        self.close()


def frame_to_timecode(frame_index: int, fps: float) -> str:
    """Format a frame index as HH:MM:SS:FF, counting from the start of the video."""
    rate = max(1, int(round(fps)))
    frames = frame_index % rate
    seconds = frame_index // rate
    return f"{seconds // 3600:02d}:{seconds // 60 % 60:02d}:{seconds % 60:02d}:{frames:02d}"
