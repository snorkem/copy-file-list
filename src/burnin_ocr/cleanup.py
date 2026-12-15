"""Rules for turning OCR text into candidate filenames."""

import re

# Timecodes such as 01:00:09:00, 01;00;09;00 and 00:00:09.609
TIMECODE_PATTERN = re.compile(r'^\d{1,2}[:;.]\d{2}[:;.]\d{2}[:;.,]\d{2,3}$')

# Shortest text that is kept as a name
MIN_NAME_LENGTH = 3

# Characters that look alike in most burn-in fonts, folded to one form
LOOKALIKE_TABLE = str.maketrans('OIL', '011')


def is_timecode(text: str) -> bool:
    """Check whether text is a timecode rather than a name."""
    return bool(TIMECODE_PATTERN.match(text.replace(' ', '')))


def clean_text(text: str) -> str:
    """
    Turn a line of OCR text into a candidate filename.

    Args:
        text: Text read from one line of a burn-in box

    Returns:
        The cleaned name, or an empty string if the text is not a name
    """
    # Drop timecodes sharing the line with a name, and collapse whitespace
    words = [word for word in text.split() if not is_timecode(word)]
    name = ' '.join(words)

    if is_timecode(name) or len(name) < MIN_NAME_LENGTH:
        return ''
    # A name needs at least one letter or digit
    if not any(char.isalnum() for char in name):
        return ''
    return name


def lookalike_key(name: str) -> str:
    """
    Fold a name so that characters OCR cannot tell apart compare equal.

    Case and spaces are ignored, and 0/O and 1/I/l are treated as the same
    character.
    """
    return ''.join(name.upper().translate(LOOKALIKE_TABLE).split())
