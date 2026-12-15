#!/usr/bin/env python3
"""
File Search and Copy Utility v3.5
==================================
This script searches for files in one or more source directories
based on a list of filenames, by parsing an EDL file, or by reading the
file names burned into a video, then copies them to a destination directory. All operations are logged to detailed log files.

The script provides robust error handling, detailed logging, and multiple
strategies for locating files specified in EDL files.

"""

import os
import sys
import re
import shutil
import argparse
import subprocess
import time
import datetime
import signal
import chardet
from typing import List, Dict, Set, Tuple, Optional, Union, NamedTuple
import fnmatch
import logging
import traceback
import xxhash
import importlib


# Folder beside this script holding the supporting modules
SRC_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'src')


def import_burnin_ocr(module: str):
    """
    Import a module of the burn-in OCR package.

    The package is only imported when a burn-in option is used, so the other
    options keep working with this script on its own.
    """
    if SRC_DIR not in sys.path:
        sys.path.insert(0, SRC_DIR)
    try:
        return importlib.import_module(f'burnin_ocr.{module}')
    except ModuleNotFoundError as e:
        if e.name and e.name.startswith('burnin_ocr'):
            raise ValueError(f"The burn-in options need the 'src' folder that comes with this script: {SRC_DIR}")
        raise


# Global reference to active processor for signal handler cleanup
_active_processor = None


def set_active_processor(processor):
    """Set the active processor for signal handler cleanup."""
    global _active_processor
    _active_processor = processor


# Set up signal handlers for graceful termination
def setup_signal_handlers():
    """Configure signal handlers for graceful termination."""
    def signal_handler(sig, frame):
        print("\nReceived termination signal. Cleaning up...")
        # Perform actual cleanup if processor is active
        if _active_processor is not None:
            try:
                # Flush any pending log writes
                if hasattr(_active_processor, 'logger'):
                    _active_processor.logger.log("Operation interrupted by signal")
                # Log partial statistics if available
                if hasattr(_active_processor, 'copied_files'):
                    _active_processor.logger.log(
                        f"Partial results: {_active_processor.copied_files} files copied before interruption"
                    )
            except Exception:
                pass  # Don't let cleanup errors prevent exit
        sys.exit(130)  # 128 + SIGINT(2) = 130

    signal.signal(signal.SIGINT, signal_handler)
    signal.signal(signal.SIGTERM, signal_handler)


class ProgressBar:
    """Simple progress bar utility for displaying progress during operations."""
    
    def __init__(self, total: int, width: int = 50, prefix: str = 'Progress'):
        self.total = max(1, total)  # Avoid division by zero
        self.width = width
        self.prefix = prefix
        self.count = 0
        self.start_time = time.time()
        
    def update(self, count: Optional[int] = None) -> None:
        """Update progress bar with current count."""
        if count is not None:
            self.count = count
        else:
            self.count += 1
        
        # Calculate progress metrics    
        percent = min(100, self.count * 100 // self.total)
        filled_width = self.width * self.count // self.total
        bar = '#' * filled_width + ' ' * (self.width - filled_width)
        
        # Calculate ETA if we have progress
        if self.count > 0:
            elapsed = time.time() - self.start_time
            rate = self.count / elapsed if elapsed > 0 else 0
            remaining = (self.total - self.count) / rate if rate > 0 else 0
            eta_str = f"ETA: {self._format_time(remaining)}" if self.count < self.total else f"Time: {self._format_time(elapsed)}"
        else:
            eta_str = "ETA: --:--"
        
        # Update the progress display
        sys.stdout.write(f'\r{self.prefix}: [{bar}] {percent}% ({self.count}/{self.total}) {eta_str}')
        sys.stdout.flush()
        
        if self.count >= self.total:
            sys.stdout.write('\n')
            sys.stdout.flush()
    
    def _format_time(self, seconds: float) -> str:
        """Format seconds into a human-readable time string."""
        m, s = divmod(int(seconds), 60)
        h, m = divmod(m, 60)
        if h > 0:
            return f"{h}h {m}m {s}s"
        elif m > 0:
            return f"{m}m {s}s"
        else:
            return f"{s}s"


class Logger:
    """Handles all logging operations for the script."""
    
    def __init__(self, log_file: str, dry_run: bool = False, debug: bool = False):
        self.log_file = log_file
        self.dry_run = dry_run
        self.debug_mode = debug
        self.missing_log = f"{log_file}.missing.txt"
        self.existing_log = f"{log_file}.existing.txt"
        self.timestamp = datetime.datetime.now().strftime('%Y%m%d_%H%M%S')
        
        # Set up regular logging with appropriate level
        log_level = logging.DEBUG if debug else logging.INFO
        
        logging.basicConfig(
            level=log_level,
            format='%(message)s',
            handlers=[logging.StreamHandler()]
        )
        self.logger = logging.getLogger('file_copier')
        
        # Create log directory and initialize log files in normal mode
        if not dry_run:
            self._initialize_log_files()
        
        # For debug mode, also log to debug file
        if debug:
            self.debug_log = f"{log_file}.debug.txt"
            os.makedirs(os.path.dirname(self.debug_log), exist_ok=True)
            debug_handler = logging.FileHandler(self.debug_log, mode='w')
            debug_handler.setLevel(logging.DEBUG)
            self.logger.addHandler(debug_handler)
            
            self.debug(f"Debug logging initialized to: {self.debug_log}")
    
    def _initialize_log_files(self) -> None:
        """Initialize or append to log files with headers."""
        # Create log directory if it doesn't exist
        log_dir = os.path.dirname(self.log_file)
        os.makedirs(log_dir, exist_ok=True)
        
        # Initialize or append to missing files log
        self._initialize_or_append_log(
            self.missing_log, 
            "=== Missing Files Log ===", 
            f"=== {'First' if not os.path.exists(self.missing_log) else ''} Session: {self.timestamp} ==="
        )
        
        # Initialize or append to existing files log
        self._initialize_or_append_log(
            self.existing_log, 
            "=== Existing Files Log ===", 
            f"=== {'First' if not os.path.exists(self.existing_log) else ''} Session: {self.timestamp} ==="
        )
        
        # Initialize or append to main log file
        self._initialize_or_append_log(
            self.log_file, 
            "======================================================", 
            f"{'NEW SESSION: ' if os.path.exists(self.log_file) else ''}File Search and Copy Operation v3.5 - {datetime.datetime.now()}"
        )
    
    def _initialize_or_append_log(self, log_path: str, header: str, session_header: str) -> None:
        """Initialize or append to a log file with appropriate headers."""
        try:
            mode = 'a' if os.path.exists(log_path) else 'w'
            with open(log_path, mode, encoding='utf-8') as f:
                if mode == 'a':
                    f.write("\n\n")
                f.write(f"{header}\n")
                f.write(f"{session_header}\n")
        except Exception as e:
            self.logger.error(f"Error initializing log file {log_path}: {str(e)}")
    
    def log(self, message: str, console: bool = True) -> None:
        """Log a message to the log file and optionally to the console."""
        try:
            if self.dry_run:
                # For dry run, just print to console
                if console:
                    self.logger.info(message)
            else:
                # Log to file
                with open(self.log_file, 'a', encoding='utf-8') as f:
                    f.write(f"{message}\n")
                
                # Also log to console if requested
                if console:
                    self.logger.info(message)
        except Exception as e:
            # Fall back to console if file logging fails
            self.logger.error(f"Error writing to log file: {str(e)}")
            if console:
                self.logger.info(message)
    
    def debug(self, message: str) -> None:
        """Log a debug message if debug mode is enabled."""
        if self.debug_mode:
            self.logger.debug(f"DEBUG: {message}")
            
            # Also log to debug file if not in dry run mode
            if not self.dry_run:
                try:
                    with open(self.debug_log, 'a', encoding='utf-8') as f:
                        f.write(f"{datetime.datetime.now()} - DEBUG: {message}\n")
                except Exception as e:
                    self.logger.error(f"Error writing to debug log: {str(e)}")
    
    def log_missing(self, pattern: str) -> None:
        """Log a missing pattern to the missing files log."""
        if not self.dry_run:
            try:
                with open(self.missing_log, 'a', encoding='utf-8') as f:
                    f.write(f"{pattern}\n")
            except Exception as e:
                self.logger.error(f"Error writing to missing files log: {str(e)}")
    
    def log_existing(self, filename: str) -> None:
        """Log an existing file to the existing files log."""
        if not self.dry_run:
            try:
                with open(self.existing_log, 'a', encoding='utf-8') as f:
                    f.write(f"{filename}\n")
            except Exception as e:
                self.logger.error(f"Error writing to existing files log: {str(e)}")


class EDLParser:
    """Handles parsing of EDL files to extract source filenames."""

    # EDL comment fields that carry source media names, tried in order. The
    # first layer with any matches wins, so Avid EDLs (which also contain
    # FROM CLIP NAME comments) keep using their SOURCE FILE lines.
    SOURCE_FIELD_LAYERS = [
        # Avid Media Composer: "*SOURCE FILE: A001_C002.MXF"
        ('Avid Media Composer', 'SOURCE FILE',
         re.compile(r'^[ \t]*\*[ \t]*SOURCE FILE:[ \t]*(.*?)[ \t\r]*$', re.MULTILINE)),
        # Premiere Pro: "* FROM CLIP NAME:  A001_C002.mov", plus
        # "* TO CLIP NAME:" for the incoming clip of a transition
        ('Premiere Pro', 'FROM/TO CLIP NAME',
         re.compile(r'^[ \t]*\*[ \t]*(?:FROM|TO) CLIP NAME:[ \t]*(.*?)[ \t\r]*$', re.MULTILINE)),
    ]

    # Synthetic clips Premiere Pro writes into EDLs that have no media file
    GENERATOR_CLIP_NAMES = {
        'black video', 'color matte', 'bars and tone', 'hd bars and tone',
        'universal counting leader', 'transparent video', 'adjustment layer',
    }

    def __init__(self, logger: Logger):
        self.logger = logger
    
    def parse_edl_file(self, edl_file: str) -> List[str]:
        """
        Parse an EDL file to extract source filenames.
        Returns a list of unique source filenames.

        Supports Avid Media Composer EDLs (SOURCE FILE comments) and
        Premiere Pro EDLs (FROM CLIP NAME / TO CLIP NAME comments).
        
        Args:
            edl_file: Path to the EDL file
            
        Returns:
            List of unique source filenames found in the EDL
            
        Raises:
            ValueError: If the EDL file does not contain any recognized source fields
        """
        self.logger.log(f"Parsing EDL file: {edl_file}")
        
        # Detect file encoding
        encoding = self._detect_file_encoding(edl_file)
        self.logger.debug(f"Detected encoding for {edl_file}: {encoding}")
        
        try:
            # Read the entire file content
            with open(edl_file, 'r', encoding=encoding, errors='replace') as f:
                edl_content = f.read()
            
            # Use the first field layer that appears in the EDL
            filenames = []
            for edl_format, field_name, field_regex in self.SOURCE_FIELD_LAYERS:
                filenames = field_regex.findall(edl_content)
                if filenames:
                    break

            if not filenames:
                field_names = ' or '.join(name for _, name, _ in self.SOURCE_FIELD_LAYERS)
                error_msg = f"Error: EDL file does not contain any {field_names} fields\n" \
                          f"This EDL appears to be invalid or incomplete. Processing aborted."
                self.logger.log(error_msg)
                raise ValueError(error_msg)

            self.logger.log(f"Detected {edl_format} EDL format")
            total_lines = len(filenames)
            self.logger.log(f"Total {field_name} lines found: {total_lines}")
            
            # Create progress bar if more than 10 files
            progress = ProgressBar(total_lines, prefix='EDL Parsing Progress') if total_lines > 10 else None
            
            # Process source field values
            unique_files = set()
            for i, filename in enumerate(filenames):
                if filename.lower() in self.GENERATOR_CLIP_NAMES:
                    self.logger.debug(f"Skipping generator clip: {filename}")
                elif filename:  # Only add non-empty filenames
                    unique_files.add(filename)
                    self.logger.debug(f"Found source file: {filename}")
                
                # Update progress bar
                if progress:
                    progress.update(i + 1)
            
            # Convert to sorted list
            result = sorted(list(unique_files))
            self.logger.log(f"Found {len(result)} unique source files in EDL")
            
            # Log first few patterns for debugging
            if result:
                self.logger.log("First 5 source files found in EDL:")
                for i, file in enumerate(result[:5]):
                    self.logger.log(f"  {i+1}. {file}")
            
            return result
            
        except Exception as e:
            self.logger.log(f"Error parsing EDL file: {str(e)}")
            self.logger.debug(traceback.format_exc())
            raise
    
    def _detect_file_encoding(self, file_path: str) -> str:
        """
        Detect the encoding of a file.
        
        Args:
            file_path: Path to the file
            
        Returns:
            Detected encoding
        """
        try:
            with open(file_path, 'rb') as f:
                raw_data = f.read(4096)  # Read a sample of the file
            result = chardet.detect(raw_data)
            encoding = result['encoding'] or 'utf-8'
            confidence = result['confidence']
            
            # If confidence is low, try to be more cautious
            if confidence < 0.7:
                self.logger.debug(f"Low confidence ({confidence}) in detected encoding {encoding}. Fallback to utf-8.")
                return 'utf-8'
                
            return encoding
        except Exception as e:
            self.logger.debug(f"Error detecting file encoding: {str(e)}")
            return 'utf-8'  # Default to UTF-8 in case of error


class FileFinder:
    """Handles finding files based on patterns across source directories."""
    
    def __init__(self, logger: Logger, case_sensitive: bool = True, use_regex: bool = False):
        self.logger = logger
        self.case_sensitive = case_sensitive
        self.use_regex = use_regex
        # Track statistics
        self.dirs_searched_set = set()  # To keep track of unique directories
        self.total_dirs_searched = 0
        self.excluded_files = 0  # Track files excluded by pattern
        self.size_exceeded_files = 0  # Track files excluded by size
    
    def reset_statistics(self):
        """Reset search statistics."""
        self.dirs_searched_set = set()
        self.total_dirs_searched = 0
        self.excluded_files = 0
        self.size_exceeded_files = 0

    def find_files_sequential(self, patterns: List[str], source_dirs: List[str], exclude_patterns: List[str] = None,
                        max_size_mb: int = 0, first_match_only: bool = False) -> Dict[str, Tuple[List[str], bool]]:
        """
        Find files matching multiple patterns across source directories.

        This processes each pattern one by one with detailed logging.

        Args:
            patterns: List of file patterns to search for
            source_dirs: List of directories to search
            exclude_patterns: List of patterns to exclude
            max_size_mb: Maximum file size in MB (0 for no limit)
            first_match_only: If True, stop after finding the first match for each pattern

        Returns:
            Dictionary mapping each pattern to a tuple (found_files, pattern_found)
        """
        self.logger.log("Using sequential processing with detailed logging")
        self.reset_statistics()
        
        # Dictionary to store results
        pattern_to_files = {}
        all_dirs_searched = set()
        
        # Process each pattern
        for pattern in patterns:
            try:
                self.logger.debug(f"Processing pattern: {pattern}")
                
                # Find files for this pattern
                found_files, pattern_found, dirs_searched = self.find_file(
                    pattern, source_dirs, exclude_patterns, max_size_mb, first_match_only
                )
                
                # Store results
                pattern_to_files[pattern] = (found_files, pattern_found)
                all_dirs_searched.update(dirs_searched)
                
                # Log results
                if found_files:
                    self.logger.debug(f"Found {len(found_files)} files for pattern {pattern}")
                    for i, file_path in enumerate(found_files[:3]):
                        self.logger.debug(f"  Match {i+1}: {file_path}")
                else:
                    self.logger.debug(f"No files found for pattern {pattern}")
            
            except Exception as e:
                self.logger.log(f"Error processing pattern {pattern}: {str(e)}")
                self.logger.debug(traceback.format_exc())
                # Store empty results in case of error
                pattern_to_files[pattern] = ([], False)
        
        # Store the directories searched
        self.dirs_searched_set = all_dirs_searched
        self.total_dirs_searched = len(self.dirs_searched_set)
        
        return pattern_to_files

    def find_file(self, pattern: str, source_dirs: List[str], exclude_patterns: List[str] = None,
             max_size_mb: int = 0, first_match_only: bool = False) -> Tuple[List[str], bool, Set[str]]:
        """
        Find files matching a pattern across source directories.

        Args:
            pattern: File pattern to search for
            source_dirs: List of directories to search
            exclude_patterns: List of patterns to exclude
            max_size_mb: Maximum file size in MB (0 for no limit)
            first_match_only: If True, stop after finding the first match

        Returns:
            Tuple (list of found files, pattern_found flag, set of directories searched)
        """
        found_files = []
        pattern_found = False
        dirs_searched = set()
        
        # Log the pattern being processed
        self.logger.log(f"Processing pattern: {pattern}", console=False)
        self.logger.debug(f"Searching for pattern: {pattern} in {len(source_dirs)} directories")
        self.logger.debug(f"DEBUG: find_file called with first_match_only={first_match_only}")
        
        for src_dir in source_dirs:
            # CRUCIAL: Stop searching additional directories if we've already found a match
            if first_match_only and found_files:
                self.logger.debug(f"DEBUG: Already found matches {len(found_files)}, skipping directory {src_dir}")
                break
                
            self.logger.log(f"  Searching in: {src_dir}", console=False)
            
            # Find matching files
            # Only pass first_match_only to _find_matches if we haven't found any matches yet
            should_find_first_only = first_match_only and not found_files
            matches, subdirs_searched = self._find_matches(pattern, src_dir, should_find_first_only, exclude_patterns, max_size_mb)
            # Track directories searched
            dirs_searched.update(subdirs_searched)
            
            if matches:
                pattern_found = True
                
                # If first_match_only is set, only take the first match and exit
                if first_match_only:
                    # Only use the first match we found
                    found_files = [matches[0]]
                    self.logger.debug(f"DEBUG: Found first match in {src_dir}, stopping search")
                    break
                else:
                    # Add all matches to our list
                    found_files.extend(matches)
        self.logger.debug(f"DEBUG: Directories searched: {dirs_searched}")
        self.logger.debug(f"DEBUG: Files found: {found_files}")

        return found_files, pattern_found, dirs_searched
    
    def _find_matches(self, pattern: str, src_dirs: Union[str, List[str]], first_match_only: bool = False,
                      exclude_patterns: List[str] = None, max_size_mb: int = 0) -> Tuple[List[str], Set[str]]:
        """
        Find files matching pattern in source directories using appropriate method.

        Args:
            pattern: File pattern to search for
            src_dirs: Directory or list of directories to search in
            first_match_only: If True, stop after finding the first match
            exclude_patterns: List of patterns to exclude from results
            max_size_mb: Maximum file size in MB (0 for no limit)

        Returns:
            Tuple (list of matching files, set of directories searched)
        """
        # Ensure src_dirs is always a list
        if isinstance(src_dirs, str):
            src_dirs = [src_dirs]
        
        matches = []  # Use a list to maintain order of discovery
        dirs_searched = set()
        
        self.logger.debug(f"Searching for '{pattern}' in {len(src_dirs)} directories: {src_dirs}")
        
        # Debug counters
        subdirectory_count = 0
        file_count = 0
        
        # Flag to track if we should stop early
        should_stop = False
        
        # Iterate through all source directories
        for src_dir in src_dirs:
            # Skip if we already found what we needed
            if should_stop:
                break
                
            try:
                # Ensure the source directory exists and is readable
                if not os.path.isdir(src_dir):
                    self.logger.debug(f"Source directory does not exist: {src_dir}")
                    continue
                    
                if not os.access(src_dir, os.R_OK):
                    self.logger.debug(f"Source directory is not readable: {src_dir}")
                    continue
                
                # For case-insensitive (default) search
                if not self.case_sensitive:
                    self.logger.debug(f"Using case-insensitive search for pattern: {pattern}")

                    # Convert pattern to uppercase for comparison
                    upper_pattern = pattern.upper()

                    # Check if pattern has an extension
                    pattern_has_extension = '.' in pattern
                    base_pattern = os.path.splitext(upper_pattern)[0] if pattern_has_extension else upper_pattern
                    self.logger.debug(f"Pattern has extension: {pattern_has_extension}, base pattern: {base_pattern}")

                    # Process ampersands and special characters for better matching
                    special_char_pattern = re.sub(r'[&\s()\[\]+.-]', '.', upper_pattern)
                    special_char_base_pattern = re.sub(r'[&\s()\[\]+.-]', '.', base_pattern)

                    # First pass: Look for all matching files
                    for root, dirs, files in os.walk(src_dir):
                        # Track this directory
                        dirs_searched.add(root)
                        subdirectory_count += 1

                        # Debug directory traversal
                        if subdirectory_count % 20 == 0:
                            self.logger.debug(f"Traversed {subdirectory_count} directories, current: {root}")

                        for filename in files:
                            file_count += 1
                            full_path = os.path.join(root, filename)

                            # Debug file examination
                            if file_count % 1000 == 0:
                                self.logger.debug(f"Examined {file_count} files")

                            # Case-insensitive comparison with filename
                            upper_filename = filename.upper()
                            file_base = os.path.splitext(upper_filename)[0] if '.' in filename else upper_filename

                            is_match = False
                            match_type = ""

                            if pattern_has_extension:
                                # Pattern has extension - require exact filename match (case-insensitive)
                                if upper_filename == upper_pattern:
                                    is_match = True
                                    match_type = "exact match"
                                # Special character handling for patterns with problematic characters
                                elif '&' in pattern or ' ' in pattern or '(' in pattern or ')' in pattern:
                                    if re.fullmatch(special_char_pattern, upper_filename):
                                        is_match = True
                                        match_type = "special character exact match"
                            else:
                                # Pattern has NO extension - match any file with matching base name
                                if file_base == base_pattern:
                                    is_match = True
                                    match_type = "base name match"
                                # Special character handling for base name matching
                                elif '&' in pattern or ' ' in pattern or '(' in pattern or ')' in pattern:
                                    if re.fullmatch(special_char_base_pattern, file_base):
                                        is_match = True
                                        match_type = "special character base name match"

                            if is_match:
                                # Apply filters
                                if exclude_patterns and self._should_exclude(full_path, exclude_patterns):
                                    self.excluded_files += 1
                                    continue
                                if max_size_mb > 0:
                                    try:
                                        file_size_mb = self._get_file_size_mb(full_path)
                                        if file_size_mb > max_size_mb:
                                            self.size_exceeded_files += 1
                                            continue
                                    except (OSError, IOError):
                                        continue

                                matches.append(full_path)
                                self.logger.debug(f"Found {match_type}: {full_path}")
                                if first_match_only:
                                    should_stop = True
                                    break

                        # If we found a match and only want the first one, stop searching directories
                        if should_stop:
                            break

                    self.logger.debug(f"Case-insensitive search completed. Examined {file_count} files in {subdirectory_count} directories.")
                                    
                # For case-sensitive or regex searches
                else:
                    if self.use_regex:
                        # Regular expression matching
                        try:
                            regex = re.compile(pattern)
                            self.logger.debug(f"Using regex search with pattern: {pattern}")
                            
                            for root, dirs, files in os.walk(src_dir):
                                # Track this directory
                                dirs_searched.add(root)
                                subdirectory_count += 1
                                
                                # Debug directory traversal
                                if subdirectory_count % 20 == 0:
                                    self.logger.debug(f"Traversed {subdirectory_count} directories, current: {root}")
                                
                                for filename in files:
                                    file_count += 1
                                    full_path = os.path.join(root, filename)
                                    
                                    # Debug file examination
                                    if file_count % 1000 == 0:
                                        self.logger.debug(f"Examined {file_count} files")
                                    
                                    if regex.search(filename):
                                        # Apply filters
                                        if exclude_patterns and self._should_exclude(full_path, exclude_patterns):
                                            self.excluded_files += 1
                                            continue
                                        if max_size_mb > 0:
                                            try:
                                                file_size_mb = self._get_file_size_mb(full_path)
                                                if file_size_mb > max_size_mb:
                                                    self.size_exceeded_files += 1
                                                    continue
                                            except (OSError, IOError):
                                                continue

                                        matches.append(full_path)
                                        self.logger.debug(f"Found regex match: {full_path}")
                                        if first_match_only:
                                            should_stop = True
                                            break

                                # If we found a match and only want the first one, stop searching directories
                                if should_stop:
                                    break
                            
                            self.logger.debug(f"Regex search completed. Examined {file_count} files in {subdirectory_count} directories.")
                        except re.error as e:
                            self.logger.log(f"Warning: Invalid regex pattern: {pattern} - Error: {e}", console=True)
                    else:
                        # Glob pattern matching
                        self.logger.debug(f"Using glob search with pattern: {pattern}")
                        
                        for root, dirs, files in os.walk(src_dir):
                            # Track this directory
                            dirs_searched.add(root)
                            subdirectory_count += 1
                            
                            # Debug directory traversal
                            if subdirectory_count % 20 == 0:
                                self.logger.debug(f"Traversed {subdirectory_count} directories, current: {root}")
                            
                            for filename in files:
                                file_count += 1
                                full_path = os.path.join(root, filename)
                                
                                # Debug file examination
                                if file_count % 1000 == 0:
                                    self.logger.debug(f"Examined {file_count} files")
                                
                                # Add wildcard behavior like the shell script
                                if fnmatch.fnmatch(filename, pattern) or fnmatch.fnmatch(filename, pattern + "*"):
                                    # Apply filters
                                    if exclude_patterns and self._should_exclude(full_path, exclude_patterns):
                                        self.excluded_files += 1
                                        continue
                                    if max_size_mb > 0:
                                        try:
                                            file_size_mb = self._get_file_size_mb(full_path)
                                            if file_size_mb > max_size_mb:
                                                self.size_exceeded_files += 1
                                                continue
                                        except (OSError, IOError):
                                            continue

                                    matches.append(full_path)
                                    self.logger.debug(f"Found glob match: {full_path}")
                                    if first_match_only:
                                        should_stop = True
                                        break

                            # If we found a match and only want the first one, stop searching directories
                            if should_stop:
                                break
                        
                        self.logger.debug(f"Glob search completed. Examined {file_count} files in {subdirectory_count} directories.")
                
                # Log results
                if matches:
                    self.logger.debug(f"Found {len(matches)} files matching '{pattern}'")
                    self.logger.log(f"    Found {len(matches)} files matching pattern: {pattern}", console=False)
                    for i, match in enumerate(matches[:3]):  # Log first 3 matches
                        self.logger.log(f"      Match {i+1}: {os.path.basename(match)}", console=False)
                    if len(matches) > 3:
                        self.logger.log(f"      ... and {len(matches) - 3} more", console=False)
                else:
                    self.logger.debug(f"No files found matching '{pattern}'")
                    self.logger.log(f"    No matches found for pattern: {pattern}", console=False)
                
                self.logger.debug(f"Search statistics: Searched {len(dirs_searched)} directories, {file_count} files examined, {len(matches)} matches found")
                
            except Exception as e:
                self.logger.debug(f"Error in _find_matches: {str(e)}")
                self.logger.debug(traceback.format_exc())
                print(f"Error searching directory {src_dir} with error:\n{e}")
                
        return matches, dirs_searched
    
    def find_lookalikes(self, name: str, source_dirs: List[str], exclude_patterns: List[str] = None,
                        max_size_mb: int = 0, first_match_only: bool = False) -> Tuple[List[str], Set[str]]:
        """
        Find files whose names match a burn-in name once look-alike characters are ignored.

        OCR cannot always tell 0 from O or 1 from I and l, and can drop a space.
        This is used when a name read from a burn-in has no exact match.

        Args:
            name: Name read from a burn-in
            source_dirs: List of directories to search
            exclude_patterns: List of patterns to exclude
            max_size_mb: Maximum file size in MB (0 for no limit)
            first_match_only: If True, stop after finding the first match

        Returns:
            Tuple (list of found files, set of directories searched)
        """
        lookalike_key = import_burnin_ocr('cleanup').lookalike_key
        name_key = lookalike_key(name)
        # As with exact matching, a name without an extension matches any extension
        has_extension = '.' in name

        matches = []
        dirs_searched = set()
        for src_dir in source_dirs:
            for root, dirs, files in os.walk(src_dir):
                dirs_searched.add(root)
                for filename in files:
                    candidate = filename if has_extension else os.path.splitext(filename)[0]
                    if lookalike_key(candidate) != name_key:
                        continue

                    full_path = os.path.join(root, filename)
                    if exclude_patterns and self._should_exclude(full_path, exclude_patterns):
                        self.excluded_files += 1
                        continue
                    if max_size_mb > 0:
                        try:
                            if self._get_file_size_mb(full_path) > max_size_mb:
                                self.size_exceeded_files += 1
                                continue
                        except (OSError, IOError):
                            continue

                    matches.append(full_path)
                    if first_match_only:
                        return matches, dirs_searched

        return matches, dirs_searched

    def _should_exclude(self, file_path: str, exclude_patterns: List[str]) -> bool:
        """Check if a file should be excluded based on exclude patterns."""
        filename = os.path.basename(file_path)
        for pattern in exclude_patterns:
            if self.use_regex:
                try:
                    if re.search(pattern, filename):
                        return True
                except re.error:
                    continue  # Ignore invalid regex
            else:
                if fnmatch.fnmatch(filename, pattern):
                    return True
        return False
    
    def _get_file_size_mb(self, file_path: str) -> float:
        """Get file size in megabytes."""
        return os.path.getsize(file_path) / (1024 * 1024)


class ImageSequence(NamedTuple):
    """An image sequence found next to a matched file."""
    name: str            # Destination subfolder name
    frames: List[str]    # Frame paths, sorted by frame number
    first_frame: int
    last_frame: int
    missing_frames: int  # Frame numbers absent between first and last


class ImageSequenceDetector:
    """Detects when a matched file is one frame of an image sequence."""

    # Extensions treated as image sequence frames. JPEG is left out because
    # numbered JPEGs are almost always individual photos, not sequences.
    SEQUENCE_EXTENSIONS = {'.exr', '.dpx', '.tif', '.tiff', '.png', '.tga', '.cin', '.dng', '.ari'}

    # Splits "ZZ100_501.take_1.0001.exr" into prefix, frame number and extension.
    # The frame number is the last run of digits directly before the extension.
    FRAME_PATTERN = re.compile(r'^(.*?)(\d+)(\.[^.]+)$')

    # Fewest frames (including the matched file) that count as a sequence
    MIN_FRAMES = 2

    def __init__(self, logger: Logger):
        self.logger = logger
        self._dir_listings = {}  # Directory -> list of filenames
        self._sequences = {}     # Sequence key -> ImageSequence (or None)

    def detect(self, file_path: str) -> Optional[ImageSequence]:
        """
        Find the image sequence a file belongs to.

        Args:
            file_path: Path to a matched file

        Returns:
            The ImageSequence containing the file, or None if it is not a frame
            of a sequence in its folder
        """
        directory, filename = os.path.split(file_path)
        frame_match = self.FRAME_PATTERN.match(filename)
        if not frame_match or filename.startswith('.'):
            return None

        prefix, digits, extension = frame_match.groups()
        if extension.lower() not in self.SEQUENCE_EXTENSIONS:
            return None

        # Zero-padded frames must share the padding width; unpadded frames
        # (1, 2, ... 10) can have any width
        padded = digits.startswith('0') and len(digits) > 1
        key = (directory, prefix.lower(), extension.lower(), len(digits) if padded else None)
        if key not in self._sequences:
            self._sequences[key] = self._find_sequence(directory, prefix, extension, digits, padded)
        return self._sequences[key]

    def _find_sequence(self, directory: str, prefix: str, extension: str, digits: str,
                       padded: bool) -> Optional[ImageSequence]:
        """Collect the frames in a directory that share a file's prefix, extension and padding."""
        frames = []
        for name in self._list_directory(directory):
            # Skip hidden files, including the "._" metadata files macOS writes on exFAT drives
            if name.startswith('.'):
                continue
            match = self.FRAME_PATTERN.match(name)
            if not match:
                continue
            other_prefix, other_digits, other_extension = match.groups()
            if other_prefix.lower() != prefix.lower() or other_extension.lower() != extension.lower():
                continue
            if padded:
                if len(other_digits) != len(digits):
                    continue
            elif other_digits.startswith('0') and len(other_digits) > 1:
                continue
            frames.append((int(other_digits), os.path.join(directory, name)))

        if len(frames) < self.MIN_FRAMES:
            return None

        frames.sort()
        frame_numbers = [number for number, _ in frames]
        first_frame, last_frame = frame_numbers[0], frame_numbers[-1]
        missing_frames = (last_frame - first_frame + 1) - len(set(frame_numbers))

        # Name the subfolder after the prefix, falling back to the source folder
        # for frames named only by number
        name = prefix.rstrip('._- ') or os.path.basename(os.path.normpath(directory))

        return ImageSequence(name, [path for _, path in frames], first_frame, last_frame, missing_frames)

    def _list_directory(self, directory: str) -> List[str]:
        """List the files in a directory, caching the result."""
        if directory not in self._dir_listings:
            try:
                with os.scandir(directory) as entries:
                    self._dir_listings[directory] = [entry.name for entry in entries if entry.is_file()]
            except OSError as e:
                self.logger.debug(f"Could not list directory {directory}: {e}")
                self._dir_listings[directory] = []
        return self._dir_listings[directory]


class FileCopier:
    """Handles the actual file copying operations."""
    
    def __init__(self, logger: Logger, dry_run: bool = False, verify: bool = False):
        self.logger = logger
        self.dry_run = dry_run
        self.verify = verify
        self.transfer_start_time = 0
        self.total_bytes_transferred = 0
        
        # Keep track of failures
        self.copy_failures = []
    
    def copy_files(self, files_to_copy: List[Tuple[str, str]], show_progress: bool = False) -> Tuple[int, int]:
        """
        Copy files from source to destination.
        
        Args:
            files_to_copy: List of (source_path, dest_path) tuples
            show_progress: Whether to show progress bar
            
        Returns:
            Tuple (copied_count, total_bytes_copied)
        """
        copied_count = 0
        total_bytes_copied = 0
        
        # Reset failure list
        self.copy_failures = []
        
        if not files_to_copy:
            return copied_count, total_bytes_copied
        
        if show_progress:
            progress = ProgressBar(len(files_to_copy), prefix='Copy Progress')
        else:
            progress = None
        
        self.transfer_start_time = time.time()
        
        for i, (src_path, dest_path) in enumerate(files_to_copy):
            if not self.dry_run:
                success, file_size = self._copy_file(src_path, dest_path)
                
                if success:
                    copied_count += 1
                    total_bytes_copied += file_size
                    self.total_bytes_transferred += file_size
                    
                    # Calculate and display transfer speed periodically
                    if copied_count % 10 == 0 and progress is None:  # Only show if not using progress bar
                        speed = self._calculate_transfer_speed()
                        sys.stdout.write(f"\rTransfer Speed: {speed:.2f} MB/s")
                        sys.stdout.flush()
            else:
                # In dry run mode, just log what would happen
                self.logger.log(f"  WOULD COPY: {src_path} -> {dest_path}", console=False)
                copied_count += 1
                try:
                    total_bytes_copied += os.path.getsize(src_path)
                except (FileNotFoundError, PermissionError):
                    pass
            
            # Update progress bar
            if progress:
                progress.update(i + 1)
        
        # Show final progress information
        if progress is None and not self.dry_run and copied_count > 0:
            speed = self._calculate_transfer_speed()
            sys.stdout.write(f"\rTransfer Speed: {speed:.2f} MB/s\n")
            sys.stdout.flush()
        
        # Log any failures
        if self.copy_failures:
            self.logger.log(f"\nWARNING: {len(self.copy_failures)} files could not be copied:", console=True)
            for src, dest, error in self.copy_failures[:10]:  # Show first 10 failures
                self.logger.log(f"  {src} -> {dest}: {error}", console=True)
            
            if len(self.copy_failures) > 10:
                self.logger.log(f"  ... and {len(self.copy_failures) - 10} more failures", console=True)
        
        return copied_count, total_bytes_copied
    
    def _copy_file(self, src_path: str, dest_path: str) -> Tuple[bool, int]:
        """
        Copy a single file with verification.

        The file is copied to a temporary name and only renamed to its final
        name once the copy (and verification, if enabled) succeeds, so an
        interrupted copy never leaves a partial file under the real name.

        Args:
            src_path: Source file path
            dest_path: Destination file path

        Returns:
            Tuple (success, file_size)
        """
        temp_path = self.partial_path(dest_path)
        try:
            # Ensure destination directory exists
            os.makedirs(os.path.dirname(dest_path), exist_ok=True)

            # Get file size for reporting
            file_size = os.path.getsize(src_path)

            # Copy file to its temporary name
            shutil.copy2(src_path, temp_path)

            # Verify copy if requested
            if self.verify:
                if not self._verify_copy(src_path, temp_path):
                    error_msg = "File verification failed"
                    self.logger.log(f"  ERROR: {error_msg}: {src_path} -> {dest_path}", console=False)
                    self.copy_failures.append((src_path, dest_path, error_msg))
                    return False, 0

            # Move the finished copy into place, replacing any existing file
            os.replace(temp_path, dest_path)

            # Log success
            self.logger.log(f"  Copied to: {dest_path}", console=False)
            return True, file_size

        except Exception as e:
            self.logger.log(f"  ERROR: Failed to copy: {src_path} -> {dest_path}", console=False)
            self.logger.log(f"  Error details: {str(e)}", console=False)
            self.copy_failures.append((src_path, dest_path, str(e)))
            return False, 0
        finally:
            # Remove the temporary file after a failure or interruption
            if os.path.exists(temp_path):
                try:
                    os.remove(temp_path)
                except OSError as e:
                    self.logger.debug(f"Could not remove temporary file {temp_path}: {e}")

    @staticmethod
    def partial_path(dest_path: str) -> str:
        """Return the temporary path a file is copied to before being moved into place."""
        dest_dir, filename = os.path.split(dest_path)
        return os.path.join(dest_dir, f".{filename}.partial")

    def files_match(self, src_path: str, dest_path: str) -> bool:
        """
        Check whether an existing destination file matches its source by size and hash.

        Args:
            src_path: Source file path
            dest_path: Destination file path

        Returns:
            True if the files match, False otherwise
        """
        try:
            src_size = os.path.getsize(src_path)
            if src_size != os.path.getsize(dest_path):
                return False

            # Use the same hash strategy as copy verification
            if src_size > 1 * 1024 * 1024 * 1024:
                return self._calculate_sample_hash(src_path) == self._calculate_sample_hash(dest_path)
            return self._calculate_file_hash(src_path) == self._calculate_file_hash(dest_path)
        except OSError as e:
            self.logger.debug(f"Could not compare {src_path} with {dest_path}: {e}")
            return False
    
    def _verify_copy(self, src_path: str, dest_path: str) -> bool:
        """
        Verify that a file was copied correctly using size and hash comparison.
        
        Args:
            src_path: Source file path
            dest_path: Destination file path
            
        Returns:
            True if verification passed, False otherwise
        """
        try:
            # Check file sizes match
            src_size = os.path.getsize(src_path)
            dest_size = os.path.getsize(dest_path)
            
            if src_size != dest_size:
                error_msg = f"File size mismatch: {src_path} ({src_size} bytes) -> {dest_path} ({dest_size} bytes)"
                self.logger.log(f"  VERIFY ERROR: {error_msg}")
                return False
            
            # Determine hash strategy based on file size
            if src_size > 1 * 1024 * 1024 * 1024:  # Files larger than 1GB
                # For very large files, use a sample-based hash to reduce computation time
                src_hash = self._calculate_sample_hash(src_path)
                dest_hash = self._calculate_sample_hash(dest_path)
                hash_type = "XXHash64 sampled hash"
            else:
                # For smaller files, calculate full hash
                src_hash = self._calculate_file_hash(src_path)
                dest_hash = self._calculate_file_hash(dest_path)
                hash_type = "XXHash64 full hash"
            
            # Compare hashes
            if src_hash != dest_hash:
                error_msg = f"Hash mismatch: {src_path} ({hash_type}, src hash: {src_hash}) -> {dest_path} (dest hash: {dest_hash})"
                self.logger.log(f"  VERIFY ERROR: {error_msg}")
                return False
            
            # Log successful verification
            self.logger.log(f"  VERIFY SUCCESS: {src_path}\n  {src_size} bytes, {hash_type}\n  Source: {src_hash}\n  Destination: {dest_hash}")
            
            return True
        except Exception as e:
            error_msg = f"Verification error for {src_path}: {str(e)}"
            self.logger.log(f"  VERIFY ERROR: {error_msg}")
            self.logger.debug(traceback.format_exc())
            return False
    
    def _calculate_sample_hash(self, file_path: str) -> str:
        """
        Calculate a hash for very large files by sampling specific parts of the file.

        This method calculates a hash based on:
        - First 16 KB
        - Middle 16 KB
        - Last 16 KB

        Args:
            file_path: Path to the file

        Returns:
            XXHash64 hash of sampled file sections

        Raises:
            OSError: If file cannot be read
        """
        hasher = xxhash.xxh64()
        f = None
        try:
            file_size = os.path.getsize(file_path)
            f = open(file_path, 'rb')

            # Sample sections for very large files
            sample_size = 16 * 1024  # 16 KB

            # Read first 16 KB
            f.seek(0)
            hasher.update(f.read(sample_size))

            # Read middle 16 KB
            if file_size > 3 * sample_size:
                f.seek(file_size // 2 - sample_size // 2)
                hasher.update(f.read(sample_size))

            # Read last 16 KB
            if file_size > 2 * sample_size:
                f.seek(file_size - sample_size)
                hasher.update(f.read(sample_size))

            return hasher.hexdigest()
        finally:
            if f is not None:
                f.close()
    
    def _calculate_file_hash(self, file_path: str) -> str:
        """
        Calculate XXHash64 hash of a file.

        Args:
            file_path: Path to the file

        Returns:
            XXHash64 hash as hex string

        Raises:
            OSError: If file cannot be read
        """
        hasher = xxhash.xxh64()
        f = None
        try:
            f = open(file_path, 'rb')
            # Read file in chunks to avoid loading large files into memory
            for chunk in iter(lambda: f.read(4096), b''):
                hasher.update(chunk)
            return hasher.hexdigest()
        finally:
            if f is not None:
                f.close()
    
    def _calculate_transfer_speed(self) -> float:
        """Calculate current transfer speed in MB/s."""
        elapsed_time = max(1, time.time() - self.transfer_start_time)
        return self.total_bytes_transferred / elapsed_time / (1024 * 1024)


class DiskSpaceChecker:
    """Checks available disk space before copy operations."""
    
    @staticmethod
    def check_available_space(dest_dir: str, required_kb: int) -> bool:
        """
        Check if there's enough disk space in the destination directory.
        
        Args:
            dest_dir: Destination directory
            required_kb: Required space in KB
            
        Returns:
            True if enough space is available, False otherwise
        """
        try:
            # Ensure the directory exists for checking
            expanded_dest_dir = os.path.expanduser(dest_dir)
            os.makedirs(expanded_dest_dir, exist_ok=True)
            
            # Get available space
            if sys.platform == 'win32':
                free_bytes = shutil.disk_usage(dest_dir).free
                available_kb = free_bytes // 1024
            else:
                try:
                    # Use df command on Unix-like systems for more accurate space info
                    df_output = subprocess.check_output(['df', '-k', dest_dir]).decode('utf-8')
                    available_kb = int(df_output.strip().split('\n')[1].split()[3])
                except (subprocess.SubprocessError, IndexError, ValueError):
                    # Fallback to Python's disk_usage
                    free_bytes = shutil.disk_usage(dest_dir).free
                    available_kb = free_bytes // 1024
            
            # Check if enough space is available with a safety margin (5%)
            safety_margin = int(required_kb * 0.05)
            total_required = required_kb + safety_margin
            
            if available_kb < total_required:
                print(f"Error: Insufficient disk space in destination directory.")
                print(f"Available: {available_kb // 1024} MB")
                print(f"Required: {total_required // 1024} MB (including 5% safety margin)")
                return False
            
            return True
        except Exception as e:
            print(f"Error checking disk space: {str(e)}")
            return False


class FileProcessor:
    """Main class that orchestrates the file copying process."""
    
    def __init__(self, args):
        # Core parameters
        self.source_dirs = args.source_dirs
        self.dest_dirs = args.dest_dirs  # This is now a list of destination directories
        self.file_list = args.file_list
        self.edl_file = args.edl_file
        self.log_file = args.log_file

        # Burn-in parameters
        self.burn_in_video = args.burn_in_video
        self.burn_in_names = args.burn_in_names
        self.burn_in_boxes = args.burn_in_boxes or []
        self.burn_in_scan_only = args.burn_in_scan_only
        self.burn_in = bool(self.burn_in_video or self.burn_in_names)
        self.burn_in_names_output = f"{args.log_file}.burnin.txt"
        self.burn_in_report_output = f"{args.log_file}.burnin.csv"
        
        # Class-wide set to track unique source paths
        self.unique_src_paths = set()

        # Operation flags
        self.show_progress = args.show_progress
        self.use_regex = args.use_regex
        self.max_size = args.max_size
        self.exclude_file = args.exclude_file
        self.dry_run = args.dry_run
        self.verify = args.verify
        self.debug = args.debug
        self.first_match_only = args.first_match_only
        self.copy_image_sequences = args.copy_image_sequences

        # EDL files and burn-in names use case-insensitive search
        self.case_sensitive = not (args.edl_file or self.burn_in)
        
        # Initialize logger
        self.logger = Logger(args.log_file, args.dry_run, args.debug)
        
        # Initialize other components
        self.edl_parser = EDLParser(self.logger)
        self.file_finder = FileFinder(self.logger, self.case_sensitive, self.use_regex)
        self.file_copier = FileCopier(self.logger, self.dry_run, self.verify)
        self.sequence_detector = ImageSequenceDetector(self.logger)

        # Statistics
        self.total_patterns = 0
        self.found_files = 0
        self.copied_files = 0
        self.missing_patterns = 0
        self.existing_files = 0
        self.size_exceeded_files = 0
        self.excluded_files = 0
        self.total_bytes_copied = 0
        self.missing_patterns_list = []
        self.total_dirs_searched = 0
        self.replaced_files = 0
        self.duplicate_files = 0
        self.image_sequences = 0
        self.image_sequence_frames = 0
        self.lookalike_matches = 0

    def _validate_destination(self, dest_dir):
        """Validate a destination directory."""
        expanded_dest_dir = os.path.expanduser(dest_dir)
        
        # Create destination directory if it doesn't exist and not in dry run mode
        if not self.dry_run and not os.path.isdir(expanded_dest_dir):
            try:
                os.makedirs(expanded_dest_dir)
                self.logger.log(f"Created destination directory: {dest_dir}")
            except Exception as e:
                raise ValueError(f"Failed to create destination directory: {dest_dir} - {str(e)}")
        elif self.dry_run and not os.path.isdir(expanded_dest_dir):
            self.logger.log(f"Note: Destination directory does not exist, but would be created in actual run: {dest_dir}")

    def run(self):
        """Run the file processing operation."""
        try:
            start_time = time.time()
            self.logger.debug(f"Starting file processing operation")
            
            # Validate all inputs
            self._validate_inputs()

            # Initialize a set to track all unique directories searched
            all_dirs_searched = set()
            
            # Get file patterns to process - do this once
            if self.edl_file:
                patterns = self.edl_parser.parse_edl_file(self.edl_file)
            elif self.burn_in_video:
                patterns = self._read_burn_in()
                if self.burn_in_scan_only:
                    print(f"Burn-in scan completed. Names written to: {self.burn_in_names_output}")
                    return 0
            else:
                patterns = self._load_file_list()
            
            self.total_patterns = len(patterns)
            
            # Load exclude patterns if specified - do this once
            exclude_patterns = self._load_exclude_patterns()
            
            # Log initial information about the operation
            self.logger.log(f"\n======================================================")
            self.logger.log(f"Source Directories: {', '.join(self.source_dirs)}")
            if self.edl_file:
                self.logger.log(f"EDL File: {self.edl_file}")
                self.logger.log("Using case-insensitive file matching")
            elif self.burn_in:
                self.logger.log(f"Burn-in Video: {self.burn_in_video}" if self.burn_in_video
                                else f"Burn-in Names: {self.burn_in_names}")
                self.logger.log("Using case-insensitive file matching, then look-alike character matching")
            else:
                self.logger.log(f"File List: {self.file_list}")
            if self.verify:
                self.logger.log("Verification: Enabled")
            self.logger.log(f"Image sequences: {'Enabled' if self.copy_image_sequences else 'Disabled'}")
            self.logger.log(f"======================================================\n")
            
            # Process each pattern ONCE to find all matching files
            all_matched_files = {}  # Dict mapping pattern to list of source files
            
            # Show progress for pattern search if necessary
            if self.show_progress and self.total_patterns > 5:
                print(f"Analyzing files...")
                progress = ProgressBar(self.total_patterns, prefix='Pattern Search Progress')
            else:
                progress = None
            
            # Process file patterns to find all matching source files
            self.missing_patterns_list = []
            lookalike_messages = []
            for i, pattern in enumerate(patterns):
                # Update progress
                if progress:
                    progress.update(i + 1)
                
                # Find files matching the pattern
                found_files, pattern_found, dirs_searched = self.file_finder.find_file(
                    pattern, self.source_dirs, exclude_patterns, self.max_size, self.first_match_only
                )
                
                # A burn-in name with no exact match may have been misread by OCR
                if not pattern_found and self.burn_in:
                    found_files, lookalike_dirs = self.file_finder.find_lookalikes(
                        pattern, self.source_dirs, exclude_patterns, self.max_size, self.first_match_only
                    )
                    dirs_searched.update(lookalike_dirs)
                    if found_files:
                        pattern_found = True
                        self.lookalike_matches += 1
                        for file_path in found_files:
                            lookalike_messages.append(
                                f"  LOOK-ALIKE MATCH: burn-in name '{pattern}' matched file: {file_path}")

                # Add to the total directories searched
                for dir_path in dirs_searched:
                    all_dirs_searched.add(os.path.abspath(dir_path))
                
                # Store results for this pattern
                all_matched_files[pattern] = (found_files, pattern_found)
                
                # Track missing patterns
                if not pattern_found:
                    self.logger.log(f"  No files found matching: {pattern} in any source directory", console=False)
                    self.logger.log_missing(pattern)
                    self.missing_patterns += 1
                    self.missing_patterns_list.append(pattern)
            
            # Finish progress display
            if progress:
                print()  # New line after progress bar

            # Logged after the search so the lines do not run into the progress bar
            for message in lookalike_messages:
                self.logger.log(message)

            # Expand matched frames into their full image sequences
            if self.copy_image_sequences:
                dest_subdirs = self._expand_image_sequences(all_matched_files, exclude_patterns)
            else:
                dest_subdirs = {}

            # Now process each destination directory
            overall_result = 0
            for dest_idx, dest_dir in enumerate(self.dest_dirs):
                # Log that we're processing this destination
                self.logger.log(f"\n======================================================")
                self.logger.log(f"Processing destination {dest_idx+1}/{len(self.dest_dirs)}: {dest_dir}")
                self.logger.log(f"======================================================\n")
                
                # Validate the destination directory
                self._validate_destination(dest_dir)
                
                # Reset the unique source paths for each destination
                self.unique_src_paths = set()

                # Process matched files for this destination
                expanded_dest_dir = os.path.expanduser(dest_dir)
                all_files_to_process = []
                all_files_to_copy = []
                planned_dest_paths = set()

                # Process found files for this destination
                for pattern, (found_files, pattern_found) in all_matched_files.items():
                    if pattern_found:
                        for src_path in found_files:
                            # Skip if this source path has already been processed
                            if src_path in self.unique_src_paths:
                                continue

                            self.unique_src_paths.add(src_path)

                            filename = os.path.basename(src_path)
                            dest_path = os.path.join(expanded_dest_dir, dest_subdirs.get(src_path, ''), filename)

                            # Files with the same name from different sources would overwrite
                            # each other, so keep the first. Compare case-insensitively since
                            # many destination drives are case-insensitive.
                            if dest_path.lower() in planned_dest_paths:
                                self.duplicate_files += 1
                                self.logger.log(f"  SKIPPED duplicate: {src_path} has the same destination "
                                                f"as another file: {dest_path}", console=False)
                                continue
                            planned_dest_paths.add(dest_path.lower())

                            # Add file to processing list
                            all_files_to_process.append((src_path, dest_path))

                            # Check if file already exists in destination - use absolute paths
                            if not os.path.exists(os.path.abspath(dest_path)):
                                all_files_to_copy.append((src_path, dest_path))
                                self.logger.debug(f"Will copy: {src_path} -> {dest_path}")
                            elif self._existing_file_matches(src_path, dest_path):
                                self.existing_files += 1
                                self.logger.log_existing(filename)
                                self.logger.debug(f"File already exists: {dest_path}")
                            else:
                                # An incomplete earlier copy or a different file: copy over it
                                self.replaced_files += 1
                                all_files_to_copy.append((src_path, dest_path))
                                # Dry runs only write to the console, so show planned replacements there
                                action = 'WOULD REPLACE' if self.dry_run else 'REPLACING'
                                self.logger.log(f"  {action}: {dest_path} (does not match {src_path})",
                                                console=self.dry_run)
                
                # Calculate total size of files to copy (handle missing files gracefully)
                total_size_bytes = 0
                for src, _ in all_files_to_copy:
                    try:
                        total_size_bytes += os.path.getsize(src)
                    except (OSError, IOError) as e:
                        self.logger.debug(f"Could not get size for {src}: {e}")
                total_size_kb = total_size_bytes // 1024
                
                # Check disk space for this destination
                if not self.dry_run:
                    if not DiskSpaceChecker.check_available_space(dest_dir, total_size_kb):
                        self.logger.log(f"Error: Insufficient disk space in destination: {dest_dir}")
                        overall_result = 1
                        continue  # Skip this destination, try the next one
                else:
                    self.logger.log(f"Would check for at least {total_size_kb // 1024} MB of free space in {dest_dir}")
                
                # Log information about files to copy for this destination
                self._log_files_info(all_files_to_process, all_files_to_copy, total_size_kb)
                
                # Copy files to this destination
                self.found_files = len(all_files_to_process)
                dest_copied_files, dest_bytes_copied = self.file_copier.copy_files(
                    all_files_to_copy, self.show_progress
                )
                
                # Update statistics
                self.copied_files += dest_copied_files
                self.total_bytes_copied += dest_bytes_copied
            
            # Calculate final statistics
            self.total_dirs_searched = len(all_dirs_searched)
            self.missing_patterns = len(self.missing_patterns_list)

            # Transfer filter statistics from file_finder to processor
            self.excluded_files = self.file_finder.excluded_files
            self.size_exceeded_files = self.file_finder.size_exceeded_files

            # Check for copy failures and update return value
            if self.file_copier.copy_failures:
                self.logger.log(f"Warning: {len(self.file_copier.copy_failures)} files failed to copy")
                overall_result = 1

            # Calculate elapsed time
            elapsed_time = time.time() - start_time
            self.logger.debug(f"Operation completed in {elapsed_time:.2f} seconds")

            # Log overall summary
            self._log_summary(elapsed_time)

            return overall_result

        except KeyboardInterrupt:
            self.logger.log("\nOperation cancelled by user.")
            return 130  # 128 + SIGINT(2)
        except Exception as e:
            self.logger.log(f"Error: {str(e)}")
            self.logger.debug(traceback.format_exc())
            return 1

    def _expand_image_sequences(self, all_matched_files: Dict[str, Tuple[List[str], bool]],
                                exclude_patterns: List[str]) -> Dict[str, str]:
        """
        Replace matched frames of image sequences with every frame of their sequence.

        Args:
            all_matched_files: Dictionary mapping each pattern to (found_files, pattern_found),
                updated in place
            exclude_patterns: List of patterns to exclude

        Returns:
            Dictionary mapping each frame's source path to its destination subfolder
        """
        dest_subdirs = {}
        sequence_frames = {}  # First frame path -> frames kept after filtering

        for pattern, (found_files, pattern_found) in all_matched_files.items():
            expanded_files = []
            for src_path in found_files:
                sequence = self.sequence_detector.detect(src_path)
                if sequence is None:
                    expanded_files.append(src_path)
                    continue

                # Several patterns can point into the same sequence; expand it once
                sequence_key = sequence.frames[0]
                if sequence_key not in sequence_frames:
                    frames = [frame for frame in sequence.frames
                              if frame == src_path or not self._is_filtered(frame, exclude_patterns)]
                    sequence_frames[sequence_key] = frames
                    self.image_sequences += 1
                    self.image_sequence_frames += len(frames)
                    self.logger.log(f"Image sequence: {sequence.name} ({len(frames)} frames, "
                                    f"{sequence.first_frame}-{sequence.last_frame}) in "
                                    f"{os.path.dirname(src_path)} -> {sequence.name}/")
                    if sequence.missing_frames:
                        plural = 's' if sequence.missing_frames != 1 else ''
                        self.logger.log(f"  WARNING: {sequence.missing_frames} frame{plural} missing between "
                                        f"{sequence.first_frame} and {sequence.last_frame}")

                for frame in sequence_frames[sequence_key]:
                    dest_subdirs[frame] = sequence.name
                    expanded_files.append(frame)

            all_matched_files[pattern] = (expanded_files, pattern_found)

        return dest_subdirs

    def _is_filtered(self, file_path: str, exclude_patterns: List[str]) -> bool:
        """Apply the exclude patterns and size limit to a file, counting any it filters out."""
        if exclude_patterns and self.file_finder._should_exclude(file_path, exclude_patterns):
            self.file_finder.excluded_files += 1
            return True
        if self.max_size > 0:
            try:
                if self.file_finder._get_file_size_mb(file_path) > self.max_size:
                    self.file_finder.size_exceeded_files += 1
                    return True
            except OSError:
                return True
        return False

    def _existing_file_matches(self, src_path: str, dest_path: str) -> bool:
        """Check whether a file already at the destination is a complete copy of its source."""
        try:
            if os.path.getsize(src_path) != os.path.getsize(dest_path):
                return False
        except OSError:
            return False
        # Size is the quick check; with verification enabled, compare hashes too
        return not self.verify or self.file_copier.files_match(src_path, dest_path)

    def _validate_inputs(self):
        """Validate all input parameters."""
        # Check source directories
        for src_dir in self.source_dirs:
            # Ensure paths are expanded and absolute for validation
            expanded_src_dir = os.path.abspath(src_dir)
            if not os.path.isdir(expanded_src_dir):
                raise ValueError(f"Source directory does not exist: {src_dir}")
            
            if not os.access(expanded_src_dir, os.R_OK):
                raise ValueError(f"Source directory is not readable: {src_dir}")
        
        # Check destination directories
        if not self.dest_dirs and not self.burn_in_scan_only:
            raise ValueError("No destination directories specified")
        
        for dest_dir in self.dest_dirs:
            # Ensure paths are expanded for validation
            expanded_dest_dir = os.path.abspath(os.path.expanduser(dest_dir))
            
            # Check if destination paths are valid
            try:
                # Check if path is too long
                if len(expanded_dest_dir) > 260:  # Maximum path length on Windows
                    self.logger.log(f"Warning: Destination path may be too long: {dest_dir}")
            except Exception as e:
                raise ValueError(f"Invalid destination directory path: {dest_dir} - {str(e)}")
        
        # Check EDL file or file list
        if self.edl_file:
            if not os.path.isfile(self.edl_file):
                raise ValueError(f"EDL file does not exist: {self.edl_file}")
            
            if not os.access(self.edl_file, os.R_OK):
                raise ValueError(f"EDL file is not readable: {self.edl_file}")
        elif self.burn_in_video:
            if not os.path.isfile(self.burn_in_video):
                raise ValueError(f"Burn-in video does not exist: {self.burn_in_video}")

            if not os.access(self.burn_in_video, os.R_OK):
                raise ValueError(f"Burn-in video is not readable: {self.burn_in_video}")

            # Check the boxes now, before a long scan
            regions = import_burnin_ocr('regions')
            regions.validate_boxes([regions.parse_box(box) for box in self.burn_in_boxes])
        elif self.file_list or self.burn_in_names:
            file_list = self.file_list or self.burn_in_names
            if not os.path.isfile(file_list):
                raise ValueError(f"File list does not exist: {file_list}")
            
            if not os.access(file_list, os.R_OK):
                raise ValueError(f"File list is not readable: {file_list}")
        else:
            raise ValueError("A file list (-f), EDL file (--edl) or burn-in video (--burn-in) must be specified")
        
        # Check exclude file
        if self.exclude_file:
            if not os.path.isfile(self.exclude_file):
                raise ValueError(f"Exclude file does not exist: {self.exclude_file}")
            
            if not os.access(self.exclude_file, os.R_OK):
                raise ValueError(f"Exclude file is not readable: {self.exclude_file}")
        
        # Create log directory if needed
        log_dir = os.path.dirname(self.log_file)
        if log_dir and not os.path.isdir(log_dir) and not self.dry_run:
            try:
                os.makedirs(log_dir)
                self.logger.debug(f"Created log directory: {log_dir}")
            except Exception as e:
                raise ValueError(f"Failed to create log directory: {log_dir} - {str(e)}")
    
    def _load_exclude_patterns(self) -> List[str]:
        """Load exclude patterns from exclude file."""
        exclude_patterns = []
        
        if self.exclude_file and os.path.isfile(self.exclude_file):
            try:
                with open(self.exclude_file, 'r', encoding='utf-8', errors='replace') as f:
                    for line in f:
                        line = line.strip()
                        if line and not line.startswith('#'):
                            exclude_patterns.append(line)
                
                self.logger.log(f"Loaded {len(exclude_patterns)} exclude patterns")
                
            except Exception as e:
                self.logger.log(f"Warning: Error loading exclude patterns: {str(e)}")
        
        return exclude_patterns
    
    def _load_file_list(self) -> List[str]:
        """Load file patterns from file list."""
        patterns = []
        file_list = self.file_list or self.burn_in_names
        
        try:
            with open(file_list, 'r', encoding='utf-8', errors='replace') as f:
                for line in f:
                    line = line.strip()
                    if line and not line.startswith('#'):
                        patterns.append(line)
            
            self.logger.debug(f"Loaded {len(patterns)} patterns from {file_list}")
            
        except Exception as e:
            self.logger.log(f"Error loading file list: {str(e)}")
            raise
        
        return patterns
    
    def _read_burn_in(self) -> List[str]:
        """
        Read the file names burned into the burn-in video.

        The names are also written to a text file, in the form of a file list,
        and to a CSV report of every name read. Both are written in a dry run
        too, since they are the result of the scan rather than of copying.

        Returns:
            The names found, to be searched for like the lines of a file list
        """
        scanner = import_burnin_ocr('scanner')
        regions = import_burnin_ocr('regions')
        boxes = [regions.parse_box(box) for box in self.burn_in_boxes]

        self.logger.log(f"Reading burn-in names from: {self.burn_in_video}")
        if boxes:
            self.logger.log(f"Burn-in boxes given: {len(boxes)}")
        else:
            self.logger.log("No burn-in boxes given. Looking for them in the video...")

        result = scanner.scan_video(
            self.burn_in_video, boxes,
            progress=self._burn_in_progress('Burn-in Scan Progress'),
            detect_progress=self._burn_in_progress('Burn-in Box Detection Progress')
        )

        for line in scanner.describe_boxes(result):
            self.logger.log(f"  {line}")
        left_out = import_burnin_ocr('autodetect').left_out_message(result.fields_left_out)
        if left_out:
            self.logger.log(f"Warning: {left_out}")
        self.logger.log(f"Burn-in scan: {result.frame_count} frames checked, {result.read_count} OCR reads, "
                        f"{self._format_time(result.elapsed)}")
        self.logger.log(f"Burn-in names found: {len(result.names)}")
        for sighting, name in result.merged:
            self.logger.log(f"  MERGED misread: '{sighting.name}' into '{name}'", console=False)
        for sighting in result.rejected:
            self.logger.log(f"  REJECTED (not read consistently): '{sighting.name}'", console=False)
        if result.merged or result.rejected:
            self.logger.log(f"Burn-in misreads merged: {len(result.merged)}, rejected: {len(result.rejected)}")

        # Write the names and the report next to the log file
        log_dir = os.path.dirname(self.log_file)
        if log_dir:
            os.makedirs(log_dir, exist_ok=True)
        scanner.write_names(result, self.burn_in_names_output)
        scanner.write_report(result, self.burn_in_report_output)
        self.logger.log(f"Burn-in names written to: {self.burn_in_names_output}")
        self.logger.log(f"Burn-in report written to: {self.burn_in_report_output}")

        return result.names

    def _burn_in_progress(self, prefix: str):
        """Create a callback that shows the progress of a burn-in scan stage, if progress is on."""
        if not self.show_progress:
            return None

        state = {'bar': None, 'count': -1}

        def update(count: int, total: int) -> None:
            if state['bar'] is None:
                state['bar'] = ProgressBar(total, prefix=prefix)
            # The frame count of a video is an estimate until the last frame is read
            if count != state['count']:
                state['bar'].total = max(1, total)
                state['bar'].update(count)
                state['count'] = count

        return update

    def _log_files_info(self, all_files: List[Tuple[str, str]], files_to_copy: List[Tuple[str, str]], 
                       total_size_kb: int) -> None:
        """Log information about files to copy."""
        msg_prefix = '' if not self.dry_run else 'Would '
        
        self.logger.log(f"Files to {msg_prefix}process: {len(all_files)}")
        self.logger.log(f"Files to {msg_prefix}copy: {len(files_to_copy)}")
        self.logger.log(f"Total copy size {msg_prefix}be: {total_size_kb // 1024} MB")
        
        if self.show_progress:
            print(f"Files to {msg_prefix}process: {len(all_files)}")
            print(f"Files to {msg_prefix}copy: {len(files_to_copy)}")
            print(f"Total copy size {msg_prefix}be: {total_size_kb // 1024} MB")
            print("")
            
            if self.dry_run:
                print("Analyzing what would be copied (dry run)...")
            else:
                print("Starting copy operation...")
    
    def _log_summary(self, elapsed_time: float) -> None:
            """Log summary statistics."""
            # Calculate transfer speed
            avg_speed = (self.total_bytes_copied / max(1, elapsed_time)) / (1024 * 1024) if elapsed_time > 0 else 0
            
            # Format time for display
            time_str = self._format_time(elapsed_time)
            
            # Create summary text
            summary = [
                "",
                "======================================================",
                f"{'Dry Run ' if self.dry_run else ''}Summary - {datetime.datetime.now()}",
                f"Source directories specified: {len(self.source_dirs)}",
                f"Total directories searched: {self.total_dirs_searched}",
                f"Patterns processed: {self.total_patterns}",
                f"Files found : {self.found_files}",
                f"Files {'that would be ' if self.dry_run else ''}copied : {self.copied_files}",
                f"Files {'that would be ' if self.dry_run else ''}skipped : {self.existing_files}",
                f"Files {'that would be ' if self.dry_run else ''}replaced (did not match source): {self.replaced_files}",
                f"Duplicate filenames skipped: {self.duplicate_files}",
                f"Patterns with no matches: {self.missing_patterns}",
                f"Files excluded by pattern: {self.excluded_files}",
                f"Files excluded by size: {self.size_exceeded_files}",
                f"Total data {'that would be ' if self.dry_run else ''}copied: {self.total_bytes_copied // (1024 * 1024)} MB",
                f"Total elapsed time: {time_str}"
            ]

            # Add image sequence information if applicable
            if self.image_sequences:
                summary.insert(-1, f"Image sequences: {self.image_sequences} ({self.image_sequence_frames} frames)")

            # Add speed information if applicable
            if elapsed_time > 0 and self.total_bytes_copied > 0:
                summary.append(f"Average Transfer Speed: {avg_speed:.2f} MB/s")
            
            # Add EDL file information if applicable
            if self.edl_file:
                summary.append(f"EDL file parsed: {self.edl_file}")

            # Add burn-in information if applicable
            if self.burn_in:
                summary.insert(-1, f"Burn-in names matched by look-alike characters: {self.lookalike_matches}")
            if self.burn_in_video:
                summary.append(f"Burn-in video scanned: {self.burn_in_video}")
            
            summary.append("======================================================")
            
            # Log summary
            for line in summary:
                self.logger.log(line)
            
            # Output summary to console
            print(f"{'Dry run completed' if self.dry_run else 'Operation completed'}. See {self.log_file} for details.")

            if self.edl_file:
                print(f"EDL file parsed: {self.edl_file}")
            if self.burn_in_video:
                print(f"Burn-in names: {self.burn_in_names_output}")
                print(f"Burn-in report: {self.burn_in_report_output}")
            
            # Display information about additional log files
            if not self.dry_run:
                if self.missing_patterns > 0:
                    print(f"Missing files log: {self.logger.missing_log} ({self.missing_patterns} patterns with no matches)")
                if self.existing_files > 0:
                    print(f"Existing files log: {self.logger.existing_log} ({self.existing_files} files already in destination)")
    
    def _format_time(self, seconds: float) -> str:
        """Format seconds into a human-readable time string."""
        m, s = divmod(int(seconds), 60)
        h, m = divmod(m, 60)
        if h > 0:
            return f"{h}h {m}m {s}s"
        elif m > 0:
            return f"{m}m {s}s"
        else:
            return f"{s}s"


def parse_arguments():
    """Parse command line arguments."""
    script_name = os.path.basename(sys.argv[0])

    parser = argparse.ArgumentParser(
        description="File Search and Copy Utility v3.5",
        formatter_class=argparse.RawTextHelpFormatter,
        epilog=f"""Examples:
  Using a simple file list:
  {script_name} -s /path/source1,/path/source2 -d /path/dest -f files.txt -l log.txt

  Parsing an EDL file to extract source filenames:
  {script_name} -s /path/source1,/path/source2 -d /path/dest --edl project.edl -l log.txt

  Perform a dry run with an EDL file:
  {script_name} -s /path/source1,/path/source2 -d /path/dest --edl project.edl -l log.txt -n
  
  Using glob patterns (default):
  First create a file list:
     echo "*.jpg" > files.txt       # Match all JPG files
     echo "doc_*.pdf" >> files.txt  # Match PDFs starting with "doc_"
     echo "file_[0-9].txt" >> files.txt  # Match file_0.txt through file_9.txt
  Then run:
  {script_name} -s /path/source1,/path/source2 -d /path/dest -f files.txt -l log.txt

  Using regular expressions (with -r flag):
  First create a file with regex patterns:
     echo "^.*\\.jpg$" > regex.txt         # Match all JPG files
     echo "^doc_.*\\.pdf$" >> regex.txt    # Match PDFs starting with "doc_"
     echo "^file_[0-9]\\.txt$" >> regex.txt  # Match file_0.txt through file_9.txt
   Then run:
  Using a simple file list with multiple source and destination directories:
  {script_name} -s /path/source1 -s /path/source2 -d /path/dest1 -d /path/dest2 -f files.txt -l log.txt

  Parsing an EDL file to extract source filenames:
  {script_name} -s /path/source1 -s "Path with, comma" -d /path/dest -d "/another/dest, with comma" --edl project.edl -l log.txt

  Reading the file names burned into a video, finding the burn-in boxes automatically:
  {script_name} -s /path/source -d /path/dest --burn-in reference.mov -l log.txt -p

  Reading burn-in names from two boxes, then checking the list before copying:
  {script_name} --burn-in reference.mov --burn-in-box 0.02,0.03,0.4,0.08 --burn-in-box 0.02,0.88,0.4,0.08 --burn-in-scan-only -l log.txt
  {script_name} -s /path/source -d /path/dest --burn-in-names log.txt.burnin.txt -l log.txt
  """
    )

    # Required options (source and destination are not needed with --burn-in-scan-only)
    parser.add_argument('-s', '--source', dest='source_dirs', action='append',
                        help='Directory to search in (can be specified multiple times)')
    parser.add_argument('-d', '--dest', dest='dest_dirs', action='append',
                        help='Directory to copy files to (can be specified multiple times)')
    parser.add_argument('-l', '--log', dest='log_file', required=True,
                        help='Log file to write operations to (will append if exists)')
    
    # File list options (one required)
    file_group = parser.add_mutually_exclusive_group(required=True)
    file_group.add_argument('-f', '--file-list', dest='file_list',
                          help='File containing list of filenames to search for (one per line)')
    file_group.add_argument('--edl', dest='edl_file',
                          help='Parse an EDL file to extract source filenames (uses case-insensitive search)')
    file_group.add_argument('--burn-in', dest='burn_in_video', metavar='VIDEO_FILE',
                          help='Read the file names burned into a video and search for them.\n'
                               'Every frame is checked. Needs the burn-in packages in requirements.txt')
    file_group.add_argument('--burn-in-names', dest='burn_in_names', metavar='NAMES_FILE',
                          help='Search for the names in a list written by --burn-in (after checking\n'
                               'or editing it), matching them the same way as --burn-in does')

    # Burn-in options
    parser.add_argument('--burn-in-box', dest='burn_in_boxes', action='append', metavar='X,Y,W,H',
                        help='Where a burn-in name is in the frame: left, top, width and height as\n'
                             'fractions of the frame, e.g. 0.02,0.03,0.4,0.08 (up to 12 boxes;\n'
                             'default: find the boxes automatically)')
    parser.add_argument('--burn-in-scan-only', dest='burn_in_scan_only', action='store_true',
                        help='With --burn-in: write the names found to LOG_FILE.burnin.txt and stop,\n'
                             'without searching or copying')
    
    # Additional options
    parser.add_argument('-p', '--progress', dest='show_progress', action='store_true',
                        help='Show progress during copy operations')
    parser.add_argument('-r', '--regex', dest='use_regex', action='store_true',
                        help='Use regular expressions instead of glob patterns')
    parser.add_argument('-m', '--max-size', dest='max_size', type=int, default=0,
                        help='Skip files larger than MAX_SIZE (in MB)')
    parser.add_argument('-x', '--exclude', dest='exclude_file',
                        help='Skip files that match patterns in EXCLUDE_FILE')
    parser.add_argument('-n', '--dry-run', dest='dry_run', action='store_true',
                        help='Perform a dry run (no actual file copying)')
    parser.add_argument('--first-match-only', dest='first_match_only', action='store_true',
                   help='Only use the first match found for each pattern')
    parser.add_argument('--image-sequences', dest='copy_image_sequences', action='store_true', default=True,
                        help='If a matched file is one frame of an image sequence in its folder,\n'
                             'copy the full sequence into a subfolder (default: on)')
    parser.add_argument('--no-image-sequences', dest='copy_image_sequences', action='store_false',
                        help='Copy only the matched files, not the image sequences they belong to')
    
    # New advanced options
    parser.add_argument('--verify', dest='verify', action='store_true',
                        help='Verify copied files with size and hash comparison')
    parser.add_argument('--debug', dest='debug', action='store_true',
                        help='Enable detailed debug logging')
    
    args = parser.parse_args()

    # Check options that depend on each other
    if args.burn_in_boxes and not args.burn_in_video:
        parser.error('--burn-in-box can only be used with --burn-in')
    if args.burn_in_scan_only and not args.burn_in_video:
        parser.error('--burn-in-scan-only can only be used with --burn-in')
    if not args.burn_in_scan_only:
        missing = [option for option, value in (('-s/--source', args.source_dirs), ('-d/--dest', args.dest_dirs))
                   if not value]
        if missing:
            parser.error(f"the following arguments are required: {', '.join(missing)}")
    
    # Process source directories
    args.source_dirs = [os.path.expanduser(d) for d in args.source_dirs or []]
    args.dest_dirs = [os.path.expanduser(d) for d in args.dest_dirs or []]
    
    return args


def main():
    """Main entry point for the script."""
    # Setup signal handlers for graceful termination
    setup_signal_handlers()

    try:
        args = parse_arguments()

        # Validate max_size parameter
        if args.max_size < 0:
            print("Error: --max-size cannot be negative")
            return 1

        processor = FileProcessor(args)
        # Register processor for signal handler cleanup
        set_active_processor(processor)
        return processor.run()
    except KeyboardInterrupt:
        print("\nOperation cancelled by user.")
        return 130  # 128 + SIGINT(2)
    except Exception as e:
        print(f"Error: {str(e)}")
        traceback.print_exc()
        return 1


if __name__ == "__main__":
    sys.exit(main())
