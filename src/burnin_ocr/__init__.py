"""
Burn-in OCR
===========
Reads source filenames from the burn-in text in a video file.

Every frame of the video is checked. Each burn-in box is read with OCR when
its text changes, and the names found are collected into a list that
copy_file_list.py treats like the lines of a file list.

The OCR packages are only imported when a scan starts, so the rest of the
utility works without them installed.
"""

import importlib

INSTALL_HINT = "pip install -r requirements-ocr.txt"


class MissingDependencyError(RuntimeError):
    """Raised when a package needed for burn-in scanning is not installed."""


def require(module_name: str):
    """
    Import a package needed for burn-in scanning.

    Args:
        module_name: Name of the module to import

    Returns:
        The imported module

    Raises:
        MissingDependencyError: If the module is not installed
    """
    try:
        return importlib.import_module(module_name)
    except ImportError as e:
        raise MissingDependencyError(
            f"Burn-in scanning needs the '{module_name}' module, which is not installed.\n"
            f"Install the OCR requirements with: {INSTALL_HINT}"
        ) from e
