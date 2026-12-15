# File Search and Copy Utility - Usage Guide

A powerful tool for searching and copying files across multiple directories with support for EDL parsing, glob patterns, regex matching, and reading the file names burned into a video. Available in both CLI and GUI versions.

**Version:** 3.5 (CLI) / 1.4 (GUI)

## Table of Contents
- [Overview](#overview)
- [CLI Version](#cli-version)
- [GUI Version](#gui-version)
- [macOS App](#macos-app)
- [Features](#features)
- [Usage Examples](#usage-examples)
- [Advanced Usage](#advanced-usage)
- [Troubleshooting](#troubleshooting)
- [Running Tests](#running-tests)

---

## Overview

### What It Does

This utility searches for files across multiple source directories and copies them to destination directories. It's particularly useful for:

- **Post-Production Workflows:** Extract files referenced in EDL (Edit Decision List) files, or named in the burn-in of a reference video
- **Asset Management:** Copy files matching specific patterns from large media libraries
- **Batch Operations:** Process hundreds or thousands of files automatically
- **Archive Restoration:** Locate and copy files from backup drives

### Key Features

✅ **Multiple Search Modes:**
- Simple filename matching
- Glob patterns (`*.mov`, `file_[0-9].mp4`)
- Regular expressions
- EDL file parsing (automatic source file extraction)
- Image sequences (copies every frame when a matched file is one frame of a sequence)
- Video burn-in (reads the file names burned into a video with OCR)

✅ **Robust File Handling:**
- Multiple source directories (searches all)
- Multiple destination directories (copies to all)
- Automatic duplicate handling
- File verification (size + hash comparison)
- Safe resume (interrupted copies are never mistaken for finished ones)
- Size filtering (skip large files)

✅ **Safety Features:**
- Dry-run mode (preview without copying)
- Detailed logging (main log + missing files log)
- Progress tracking with ETA
- Graceful error handling

✅ **Two Interfaces:**
- **CLI:** Fast, scriptable, automation-friendly
- **GUI:** Point-and-click setup, live progress and console output, a review step for burn-in names

On a Mac there is also a [native app](#macos-app) that needs no Python.

---

## CLI Version

### Installation & Requirements

```bash
# Required Python version (see System Requirements: burn-in needs a newer one)
python3 --version  # 3.7+

# Recommended: install into a virtual environment, so the script always runs
# with the Python that has its packages
python3 -m venv venv
source venv/bin/activate

# Install all dependencies (CLI, GUI and burn-in)
pip install -r requirements.txt

# Or only what the CLI needs, without the GUI or reading burn-in names from video (--burn-in)
pip install xxhash chardet
```

The burn-in options also need the `src` folder that sits next to `copy_file_list.py`. The other options work with the script on its own.

### Basic Syntax

```bash
python copy_file_list.py -s SOURCE_DIRS -d DEST_DIRS -l LOG_FILE \
    (-f FILE_LIST | --edl EDL_FILE | --burn-in VIDEO_FILE | --burn-in-names NAMES_FILE) [OPTIONS]
```

### Required Arguments

| Argument | Description | Example |
|----------|-------------|---------|
| `-s, --source` | Source directory to search (can be repeated) | `-s /media/drive1 -s /media/drive2` |
| `-d, --dest` | Destination directory (can be repeated) | `-d /output -d /backup` |
| `-l, --log` | Log file path (will append if exists) | `-l operations.log` |
| `-f, --file-list` | Text file with filenames/patterns (one per line) | `-f files.txt` |
| `--edl` | EDL file to parse for source filenames | `--edl project.edl` |
| `--burn-in` | Video whose burned-in file names are read and searched for | `--burn-in reference.mov` |
| `--burn-in-names` | List of names written by `--burn-in`, after checking or editing it | `--burn-in-names log.txt.burnin.txt` |

**Note:** You must specify exactly **one** of `-f`, `--edl`, `--burn-in` or `--burn-in-names`. `-s` and `-d` are not needed with `--burn-in-scan-only`.

### Optional Arguments

| Argument | Description | Default |
|----------|-------------|---------|
| `-p, --progress` | Show progress bar during copy operations | Off |
| `-r, --regex` | Use regex instead of glob patterns | Glob |
| `-m, --max-size` | Skip files larger than N MB | No limit |
| `-x, --exclude` | File with exclude patterns (one per line) | None |
| `-n, --dry-run` | Preview without copying | Off |
| `--first-match-only` | Use only the first match found per pattern | Off |
| `--image-sequences` | If a matched file is one frame of an image sequence in its folder, copy the full sequence into a subfolder | On |
| `--no-image-sequences` | Copy only the matched files, not the image sequences they belong to | |
| `--burn-in-box X,Y,W,H` | With `--burn-in`: where a burned-in name is in the frame, as fractions of the frame (can be repeated, up to 12) | Found automatically |
| `--burn-in-scan-only` | With `--burn-in`: write the names found and stop, without searching or copying | Off |
| `--verify` | Verify copied files (size + hash check) | Off |
| `--debug` | Enable detailed debug logging | Off |

### Log Files

The utility creates two log files:

1. **Main Log** (`operations.log`):
   - All operations and results
   - Copy successes and failures
   - Timestamps and statistics

2. **Missing Files Log** (`operations.log.missing.txt`):
   - Files that couldn't be found
   - Quick reference for troubleshooting
   - One filename per line

With `--burn-in`, two more files are written next to the log (see [Video Burn-in](#2-video-burn-in-ocr)):

- **Burn-in names** (`operations.log.burnin.txt`): the names read, one per line
- **Burn-in report** (`operations.log.burnin.csv`): every name read, with where and when it was seen

In the GUI, the list as it stood after **Review Names Before Copying** is also saved, as `operations.log.burnin.reviewed.txt`.

Burn-in names with no matching file go into the missing files log like any other pattern.

---

## GUI Version

### Installation & Requirements

```bash
# Install all dependencies (GUI and burn-in)
pip install -r requirements.txt

# Or only what the GUI needs, without the Video Burn-in input method
pip install PyQt5 xxhash chardet

# Launch the GUI
python copy_file_list_gui.py
```

Launch the GUI from the folder that holds `copy_file_list.py`, with the virtual environment activated. The GUI does its work by running `python3 copy_file_list.py` in the current folder, so that `python3` needs the requirements too.

### GUI Interface Overview

Everything is in one window: the settings at the top, then the **Run** and **Cancel** buttons and a progress bar, and the output at the bottom. Drag the divider above the output to give either part more room.

#### Directories

- **Source Directories:** click **Add...** for each folder to search. Every folder listed is searched. Select one and click **Remove** to take it off the list.
- **Destination Directories:** click **Add...** for each folder the files should be copied to. With more than one, every file is copied to each.
- **Log File:** where the log is written; click **Browse...** to choose a new file or an existing log to add to. The missing files log and any burn-in files are written next to it.

The source and destination folders are remembered for the next session. Folders that no longer exist are dropped.

#### Input Method

Choose where the names to search for come from:

- **File List:** a text file with one name or pattern per line (**Browse...**), or type the list with **Enter List...**. A typed list is saved to a temporary file in your home folder, which is deleted when the GUI closes.
- **EDL File:** an EDL to take the source file names from (**Browse...**).
- **Video Burn-in:** a video with the file names burned into the picture (**Browse...**). See [Video Burn-in](#2-video-burn-in-ocr) and [Example 10](#example-10-burn-in-in-the-gui).
  - **Set Burn-in Boxes...** opens the video so you can draw a box around each burned-in name (up to 12), or find them with **Auto-Detect**. The table under the picture shows what is read in each box on the frame shown. The line below the video path shows how many boxes are set, or says they will be found automatically.
  - **Review Names Before Copying:** after the burn-in is read, show the names found so they can be checked and edited before any files are copied (default: on).

#### Options

| Option | What it does | Default |
|--------|--------------|---------|
| **Show Progress** | Updates the progress bar as files are copied | On |
| **First Match Only** | Uses only the first file found for each name or pattern | On (off in the CLI) |
| **Dry Run** | Searches without copying, and reports how many files would be copied | Off |
| **Verify Copies** | Checks each copy against its source (size + hash) | Off |
| **Use Regex** | Treats the list as regular expressions instead of glob patterns | Off |
| **Copy Image Sequences** | If a matched file is one frame of an image sequence in its folder, copies the full sequence into a subfolder | On |
| **Max Size (MB)** | Skips files larger than this | No Limit |
| **Exclude** | A file of patterns to skip (**Browse...**), or type them with **Enter List...** | None |

The CLI's `--debug` option has no checkbox in the GUI.

#### Running

- **Run** checks that there is at least one source folder, one destination folder, a log file and an input, then starts. The console and the **Files Processed** list are cleared at the start of each run.
- **Cancel** stops the run, after asking you to confirm. Closing the window during a run also asks first.
- The status next to the progress bar shows what is happening (**Running...**, **Reading burn-in names...**) and how the run ended: **Operation completed successfully**, **Dry run completed successfully** or **Operation failed with exit code N**.
- With **Video Burn-in** and **Review Names Before Copying**, a run has two stages. The names are read first and the **Review Burn-in Names** window opens; copying starts when you click **Continue**. Cancelling the review ends the run with nothing copied.

#### Output

- **Console Output:** everything the copy tool prints, starting with the exact command it was run with (which also works on the command line). Lines about errors and failures are red, warnings orange, and copies and completions green. **Clear Console** empties it.
- **Files Processed:** meant to list each file as it is copied. At present it stays empty, because the copy tool writes those lines only to the log file.

The log file is written just as it is when the tool is run from the command line, and lists every file copied. A dry run doesn't write a log file; it only prints to the console.

---

## macOS App

The `macos/` folder holds a native Mac app with the same features as the GUI: file lists, EDLs and video burn-ins, with the box and review screens. It is written in Swift and needs no Python or other installs. It requires macOS 14 or later and runs on Apple silicon and Intel Macs.

It has its own version number (1.0.0) and is built from source with Xcode. See [macos/README.md](macos/README.md) for how to build and use it, and for the few places where it differs from the Python tool on purpose.

---

## Features

### 1. EDL File Parsing

**What is an EDL?**
An Edit Decision List is a text file used in video editing that contains information about clips, timecodes, and source files.

**Automatic Source Extraction:**
The utility detects which editor produced the EDL and extracts source filenames from the matching comment fields:

| Editor | Source field | Example |
|--------|--------------|---------|
| Avid Media Composer | `SOURCE FILE` | `*SOURCE FILE: A001_C002_0101AB.MXF` |
| Adobe Premiere Pro | `FROM CLIP NAME` / `TO CLIP NAME` | `* FROM CLIP NAME:  interview_take3.mp4` |

If an EDL contains any `SOURCE FILE` lines, only those are used (Avid EDLs also carry `FROM CLIP NAME` comments, which hold clip names rather than filenames). Otherwise the `FROM CLIP NAME` lines are used, along with the `TO CLIP NAME` lines Premiere Pro writes for the incoming clip of a transition. Premiere Pro generator clips that have no media file (Black Video, Color Matte, Bars and Tone, Universal Counting Leader, Transparent Video, Adjustment Layer) are skipped.

**Premiere Pro note:** `FROM CLIP NAME` is the clip's name in the Premiere project. If clips were renamed in the Project panel, the names in the EDL will not match the files on disk, so those clips will be reported as missing.

**Benefits:**
- No need to manually create file lists
- Automatically extracts all referenced media
- Case-insensitive matching (finds `Clip001.mov` if EDL has `clip001.MOV`)

**Example:**
```bash
# Parse EDL and copy all referenced files
python copy_file_list.py \
    -s /media/raw_footage \
    -d /media/project_files \
    --edl final_cut.edl \
    -l copy_log.txt
```

### 2. Video Burn-in (OCR)

Reads the file names burned into a video (a reference export with source clip names on screen, for example) and searches for those files, as if the names had been typed into a file list. The names go through the same steps as a file list: exclude patterns, size limit, first match only, image sequences, verification and multiple destinations all apply.

```bash
# Find the burn-in boxes automatically, then search and copy
python copy_file_list.py -s /Volumes/Media -d /Volumes/Output \
    --burn-in reference.mov -l logs/burnin.log -p

# Say where the names are (faster and more reliable), and only read the names
python copy_file_list.py --burn-in reference.mov \
    --burn-in-box 0.02,0.03,0.40,0.08 --burn-in-box 0.02,0.88,0.40,0.08 \
    --burn-in-scan-only -l logs/burnin.log -p

# Check or edit logs/burnin.log.burnin.txt, then search and copy
python copy_file_list.py -s /Volumes/Media -d /Volumes/Output \
    --burn-in-names logs/burnin.log.burnin.txt -l logs/burnin.log -p
```

**How the video is read:**
- Every frame is checked. Each burn-in box is compared with the frame it was last read on, and OCR only runs when the text may have changed, plus a routine re-read every 12 frames. When one name replaces another, the new one is read on its first frame.
- The comparison follows the pixels of the name itself, so the backing behind the text does not need to be solid. Names on a semi-transparent box, or with no box at all, are read the same way; picture moving behind them only causes some extra re-reads.
- A name is used once it has been read on three frames in a row. Shorter flashes and readings that never settle are listed in the report as rejected, not searched for.
- Timecodes and counters are left out, including ones inside a box you draw.

**Burn-in boxes:**
- Up to 12 boxes, each holding one name field. The names from all boxes go into one list, so a name shown in more than one box is searched for and copied once.
- Each box is read separately, so a scan takes longer with every box added: about twice as long for twice the boxes. Draw boxes only around the names you want.
- A box is written as `X,Y,W,H`: left edge, top edge, width and height as fractions of the frame, so `0.02,0.03,0.40,0.08` starts 2% from the left and 3% from the top and is 40% of the frame wide and 8% high. The GUI writes these for you.
- Leave room in the box for longer names than the one on screen.
- With no boxes, the video is sampled for text that stays in the same place and changes like a file name. Text that never changes (a watermark) is only used when nothing else is found.
- Every name field found this way is used, up to 12. If more are found, the ones seen least often are left out and a warning says how many, on the command line and in the **Set Burn-in Boxes** window. Set the boxes by hand to choose which are read.

**How names are matched to files:**
- Matching ignores case. A name with an extension must match the whole filename; a name without one (many burn-ins show only the clip name) matches a file with that name and any extension.
- OCR cannot always tell `0` from `O` or `1` from `I` and `l`, and sometimes drops a space. A name with no exact match is searched for again ignoring those differences. Each such match is logged as `LOOK-ALIKE MATCH` with the name read and the file used, and counted in the summary.
- Spellings that differ only by case, spaces or look-alike characters (`0`/`O`, `1`/`I`/`l`) are always treated as one name, whichever boxes they were read in and however long each was on screen. The spelling seen on the most frames across all boxes is the one searched for; if two were seen equally often, the one read with more confidence. The others are listed in the report as `merged into ...` and are not searched for separately.
- Two different files whose names differ only in those characters (`A001_C0O1.mov` and `A001_C001.mov`) therefore share one entry, and only one of them is searched for. To get the other as well, tick its spelling in the **Review Burn-in Names** window, or add it to the names list (`LOG.burnin.txt`) and run again with `--burn-in-names`.

**Files written next to the log:**
- `LOG.burnin.txt`: the names found, one per line, in the form of a file list. It can be edited and passed back with `--burn-in-names`.
- `LOG.burnin.csv`: every name read, with its box, when it was first seen, how many frames it was on screen for, the OCR confidence, and whether it was accepted, merged or rejected.
- Both are written in a dry run too, since they come from reading the video and not from copying.

**In the GUI:** choose **Video Burn-in**, pick the video, and optionally **Set Burn-in Boxes...**. With **Review Names Before Copying** ticked, the names are read first and shown in a list where you can correct a name, untick names to leave out, tick a spelling that was set aside, or add a name by hand. Copying starts when you click **Continue**; the reviewed list is saved as `LOG.burnin.reviewed.txt`.

**Limits to know about:**
- Speed depends on the computer and on how often names change. On a 4-core machine, 1080p test clips with a name change every two seconds were read at about 45 frames per second with two boxes and 75 to 95 with one. More boxes slow a scan in proportion: on another test clip, four boxes ran at half the speed of two, and eight at a quarter. Finding the boxes automatically adds roughly 20 seconds at the start.
- A name on screen for fewer than three frames is not used. A name that appears in a box that was empty, with picture moving behind it, can be picked up as much as 12 frames late, so it needs to stay on screen for about 15 frames to be sure of being caught.
- A name made mostly of look-alike characters (`IMG_1I0O.dng`) can be read with a character missing, which look-alike matching cannot repair. Check the review list or the report for names like that.
- The reading rules have so far been tuned on generated test clips, not on a wide range of real burn-ins.
- **The zsh script (`copy_file_list.sh`) does not have the burn-in features.** They are in the Python CLI and the GUI only. A names list written by the Python tool can be given to the zsh script with `-f`, without look-alike matching.

### 3. Pattern Matching

#### Glob Patterns (Default)

Simple wildcards for flexible matching:

| Pattern | Matches | Example |
|---------|---------|---------|
| `*` | Any characters | `*.mov` matches all MOV files |
| `?` | Single character | `file_?.mp4` matches `file_1.mp4`, `file_A.mp4` |
| `[abc]` | Character set | `file_[123].mp4` matches `file_1.mp4`, `file_2.mp4` |
| `[0-9]` | Character range | `clip_[0-9][0-9].mov` matches `clip_00.mov` to `clip_99.mov` |

**Example file list** (`patterns.txt`):
```
*.mp4
*.mov
interview_*.wav
scene_[0-9][0-9]_take*.mov
```

#### Regular Expressions

More powerful pattern matching with `-r` flag:

| Pattern | Matches |
|---------|---------|
| `^.*\.mp4$` | All MP4 files |
| `^interview_\d+\.mov$` | `interview_001.mov`, `interview_002.mov`, etc. |
| `^scene_\d{2}_take\d+\.` | `scene_01_take1.mov`, `scene_05_take12.mp4` |
| `(clip\|scene)_\d+` | Files starting with "clip" or "scene" followed by numbers |

**Example regex file** (`regex_patterns.txt`):
```
^.*\.mov$
^interview_\d+_[a-zA-Z]+\.wav$
^B00[0-9]C[0-9]{3}.*\.mxf$
```

### 4. Multiple Source/Destination Directories

**Multiple Sources:**
Search across multiple drives or folders:
```bash
python copy_file_list.py \
    -s /Volumes/Drive1 \
    -s /Volumes/Drive2 \
    -s /network/archive \
    -d /output \
    -f files.txt -l log.txt
```

**Multiple Destinations:**
Copy to multiple locations simultaneously:
```bash
python copy_file_list.py \
    -s /media/raw \
    -d /project/media \
    -d /backup/media \
    -f files.txt -l log.txt
```

### 5. Dry-Run Mode

Preview operations without copying:

```bash
python copy_file_list.py \
    -s /source \
    -d /dest \
    -f files.txt \
    -l log.txt \
    -n  # Dry run flag
```

**Output shows:**
```
WOULD COPY: /source/file1.mp4 → /dest/file1.mp4
WOULD COPY: /source/file2.mov → /dest/file2.mov
MISSING: file3.wav (not found in any source directory)

Dry run completed. No files were copied.
```

### 6. File Verification

Ensure copied files are identical to originals:

```bash
python copy_file_list.py \
    -s /source \
    -d /dest \
    -f files.txt \
    -l log.txt \
    --verify  # Enable verification
```

**Verification Process:**
1. Copy file to a temporary file in the destination
2. Compare file sizes
3. Compute xxHash checksums
4. Verify checksums match
5. Move the temporary file into place, or delete it if verification failed
6. Log verification result

With `--verify`, files already in the destination with the right size are also hash-checked against the source, and copied again if they don't match.

**Note:** Verification adds ~20-30% to total copy time but ensures data integrity.

### 7. Resuming Interrupted Copies

Each file is copied to a hidden temporary file (`.filename.partial`) next to its destination, and only renamed to its real name once the copy, and verification if enabled, has finished. If a copy is interrupted, the temporary file is removed, so nothing under the real name is ever half-written. Just run the same command again to finish the job.

When a file with the same name is already in the destination:

| Existing file | What happens |
|---------------|--------------|
| Same size as the source | Skipped and listed in the existing files log |
| Different size | Copied over, logged as `REPLACING` (dry run: `WOULD REPLACE`) |

If two source files would land on the same destination path (the same filename on two source drives), only the first is copied; the other is logged as `SKIPPED duplicate`.

### 8. Image Sequences

When a matched file is one frame of an image sequence, the whole sequence is copied into a subfolder named after it. This is on by default; turn it off with `--no-image-sequences` (CLI) or the **Copy Image Sequences** checkbox (GUI).

For example, a Premiere Pro EDL that references `ZZ100_501.take_1.1001.exr` copies every frame of that sequence:

```
/dest/ZZ100_501.take_1/ZZ100_501.take_1.1001.exr
/dest/ZZ100_501.take_1/ZZ100_501.take_1.1002.exr
...
```

**How sequences are detected:**
- Only these extensions are treated as frames: `exr`, `dpx`, `tif`, `tiff`, `png`, `tga`, `cin`, `dng`, `ari`. JPEG files are not, because numbered JPEGs are almost always individual photos.
- The frame number is the last run of digits before the extension, so a version number earlier in the name (`shot_v002.1001.exr`) is part of the sequence name.
- Frames must be in the same folder and share the name, extension and zero-padding width. At least two frames are needed.
- Hidden files, including the `._` files macOS writes on exFAT drives, are ignored.
- Missing frame numbers within the sequence are logged as a warning.
- The subfolder is named after the part of the filename before the frame number. Frames named only by number (`0001.exr`) use the name of their source folder.

Exclude patterns and `--max-size` apply to each frame.

---

## Usage Examples

### Example 1: Copy Specific Files

**Scenario:** Copy a list of specific files from one drive to another.

**File list** (`my_files.txt`):
```
clip_001.mov
clip_002.mov
interview_final.wav
graphics_logo.png
```

**Command:**
```bash
python copy_file_list.py \
    -s /Volumes/MediaDrive \
    -d /Volumes/ProjectDrive/assets \
    -f my_files.txt \
    -l copy_log.txt \
    -p  # Show progress
```

### Example 2: EDL-Based Media Copy

**Scenario:** Extract and copy all media referenced in an EDL file.

**Command:**
```bash
python copy_file_list.py \
    -s /Volumes/RawFootage \
    -s /Volumes/Backup \
    -d /Project/Media \
    --edl final_edit.edl \
    -l edl_copy.log \
    -p --verify  # Progress + verification
```

### Example 3: Pattern Matching with Glob

**Scenario:** Copy all MP4 and MOV files matching a pattern.

**Pattern file** (`video_patterns.txt`):
```
*.mp4
*.mov
*_final_*.mp4
scene_[0-9][0-9]_*.mov
```

**Command:**
```bash
python copy_file_list.py \
    -s /Volumes/Camera1 \
    -s /Volumes/Camera2 \
    -d /Project/Video \
    -f video_patterns.txt \
    -l video_copy.log \
    -p
```

### Example 4: Regex Pattern Matching

**Scenario:** Complex pattern matching with regular expressions.

**Regex file** (`advanced_patterns.txt`):
```
^A00[0-9]C[0-9]{3}.*\.mxf$
^interview_\d{3}_take\d+\.mov$
^(scene|clip)_\d+_[a-z]+\.mp4$
```

**Command:**
```bash
python copy_file_list.py \
    -s /media/professional \
    -d /output \
    -f advanced_patterns.txt \
    -l regex_copy.log \
    -r  # Enable regex mode
    -p
```

### Example 5: Size Filtering

**Scenario:** Copy files but skip anything larger than 100MB.

**Command:**
```bash
python copy_file_list.py \
    -s /source \
    -d /dest \
    -f files.txt \
    -l log.txt \
    -m 100  # Max 100 MB
    -p
```

### Example 6: Exclude Patterns

**Scenario:** Copy all files except thumbnails and temp files.

**Exclude file** (`exclude.txt`):
```
*_thumb.jpg
*.tmp
*.cache
*.DS_Store
```

**Command:**
```bash
python copy_file_list.py \
    -s /source \
    -d /dest \
    -f files.txt \
    -l log.txt \
    -x exclude.txt  # Apply exclusions
    -p
```

### Example 7: Dry Run First, Then Execute

**Scenario:** Preview operation before copying.

**Step 1 - Dry run:**
```bash
python copy_file_list.py \
    -s /source \
    -d /dest \
    -f files.txt \
    -l log.txt \
    -n  # Dry run
```

**Review log, then Step 2 - Execute:**
```bash
python copy_file_list.py \
    -s /source \
    -d /dest \
    -f files.txt \
    -l log.txt \
    # Remove -n flag to actually copy
```

### Example 8: Copy the Files in an EDL from the GUI

**Scenario:** Someone who would rather not use the command line needs to copy the media referenced in an EDL.

**Steps:**
1. From the folder that holds the utility, activate the virtual environment and launch the GUI:
   ```bash
   source venv/bin/activate
   python copy_file_list_gui.py
   ```
2. Under **Source Directories**, click **Add...** and choose `/Volumes/MediaDrive`.
3. Under **Destination Directories**, click **Add...** and choose `/Project/Media`.
4. Next to **Log File**, click **Browse...** and choose where the log goes, such as `/Project/Logs/edl_copy.log`.
5. Under **Input Method**, choose **EDL File**, then click **Browse...** and pick `project.edl`.
6. Under **Options**, tick **Dry Run** for a first pass.
7. Click **Run**. The console shows the command being run, then a summary when the run finishes.
8. When the status reads **Dry run completed successfully**, check the summary for **Files found**, **Patterns with no matches** and **Total data that would be copied**.
9. Untick **Dry Run** and click **Run** again to copy. Names with no matching file are listed in `/Project/Logs/edl_copy.log.missing.txt`.

### Example 9: Copy the Clips Named in a Reference Video's Burn-in

**Scenario:** You have a reference export (`reference.mov`) with the camera clip name burned in at the top of the frame and the sound file name at the bottom, and need to pull those files from the camera and sound drives.

**Step 1 - Read the names, without copying anything:**
```bash
python copy_file_list.py --burn-in reference.mov --burn-in-scan-only -l logs/reference.log
```

The boxes found and the number of names read are printed. This is the output for a 10-second test clip with ten names:
```
Reading burn-in names from: reference.mov
No burn-in boxes given. Looking for them in the video...
  Box 1: 0.0000,0.0104,0.5844,0.1528 (auto-detected, e.g. A001_C002_2209AB.mov)
  Box 2: 0.0090,0.8451,0.4300,0.1264 (auto-detected, e.g. 230915_T01.WAV)
Burn-in scan: 240 frames checked, 90 OCR reads, 5s
Burn-in names found: 10
Burn-in names written to: logs/reference.log.burnin.txt
Burn-in report written to: logs/reference.log.burnin.csv
Burn-in scan completed. Names written to: logs/reference.log.burnin.txt
```

If the boxes are right, they can be reused for other videos with the same layout, which skips the detection step:
```bash
python copy_file_list.py --burn-in reel2.mov --burn-in-scan-only -l logs/reel2.log \
    --burn-in-box 0.0000,0.0104,0.5844,0.1528 --burn-in-box 0.0090,0.8451,0.4300,0.1264
```

**Step 2 - Check the names:**
- Open `logs/reference.log.burnin.txt`. Correct any misread name, delete names you don't want, and add any that were missed, one per line.
- `logs/reference.log.burnin.csv` shows each name's OCR confidence and when it was first on screen, plus the readings that were **merged** into another name or **rejected**. A rejected reading can be a real name that was only on screen briefly.

**Step 3 - Dry run, then copy:**
```bash
python copy_file_list.py -s /Volumes/CameraCards -s /Volumes/Sound -d /Volumes/Project/Media \
    --burn-in-names logs/reference.log.burnin.txt -l logs/reference.log -n
```

Check the `LOOK-ALIKE MATCH` lines. Each is a name that only matched a file once `0`/`O` and `1`/`I`/`l` were treated as the same, so make sure the file it found is the right one:
```
  LOOK-ALIKE MATCH: burn-in name 'MVI_001L_S5B8.MXF' matched file: /Volumes/CameraCards/cardA/MVI_0O1l_S5B8.MXF
```

Then run the same command without `-n` (adding `-p --verify` for progress and checked copies). Names with no matching file are listed in `logs/reference.log.missing.txt`.

Steps 1 and 3 can be one command (`--burn-in reference.mov` with `-s` and `-d`) when the names don't need checking.

### Example 10: Burn-in in the GUI

**Scenario:** The same job as Example 9, from the GUI.

**Steps:**
1. Launch the GUI as in [Example 8](#example-8-copy-the-files-in-an-edl-from-the-gui).
2. Under **Source Directories**, click **Add...** for each drive to search; under **Destination Directories**, add where the files should go; next to **Log File**, choose where the log goes.
3. Under **Input Method**, choose **Video Burn-in**, then **Browse...** to pick `reference.mov`.
4. Optional: click **Set Burn-in Boxes...**. Drag on the picture to draw a box around each name (up to 12), or click **Auto-Detect**. Move the frame slider to check that each box still fits the longest names; the table under the picture shows what is read in each box on the frame shown.
5. Leave **Review Names Before Copying** ticked, and click **Run**.
6. When the video has been read, the **Review Burn-in Names** window opens. Double-click a name to correct it, untick names to leave out, or use **Add Name** for one that was missed. Spellings merged into another name are listed unticked (tick one if it is really a different file), and names read with low confidence are flagged.
7. Click **Continue** to search and copy the ticked names. The list as reviewed is saved next to the log as `LOG.burnin.reviewed.txt`.

---

## Advanced Usage

### Automation with Scripts

**Bash script for nightly backups:**

```bash
#!/bin/bash
# daily_media_copy.sh

DATE=$(date +%Y%m%d)
LOG_DIR="/logs/media_copy"
mkdir -p "$LOG_DIR"

python3 /path/to/copy_file_list.py \
    -s /Volumes/Production \
    -s /Volumes/Archive \
    -d /Volumes/Backup \
    -f /config/daily_files.txt \
    -l "$LOG_DIR/copy_$DATE.log" \
    -p --verify

# Email log if errors occurred
if grep -q "ERROR" "$LOG_DIR/copy_$DATE.log"; then
    mail -s "Media Copy Errors - $DATE" admin@example.com < "$LOG_DIR/copy_$DATE.log"
fi
```

**Schedule with cron:**
```bash
# Run daily at 2 AM
0 2 * * * /path/to/daily_media_copy.sh
```

### Python API Usage

The utility can be imported as a module:

```python
from copy_file_list import FileCopyUtility, Logger

# Initialize
logger = Logger('operation.log', dry_run=False)
copier = FileCopyUtility(
    source_dirs=['/source1', '/source2'],
    dest_dirs=['/dest'],
    logger=logger,
    progress=True,
    verify=True
)

# Copy files
patterns = ['*.mp4', '*.mov']
copier.copy_files(patterns)

# Or parse EDL
from copy_file_list import EDLParser
parser = EDLParser(logger)
filenames = parser.parse_edl_file('project.edl')
copier.copy_files(filenames)
```

### Handling Paths with Commas

**Paths containing commas must be quoted:**

```bash
# Incorrect (will fail)
python copy_file_list.py -s /path/with,comma -d /dest -f files.txt -l log.txt

# Correct (quoted)
python copy_file_list.py -s "/path/with,comma" -d /dest -f files.txt -l log.txt
```

### Large-Scale Operations

**Copying 10,000+ files:**

1. **Use dry-run first** to estimate time:
   ```bash
   time python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt -n
   ```

2. **Use first-match-only** if you have duplicates:
   ```bash
   python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt --first-match-only
   ```

3. **Monitor with progress bar:**
   ```bash
   python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt -p
   ```

4. **Verify critical files only:**
   ```bash
   # Create separate lists for critical vs non-critical files
   python copy_file_list.py -s /src -d /dst -f critical.txt -l log.txt -p --verify
   python copy_file_list.py -s /src -d /dst -f other.txt -l log.txt -p
   ```

---

## Troubleshooting

### Issue: "ModuleNotFoundError: No module named 'chardet'" (or `xxhash`, `cv2`)

**Cause:** The script is being run by a Python that doesn't have the requirements installed. On macOS, `python3` is often Homebrew's Python rather than the virtual environment the requirements were installed into.

**Solution:** Run the script with the environment's Python, or activate the environment first:
```bash
venv/bin/python copy_file_list.py ...

# or
source venv/bin/activate
python copy_file_list.py ...
```

To see which Python a command runs: `python3 -c "import sys; print(sys.executable)"`

If only the burn-in packages are missing, `--burn-in` stops with a message naming the missing module (for example `Burn-in scanning needs the 'cv2' module, which is not installed`). The other input methods still work.

---

### Issue: "No burn-in names were found"

**Cause:** No boxes were given, and the automatic search found no text in the video that stays in one place and changes like a file name.

**Solution:** Say where the names are. Use `--burn-in-box X,Y,W,H` (up to 12 times), or draw the boxes with **Set Burn-in Boxes...** in the GUI. See [Video Burn-in](#2-video-burn-in-ocr) for how a box is written.

---

### Issue: Burn-in names are misread or missing

**Solutions:**

1. **Look at the report** (`LOG.burnin.csv`). Readings marked **rejected** were on screen for fewer than three frames, or never settled on one spelling. Ones marked **merged** differ from the name they were merged into only by case, spaces or look-alike characters (`0`/`O`, `1`/`I`/`l`). If one is really a different file, tick it in the review window or add it to the names list.

2. **Give the boxes yourself** instead of relying on automatic detection, and leave room in each box for the longest names.

3. **Fix the list before copying.** Use `--burn-in-scan-only`, edit `LOG.burnin.txt`, then copy with `--burn-in-names` (see [Example 9](#example-9-copy-the-clips-named-in-a-reference-videos-burn-in)). In the GUI, leave **Review Names Before Copying** ticked.

4. **Keep the limits in mind.** A name needs to be on screen for about 15 frames to be sure of being caught. Look-alike matching repairs `0`/`O`, `1`/`I`/`l` and dropped spaces, but not a missing character.

---

### Issue: "File not found" for files that exist

**Causes:**
1. Case sensitivity mismatch
2. Hidden characters in filenames
3. File in subdirectory not being searched

**Solutions:**

1. **Check exact filename:**
   ```bash
   ls -la /source | grep filename
   ```

2. **Use glob pattern to catch variations:**
   ```
   # Instead of: exact_name.mp4
   # Use:
   *exact_name*.mp4
   ```

3. **Enable debug mode:**
   ```bash
   python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt --debug
   ```
   Check log for detailed search information.

---

### Issue: Copy is very slow

**Causes:**
1. Network drive latency
2. Large files
3. File verification enabled
4. Many small files

**Solutions:**

1. **Copy to local drive first:**
   ```bash
   # Copy to fast local disk
   python copy_file_list.py -s /network -d /tmp/local -f files.txt -l log.txt
   # Then move to final destination
   mv /tmp/local/* /final/destination/
   ```

2. **Disable verification for speed:**
   ```bash
   # Without --verify flag
   python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt -p
   ```

3. **Split large operations:**
   ```bash
   # Split file list into chunks
   split -l 1000 large_list.txt chunk_
   # Process each chunk
   for chunk in chunk_*; do
       python copy_file_list.py -s /src -d /dst -f $chunk -l log_$chunk.txt -p
   done
   ```

---

### Issue: "Permission denied" errors

**Solution:**

```bash
# Run with appropriate permissions
sudo python3 copy_file_list.py -s /src -d /dst -f files.txt -l log.txt

# Or fix ownership
sudo chown -R $USER:$USER /destination/directory
```

---

### Issue: GUI doesn't start

**Cause:** Missing PyQt5 dependency

**Solution:**
```bash
# Install PyQt5
pip install PyQt5

# If that fails, try:
pip3 install PyQt5

# On macOS with Homebrew Python:
/opt/homebrew/bin/pip3 install PyQt5
```

---

### Issue: Duplicate files being copied

**Default behavior:** Every match in every source directory is used. If two matches have the same filename, only the first is copied to each destination and the other is logged as `SKIPPED duplicate`.

**To use only one match per pattern, use --first-match-only:**
```bash
python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt --first-match-only
```

---

### Issue: Out of disk space

**Solution - Check space first:**

```bash
# Check available space
df -h /destination

# Estimate required space (dry run)
python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt -n | grep "Total size"
```

---

### Issue: EDL parsing finds no files

**Causes:**
1. EDL format not recognized
2. No "SOURCE FILE" (Avid) or "FROM CLIP NAME" (Premiere Pro) lines in EDL
3. Encoding issues

**Solutions:**

1. **Check EDL format:**
   ```bash
   head -20 project.edl
   # Look for lines like:
   # *SOURCE FILE: filename.mov        (Avid Media Composer)
   # * FROM CLIP NAME:  filename.mov   (Premiere Pro)
   ```

2. **Try different encoding:**
   The tool auto-detects encoding, but if it fails, convert first:
   ```bash
   iconv -f ISO-8859-1 -t UTF-8 project.edl > project_utf8.edl
   ```

3. **Extract filenames manually:**
   ```bash
   grep "SOURCE FILE" project.edl | sed 's/.*: *//' > filenames.txt
   # Premiere Pro EDLs:
   grep "FROM CLIP NAME" project.edl | sed 's/.*: *//' | sort -u > filenames.txt
   python copy_file_list.py -s /src -d /dst -f filenames.txt -l log.txt
   ```

---

### Issue: Progress bar not showing

**Cause:** Progress disabled or output redirected

**Solution:**
```bash
# Ensure -p flag is present
python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt -p

# Don't redirect stdout if you want to see progress
# Bad:  python script.py -p > output.txt
# Good: python script.py -p | tee output.txt
```

---

## Performance Notes

### Speed Estimates

**SSD to SSD:**
- ~100-500 MB/s (depends on drive and interface)
- 1000 small files (1 MB each): ~10-20 seconds
- 100 large files (1 GB each): ~3-5 minutes

**HDD to HDD:**
- ~50-150 MB/s
- 1000 small files: ~30-60 seconds (seek time overhead)
- 100 large files: ~10-15 minutes

**Network Drive:**
- ~10-100 MB/s (depends on network speed)
- Add 2-5× time for network latency

**With Verification:**
- Add ~20-30% to copy time (hash computation)

**Reading a burn-in:**
- Happens before any searching or copying, and depends on the computer, the frame size and how often the names change. See the limits under [Video Burn-in](#2-video-burn-in-ocr) for measured speeds.

### Memory Usage

- **CLI:** ~50-100 MB RAM (constant)
- **GUI:** ~100-200 MB RAM (PyQt5 overhead)
- **Large file lists (100k+ files):** May use up to 500 MB RAM

---

## Tips & Best Practices

### 1. Always Test with Dry Run First

```bash
# Dry run to preview
python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt -n

# Review log
less log.txt

# If good, run for real
python copy_file_list.py -s /src -d /dst -f files.txt -l log.txt
```

### 2. Use Verification for Critical Files

```bash
# For important media or archival copies
python copy_file_list.py -s /src -d /dst -f critical.txt -l log.txt --verify
```

### 3. Organize File Lists by Type

Instead of one huge list:
```
all_files.txt (10,000 lines)
```

Use multiple organized lists:
```
video_files.txt (1,000 lines)
audio_files.txt (5,000 lines)
graphics_files.txt (4,000 lines)
```

Then run separately with appropriate options.

### 4. Keep Logs for Audit Trail

```bash
# Organized log naming
python copy_file_list.py \
    -s /src -d /dst \
    -f files.txt \
    -l "logs/copy_$(date +%Y%m%d_%H%M%S).log"
```

### 5. Check Missing Files Log

After copying, review missing files:
```bash
cat operations.log.missing.txt

# If many missing, might need to:
# - Add more source directories
# - Fix file list patterns
# - Check if files were renamed
```

---

## System Requirements

**Python:**
- CLI on its own: 3.7+
- Full `requirements.txt` (GUI and burn-in): tested with Python 3.13. The current releases of `numpy` and `onnxruntime` need Python 3.12 or later.

**Dependencies:**
- `xxhash` (fast hash computation)
- `chardet` (encoding detection for EDL files)
- `PyQt5` (GUI only)
- `opencv-python-headless`, `rapidocr`, `onnxruntime`, `numpy` (burn-in only)

All of these are listed in `requirements.txt`.

**Platforms:**
- macOS
- Linux
- Windows

**Recommended Hardware:**
- 4 GB RAM minimum
- SSD for best performance
- Fast network connection (for network drives)

---

## Running Tests

The tests live in the `tests/` folder and cover both the Python CLI and the zsh script (zsh tests are skipped if zsh isn't installed). The burn-in tests that read real text from video also need the burn-in packages in `requirements.txt`, and are skipped without them.

```bash
pip install -r tests/requirements.txt
python -m pytest tests
```

The macOS app has its own tests: see [macos/README.md](macos/README.md#tests).

---

## Support & Contributing

For issues, feature requests, or contributions, please refer to the main project repository.

**Common Use Cases:**
- Post-production media consolidation
- Archive restoration
- Batch file operations
- EDL-based workflows
- Pulling the source media named in a reference video's burn-in
- Asset management

---

## Version History

**v1.0.0 (macOS app):**
- First release of the native Mac app: file lists, EDLs and video burn-ins, with the box and review windows, dry run, verified copies and logs. Follows the behaviour of CLI v3.5, with the differences listed in [macos/README.md](macos/README.md#differences-from-the-python-tool)

**v3.5 (CLI) / v1.4 (GUI):**
- Burn-in: up to 12 boxes can be scanned (was 4), each with its own colour in the box window
- Burn-in: spellings that differ only by case, spaces or look-alike characters (0/O, 1/I/l) are always merged into the one seen most across all boxes, so a name shown in more than one box is searched for once
- Burn-in: finding the boxes automatically keeps every name field up to 12, and warns when it had to leave some out
- Not in the zsh script, which stays at v2.9

**v3.4 (CLI) / v1.3 (GUI):**
- Video burn-in: read the file names burned into a video with OCR and search for them (`--burn-in`), from up to four boxes given with `--burn-in-box` or found automatically
- Names with no exact match are matched ignoring look-alike characters (0/O, 1/I/l), with each substitution logged
- `--burn-in-scan-only` and `--burn-in-names` to check the names before copying; the GUI adds a box-drawing screen and a review screen
- Not in the zsh script, which stays at v2.9

**v3.3 (CLI) / v2.9 (zsh script) / v1.2 (GUI):**
- Copy full image sequences into subfolders when a matched file is one frame of a sequence (`--image-sequences`, on by default)
- Interrupted copies are no longer mistaken for finished ones: files are copied to a temporary name first, and existing files whose size doesn't match the source are replaced
- Files with the same name from different sources no longer overwrite each other
- Premiere Pro EDL support

**v3.2 (CLI):**
- Added EDL parsing support
- Improved pattern matching
- Better error handling
- Progress bar with ETA

**v1.1 (GUI):**
- Real-time console output
- Color-coded messages
- Settings persistence
- Improved progress tracking

---

## License

This tool is part of the Post Production Utilities toolkit.
