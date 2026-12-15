"""Scanning a video for the names in its burn-in boxes."""

import csv
import time
from typing import Callable, Dict, List, Optional, Tuple

from .autodetect import DetectedField, detect_name_fields, keep_most_seen
from .cleanup import lookalike_key
from .engine import OCREngine, create_engine
from .regions import Box, format_box, validate_boxes
from .tracker import BoxTracker, Sighting
from .video import VideoReader, frame_to_timecode

# Frames between progress updates
PROGRESS_INTERVAL = 24

REPORT_COLUMNS = ['Name', 'Box', 'First Seen', 'First Frame', 'Frames Seen', 'Reads', 'Confidence', 'Status']


class ScanResult:
    """The names found by scanning a video."""

    def __init__(self, video_path: str, boxes: List[Box], auto_detected: List[DetectedField],
                 fps: float, frame_count: int, read_count: int, elapsed: float, fields_left_out: int = 0):
        self.video_path = video_path
        self.boxes = boxes
        self.auto_detected = auto_detected  # Empty when the boxes were given
        self.fields_left_out = fields_left_out  # Name fields found beyond the most that can be scanned
        self.fps = fps
        self.frame_count = frame_count
        self.read_count = read_count
        self.elapsed = elapsed

        self.accepted = []  # Sightings whose names are used
        self.merged = []    # (sighting, name it was merged into)
        self.rejected = []  # Sightings read too few times to trust

    @property
    def names(self) -> List[str]:
        """Unique names found, sorted."""
        return sorted({sighting.name for sighting in self.accepted})

    def add_sightings(self, accepted: List[Sighting], rejected: List[Sighting]) -> None:
        """Add the names seen in one box."""
        self.accepted.extend(accepted)
        self.rejected.extend(rejected)

    def merge_variants(self) -> None:
        """
        Fold the spellings of each name into one.

        Spellings that differ only by case, spaces or look-alike characters
        (0/O, 1/I/l) always count as the same name, whichever boxes they were
        read in and for however long. The spelling on screen for the most
        frames across all boxes is kept; if that is a tie, the one read with
        more confidence.
        """
        frames = {}      # name -> frames seen across all boxes
        confidence = {}  # name -> confidence of its reads, summed over those frames
        for sighting in self.accepted:
            frames[sighting.name] = frames.get(sighting.name, 0) + sighting.frames_seen
            confidence[sighting.name] = (confidence.get(sighting.name, 0.0)
                                         + sighting.confidence * sighting.frames_seen)

        def rank(name: str) -> tuple:
            # The name itself settles a full tie, so the result never depends on the order of the boxes
            return frames[name], confidence[name] / max(1, frames[name]), name

        groups = {}  # look-alike key -> names
        for name in frames:
            groups.setdefault(lookalike_key(name), []).append(name)

        merge_into = {}
        for names in groups.values():
            main = max(names, key=rank)
            for name in names:
                if name != main:
                    merge_into[name] = main

        self.merged.extend((sighting, merge_into[sighting.name])
                           for sighting in self.accepted if sighting.name in merge_into)
        self.accepted = [sighting for sighting in self.accepted if sighting.name not in merge_into]


def scan_video(video_path: str, boxes: Optional[List[Box]] = None, engine: Optional[OCREngine] = None,
               progress: Optional[Callable[[int, int], None]] = None,
               detect_progress: Optional[Callable[[int, int], None]] = None) -> ScanResult:
    """
    Scan every frame of a video for the names in its burn-in boxes.

    Args:
        video_path: Path to the video file
        boxes: Burn-in boxes to read (up to MAX_BOXES); found automatically if not given
        engine: OCR engine to use; created if not given
        progress: Called with (frames_done, frame_count) during the scan
        detect_progress: Called with (samples_done, sample_count) while finding the boxes

    Returns:
        The ScanResult

    Raises:
        ValueError: If the video cannot be opened, or no boxes were given and none were found
        MissingDependencyError: If the OCR packages are not installed
    """
    start_time = time.time()
    engine = engine or create_engine()

    with VideoReader(video_path) as reader:
        auto_detected = []
        fields_left_out = 0
        if not boxes:
            found = detect_name_fields(reader, engine, progress=detect_progress)
            auto_detected = keep_most_seen(found)
            fields_left_out = len(found) - len(auto_detected)
            boxes = [field.box for field in auto_detected]
            if not boxes:
                raise ValueError(f"No burn-in names were found in: {video_path}\n"
                                 f"Set the burn-in boxes by hand to say where the names are.")
        validate_boxes(boxes)

        trackers = [BoxTracker(box, index + 1, engine) for index, box in enumerate(boxes)]
        frames_done = 0
        for frame_index, frame in reader.frames():
            for tracker in trackers:
                tracker.process(frame_index, frame)
            frames_done = frame_index + 1
            if progress and frame_index % PROGRESS_INTERVAL == 0:
                progress(frames_done, max(reader.frame_count, frames_done))
        if progress:
            progress(frames_done, frames_done)

        result = ScanResult(video_path, list(boxes), auto_detected, reader.fps, frames_done,
                            sum(tracker.read_count for tracker in trackers), time.time() - start_time,
                            fields_left_out)

    for tracker in trackers:
        result.add_sightings(*tracker.sightings())
    result.merge_variants()
    return result


def write_names(result: ScanResult, names_path: str) -> None:
    """Write the names found to a text file, one per line, in the form of a file list."""
    with open(names_path, 'w', encoding='utf-8') as f:
        f.write(f"# Names read from the burn-in of: {result.video_path}\n")
        for name in result.names:
            f.write(f"{name}\n")


def write_report(result: ScanResult, report_path: str) -> None:
    """Write a CSV report of every name read, including those merged or rejected."""
    rows = [(sighting, 'accepted') for sighting in result.accepted]
    rows += [(sighting, f"merged into {name}") for sighting, name in result.merged]
    rows += [(sighting, 'rejected: not read consistently') for sighting in result.rejected]
    rows.sort(key=lambda row: (row[0].first_frame, row[0].box_index))

    with open(report_path, 'w', encoding='utf-8', newline='') as f:
        writer = csv.writer(f)
        writer.writerow(REPORT_COLUMNS)
        for sighting, status in rows:
            writer.writerow([sighting.name, sighting.box_index,
                             frame_to_timecode(sighting.first_frame, result.fps), sighting.first_frame,
                             sighting.frames_seen, sighting.reads, f"{sighting.confidence:.2f}", status])


def read_report(report_path: str) -> List[Dict[str, str]]:
    """Read a report written by write_report. Returns one dictionary per row."""
    with open(report_path, 'r', encoding='utf-8', newline='') as f:
        return list(csv.DictReader(f))


def describe_boxes(result: ScanResult) -> List[str]:
    """Describe the boxes a scan used, one line per box, for logging."""
    lines = []
    for index, box in enumerate(result.boxes):
        line = f"Box {index + 1}: {format_box(box)}"
        if result.auto_detected:
            line += f" (auto-detected, e.g. {result.auto_detected[index].example})"
        lines.append(line)
    return lines
