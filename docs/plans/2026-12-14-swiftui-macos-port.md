# Copy File List for macOS: native Swift and SwiftUI port

**Status:** approved on 2026-12-15 and being built. Progress is at the end of this document.
**Date:** 2026-12-14
**Branch:** `swiftui-macos-port` (starts from the version 3.5 commits, which are not on `master` yet)

## Summary

Build a native Mac app, **Copy File List**, that does what `copy_file_list.py` (CLI 3.5) and its PyQt window do: find the files named in a file list, an EDL, or a video's burn-in, and copy them from the source folders to the destinations. Everything is written in Swift with Apple's own frameworks. No Python, no third-party code. The Python tool is read as the reference for behaviour and is not changed.

The work splits in two:

- **The engine**: a Swift library with no interface, holding every rule the Python script has (lists, EDLs, matching, copying, image sequences, burn-in reading). It is covered by tests.
- **The app**: a SwiftUI window on top of the engine, with the burn-in box and name review screens.

Part 1 is what needs your decision. Part 2 is the build detail.

---

# Part 1: for your approval

## What I checked first

**This Mac can build it.** Xcode 27.2, Swift 6.4, Apple silicon, and XcodeGen 2.46 is already installed. Intel emulation (Rosetta) is present, so the Intel half of a universal app can be run here too. There is no code-signing identity on this Mac (see "Sharing the app" below).

**Size of the job.** The parts to port are about 5,100 lines of Python: the engine and command line (2,117), the burn-in package (1,097) and the three windows (1,877). My estimate is around 6,000 lines of Swift plus tests. It is a large build and will run over several long sessions.

**Apple's text recognition can do the burn-in reading.** This was the biggest unknown, so I tried it on the test clips with a throwaway program (in the scratch folder, not in the repo):

| Clip | Result with Apple's recogniser, "accurate" setting |
|---|---|
| Original test video (720p, 10 names, 2 boxes) | All 10 names read |
| Eight name fields (1080p, 40 names) | All 40 names read |
| Dark text on a light box (1080p) | All names read |
| Small text (10 to 12 pixels tall at 640x360) | Names missed, split or missing a character. The Python engine has the same weakness |

What differs from the Python engine:

- **Different mistakes.** It swaps `0` and `O` more often (`230915_T01.WAV` came back as `230915_TO1.WAV` on 45 of 48 frames), sometimes reads `l` as `|`, and on a few frames dropped a letter (`MV_001I…` for `MVI_0O1l…`). The existing look-alike rules already cover the first kind. The port adds `|` to the look-alike set, and the reading rules will need re-tuning against the same clips.
- **Confidence is nearly always 1.00**, so the "low confidence" flag in the review list will rarely light up, and ties between spellings will mostly be settled by the name itself.
- **The "fast" setting is unusable** for file names (fragments, underscores read as spaces). The port uses "accurate" only.
- **Speed looks at least as good.** Decoding ran at 300 to 1,300 frames per second, and one box read took about 32 ms. Reading the whole frame took 40 to 90 ms on most clips but 2.2 seconds a frame on the original test video, so finding the boxes automatically needs care.

**One limit that comes with going native.** The app opens the videos macOS can open (if QuickTime Player plays it, the app reads it): MOV and MP4 with H.264, HEVC, ProRes and the like. The Python tool reads video through FFmpeg, which opens more formats. A reference video in a format macOS cannot play would need converting first.

*Found while building (M7):* Avid DNxHD and DNxHR video, and MXF files, are read as well when Apple's Pro Video Formats is installed (a download from Apple's support site, [Pro Video Formats 3.2](https://support.apple.com/en-us/106396); it is on this Mac). Without it those files give the "could not open" message, which now says what to install.

## Decisions

**Decided on 2026-12-15:**

1. App plus engine library, no Swift command-line tool (recommended option, no objection).
2. macOS 14 Sonoma or later (recommended option, no objection).
3. **Verify keeps the Python rule.** Files over 1 GB are checked with a sampled hash (first, middle and last 16 KB), smaller files with a hash of the whole file. Hashing 50 GB files in full would take far too long, and the hash is there to check the copy, not to be cryptographic. The app uses the same XXH64 hash as the Python tool, written in Swift, so the two tools report the same hash for the same file.
4. **Swift tests and Python tests are both committed from now on.** The `tests/` line is removed from `.gitignore`. Only the generated 2 MB test video stays out of git.
5. The app lives in a `macos/` folder in this repo.

The options as they were put:

1. **What gets built.**
   - **App plus engine library (recommended).** The app is the product. The engine is a separate library so it can be tested without the interface.
   - App plus a Swift command-line tool as well. About one more milestone of work. Worth it only if you want to drop the Python script on Macs.

2. **Oldest macOS it runs on.**
   - **macOS 14 Sonoma (recommended).** It allows the current way of building SwiftUI apps and still covers edit machines that run a few versions behind.
   - macOS 13: possible, with older and clumsier interface code.
   - macOS 15 or later: slightly less code, but shuts out older systems.

3. **What "Verify copies" checks.** For a file over 1 GB the Python tool hashes only 48 KB of it: the first, middle and last 16 KB. Smaller files are hashed whole.
   - **Hash the whole file, always (recommended).** A sampled check can pass a damaged copy. The cost is reading each large file a second time.
   - Keep the Python behaviour (quick sampled check for big files).
   - Offer both in the app as "Quick" and "Full".

4. **Swift tests in the repo.** You keep the Python tests out of git. A Swift package will not build for anyone else if its test folder is missing.
   - **Commit the Swift tests (recommended).** This also needs one change to `.gitignore`: the `tests/` rule matches a Swift `Tests` folder too on a Mac, so it becomes `/tests/` and still hides only the Python tests.
   - Keep them local only, and leave the test target out of the committed package.

5. **Where it lives.**
   - **A `macos/` folder in this repo (recommended)**, so the app sits beside the Python reference and one README covers both.
   - Its own repository.

## What I decided myself (say so if you disagree)

- **Name:** "Copy File List", bundle identifier `com.snorkem.CopyFileList`, version 1.0.0. The README says it follows CLI 3.5 behaviour.
- **No third-party code** in the app. XcodeGen is used only to create the Xcode project file from a short description; the generated project is committed, so Xcode opens it without XcodeGen.
- **Same files, same names.** The app writes the same log, `.missing.txt`, `.existing.txt`, `.debug.txt`, `.burnin.txt`, `.burnin.csv` and `.burnin.reviewed.txt` files as the Python tool, with the same line formats and the same summary, so lists and habits carry over between the two.
- **Same starting options as the Python window:** First match only on, Copy image sequences on, Review names before copying on. The app also has a Debug log switch, which the Python window lacks.
- **Remembered between launches:** the source and destination folders, the log file and the option switches. The Python window remembers only the folders.
- **Names typed into the app stay in the app.** The Python window writes them to a file in your home folder first.
- **Universal app** (Apple silicon and Intel), tested on Apple silicon and smoke-tested under Rosetta.
- **Not sandboxed.** It has to read and write any volume you point it at. That rules out the Mac App Store, which is not a goal.
- **Native touches, included:** drag folders and files onto the fields, standard open and save panels, light and dark mode, and the Mac is kept awake while a run is in progress.

## Sharing the app

With no Developer ID on this Mac the app is signed for local use only. It runs normally here. On another Mac, macOS will block it the first time until the person approves it in System Settings. Removing that step needs a paid Apple Developer account and notarisation, which is not part of this plan. A DMG can be made at the end if you ask for one.

## Screens

Sketches of the layout, to be refined when they are real. The first interface milestone ends with screenshots for you to react to before the burn-in screens are built.

```
┌ Copy File List ────────────────────────────────────────────────────┐
│ Search in                                                 [+] [−]  │
│   /Volumes/CameraCards/cardA                                       │
│   /Volumes/CameraCards/cardB                                       │
│ Copy to                                                   [+] [−]  │
│   /Volumes/Edit/Pulls                                              │
│────────────────────────────────────────────────────────────────────│
│ Find     (•) File list   ( ) EDL   ( ) Video burn-in              │
│   [ ~/Desktop/pull_list.txt              ] [Choose…] [Type Names…] │
│────────────────────────────────────────────────────────────────────│
│ Options  [ ] Regular expressions      [ ] First match only         │
│          [x] Copy image sequences     [ ] Verify copies            │
│          [ ] Debug log                                             │
│          Skip files over [      ] MB  Exclude [ file ] [Edit…]     │
│ Log file [ ~/Documents/pull.log          ] [Choose…]               │
│                                            [ Dry Run ]  [ Copy ]   │
│────────────────────────────────────────────────────────────────────│
│ Copying 37 of 120   ▓▓▓▓▓▓▓▓░░░░░░░░░░   412 MB/s   about 2 min    │
│ [ Log ] [ Copied 37 ] [ Missing 4 ] [ Skipped 2 ]        [ Cancel ]│
│   A001_C002_2209AB.mov  →  /Volumes/Edit/Pulls/                    │
└────────────────────────────────────────────────────────────────────┘
```

With **Video burn-in** chosen, the Find row becomes: the video, **Set Boxes…** with a line saying how many are set, **Review names before copying**, and **Scan Only**.

```
┌ Burn-in Boxes ─────────────────────────────┐  ┌ Review Burn-in Names ────────────────────┐
│ ┌────────────────────────────────────────┐ │  │ 10 names read from reference.mov         │
│ │ [1 A001_C002.mov ]                     │ │  │ [x] A001_C002_2209AB.mov   box 1  00:00  │
│ │            (video frame)               │ │  │ [x] 230915_TO1.WAV         box 2  00:00  │
│ │ [2 230915_T01.WAV]                     │ │  │ [ ] 230915_T01.WAV  merged into …TO1.WAV │
│ └────────────────────────────────────────┘ │  │ [ ] IMG_1100.dng    rejected             │
│ Frame ──────●──────────  00:00:05:00       │  │                                          │
│ Box  Position             Reads here       │  │ [Add Name] [Remove]   10 names to find   │
│  1   0.02,0.03,0.40,0.08  A001_C002.mov    │  │                     [Cancel] [Continue]  │
│ [Auto-Detect] [Delete] [Clear]   [OK]      │  └──────────────────────────────────────────┘
└────────────────────────────────────────────┘
```

## What will be different from the Python tool, on purpose

- **Long lists search much faster.** The Python tool walks the source folders once for every name. I measured 0.7, 7 and 21 seconds for 10, 100 and 300 names over a 7,800-file folder. The Swift engine walks the folders once and looks every name up in that index. The files found are the same, apart from the cases in the next section.
- **The app runs the engine directly** instead of starting a script and reading its printed output. Progress, the copied list and the missing list come straight from the engine.
- **Copying uses the macOS copy call**, which keeps Finder metadata and extended attributes, and reports progress and stops cleanly inside a large file.
- **`|` joins the look-alike characters** (with `1`, `I` and `l`), because Apple's recogniser makes that mistake.
- **Regular expressions follow Apple's dialect.** Everyday patterns behave the same. A pattern that uses Python-only syntax may not, and the README will say so.
- **"First match only" picks predictably.** Sources are tried in the order listed, as now. Inside a source, Python takes whichever copy the disk happens to list first. The app walks the folders the same way but takes each folder's entries alphabetically, so the same run always picks the same file.
- **Free space is read from macOS directly** instead of from the output of the `df` command.

## Python behaviours the app would not copy

Reading the Python code line by line for this plan turned up places where it does not do what it means to. Approving the plan means the app does what the right-hand column says. Tell me any you want kept exactly as Python has it.

**These change which files are found or copied:**

| In the Python tool | In the app |
|---|---|
| For EDL and burn-in names, any dot in a name is taken to mean "has an extension", so `A001.C002` never finds `A001.C002.mov`. | The exact name is tried first. If nothing is found, it is tried again as a name without an extension. |
| In file-list mode `[` and `]` are wildcard characters, so a listed `clip[1].mov` does not match the file `clip[1].mov`. | A file with exactly the listed name always matches. Wildcards work as before. |
| A name with spaces, `&` or brackets gets a looser second try. If the name also holds a character such as `*` or `?` (as in `* take (1).mov`), that try fails and the source folder is abandoned for that name. | The same looser second try, without the failure. |
| An image sequence that runs from `0999` into `1000` is gathered differently depending on which frame was matched: starting from frame `1000`, frames `0998` and `0999` are left behind. | Frames with the same number of digits are one sequence, whichever frame was matched. |
| An EDL's text encoding is guessed from its first 4,096 bytes. If those are plain ASCII, accented characters later in the file are corrupted and those clips are not found. | The whole file is checked before the encoding is chosen. |
| A file list saved as "UTF-8 with BOM" has an invisible mark attached to its first name, which then never matches. | The mark is removed. |
| A destination inside a source folder is searched like any other folder, so earlier copies are found again as sources. | Destination folders are left out of the search. |

**These only change what is reported:**

- Copy failures in every destination count towards the result. Python looks only at the last destination.
- "Files found" covers the whole run, not just the last destination, and transfer speed is measured over the copying itself.
- Cancelling ends as "Cancelled" with a summary of what was copied. Python ends as "failed with exit code 130" and writes no summary.
- Slips in the log are corrected: `Total copy size be`, `Files to Would process`, the EDL error written three times, debug lines written twice, and "See the log for details" after a dry run that writes no log.

**Kept exactly as in Python**, although they may look odd:

- File-list names match as a prefix: `A001_C002` finds `A001_C002.mov`, and `clip.mov` also finds `clip.mov.bak`.
- File-list matching is case-sensitive. EDL and burn-in matching ignores case and does not read wildcards.
- A name whose only matches were excluded or over the size limit is reported as missing.
- When two sources hold files with the same name, the first is copied and the others are skipped and counted as duplicates.
- A file already at the destination with the same size is skipped (with Verify on, its contents are compared too). One with a different size is replaced.
- Free space is checked for each destination with a 5% margin. A destination that is short is skipped, the others carry on, and the run ends as failed.
- Hidden files are searched.
- The Regular expressions option applies to file lists and exclude patterns, not to EDL or burn-in names.
- A dry run writes no log, missing or existing files. It still writes the burn-in lists.

## Not included

- The zsh script, Windows or Linux. The Python tool stays as it is and remains the cross-platform version.
- A Swift command-line tool (unless you pick it in decision 1).
- Mac App Store, sandboxing, a Developer ID, notarisation, automatic updates.
- Changes to the Python tool, apart from a README section pointing at the app, the `.gitignore` change and its tests going back into git (decision 4).
- New features that the Python tool does not have, beyond the native touches listed above. Ideas that came up and are **not** in this plan: reading the video's real start timecode for the report, a queue of several jobs, Shortcuts support.

## How I will work

- Tests are written first and seen to fail, then the code, as with the last change.
- One milestone at a time (list below). Each ends with the tests passing, a commit on `swiftui-macos-port`, and a short report to you. **Approving this plan is also your go-ahead for those commits.** Nothing is pushed without asking.
- After the engine is finished, and again at the end, a separate review pass reads the Swift code against this plan and the Python reference.
- The Swift behaviour is compared with the Python tool on the same files and clips wherever that is possible (see "Checking against Python").
- This document is updated as milestones finish.

---

# Part 2: build detail

## Layout

```
macos/
  README.md                     Build, run and test instructions
  project.yml                   XcodeGen description of the app project
  CopyFileList.xcodeproj/       Generated from project.yml, committed
  App/                          The SwiftUI app target: windows only
    CopyFileListApp.swift, AppDelegate.swift, Engine.swift (hands the engine to the models)
    Views/                      MainWindow, SetupView, RunBar, ResultsView, PathField, and the
                                burn-in windows (M9)
    Debug/                      Demo states for screenshots (debug builds only)
    Resources/                  Assets (icon, accent colour)
  CopyFileListKit/              A Swift package with two libraries, neither with interface code
    Package.swift
    Sources/CopyFileListKit/    The engine
      Run/                      RunOptions, RunEvent, RunHandle, RunSummary, RunValidation,
                                SummaryText, CopyRun
      Logging/                  RunLogging, RunLog, RunClock
      Input/                    TextDecoding, NameList, EDLParser
      Search/                   NamePattern, FileIndex, FileFinder, SearchFilters, LookAlike
      Sequences/                ImageSequence, ImageSequenceDetector, SequenceExpansion
      Copy/                     CopyPlanner, FileCopier, CopyVerifier, XXHash64, DiskSpace,
                                CopyPath, CopyError
      BurnIn/                   Box, NameCleanup, Timecode, VideoFrames, TextReader, VisionTextReader,
                                BoxTracker, FieldDetector, BurnInScanner, ScanReport
    Sources/AppModels/          What the windows show and decide, without the windows: AppModel,
                                JobForm, JobSettings, SettingsStore, RunMonitor, RunFormat
    Tests/CopyFileListKitTests/
      Support/                  TempTree, RecordingLog, ClipWriter, PythonReference
    Tests/AppModelsTests/       The models, with scripted runs and with the real engine
```

The app's models were first planned as `App/Models/`. They are a library in the package instead, so
that `swift test` covers them without building the app.

## Engine design

- **Language mode:** Swift 6 with the package template's default concurrency settings. Deployment target macOS 14 for the package and the app.
- **One run, one stream of events.** The app starts a run and listens. Cancelling the task cancels the run and removes partial files.

```swift
public struct RunOptions: Sendable {
    public var sources: [URL]
    public var destinations: [URL]
    public var logFile: URL
    public var input: RunInput
    public var useRegex: Bool
    public var maxSizeMB: Int?            // nil: no limit
    public var excludePatterns: [String]
    public var dryRun: Bool
    public var firstMatchOnly: Bool
    public var copyImageSequences: Bool   // default true
    public var verify: Bool
    public var debug: Bool
}

public enum RunInput: Sendable {
    case fileList(URL)
    case names([String])                              // typed into the app
    case edl(URL)
    case burnInVideo(URL, boxes: [Box], scanOnly: Bool)
    case burnInNames(URL)                             // a reviewed .burnin.txt, or names kept in the review screen
}

public enum RunEvent: Sendable {
    case log(String)                                   // a line of the run log
    case phase(RunPhase)                               // readingInput, scanningVideo, searching, copying, verifying
    case scanProgress(frame: Int, of: Int)
    case searchProgress(done: Int, of: Int)
    case found(name: String, files: [URL], lookAlike: Bool)
    case missing(name: String)
    case copyProgress(CopyProgress)                    // files and bytes done and total, bytes per second
    case copied(source: URL, destination: URL)
    case skipped(source: URL, reason: SkipReason)      // alreadyThere, excluded, tooLarge
    case failed(source: URL, message: String)
    case finished(RunSummary)
}

public struct CopyRun: Sendable {
    public init(options: RunOptions, textReader: any TextReader = VisionTextReader())
    public func events() -> AsyncThrowingStream<RunEvent, Error>
}
```

- **Burn-in reading** keeps the Python structure: `Box` (fractions of the frame, up to 12), `BoxTracker` (compares each frame with the last one read and only reads on a change, plus every 12 frames; a name counts after 3 reads in a row), `FieldDetector` (finds the name fields from 20 sampled frames), `BurnInScanner` (pools the boxes, always merges look-alike spellings, counts fields left out) and `ScanReport` (the `.burnin.txt` and `.burnin.csv` files).
- **Text recognition sits behind a protocol**, as the Python engine does, so the rules are tested with pretend frames and a fake reader, and only a few tests need real video:

```swift
public protocol TextReader: Sendable {
    /// Lines of text in a frame, or in one region of it, with where each is and how sure the reader is.
    func readText(in frame: VideoFrame, region: Box?) throws -> [TextLine]
}
```

- **Apple frameworks used:** Foundation (files, text encodings, regular expressions), the Darwin `copyfile` call (copying with progress), AVFoundation (video frames), Vision (`VNRecognizeTextRequest`, accurate, language correction off), SwiftUI and Observation (the app). Each framework call is checked against current Apple documentation when it is written, because several AVFoundation calls were replaced in the macOS 27 SDK; targeting macOS 14 keeps the long-standing ones valid.
- **Verification hash:** XXH64 written in Swift (`XXHash64`), checked against the Python `xxhash` module in the tests. Files over 1 GB are sampled exactly as `FileCopier._calculate_sample_hash` does.
- **Timecode** is a small Swift type (frames to `HH:MM:SS:FF`), since the Python `timecode` module has no Swift counterpart. It follows what `frame_to_timecode` in `src/burnin_ocr/video.py` does today.

## Python reference for each part

The rules are read from these places at each milestone, and each rule gets a test before its Swift code.

| Area | Python reference | Swift |
|---|---|---|
| Logs, missing and existing lists, summary | `Logger`, `FileProcessor._log_summary` in `copy_file_list.py` | `RunLog`, `RunSummary` |
| File list and exclude list | `_load_file_list`, `_load_exclude_patterns` | `FileList`, `ExcludeList`, `TextDecoding` |
| EDL parsing and text encodings | `EDLParser` (`* SOURCE FILE:` lines, else `* FROM/TO CLIP NAME:` lines; generator names such as "Black Video" dropped) | `EDLParser`, `TextDecoding` |
| Matching names to files | `FileFinder` (glob, regex, case rules, names without an extension, excludes, size limit, first match only) | `NamePattern`, `FileIndex`, `FileFinder` |
| Look-alike matching | `FileFinder.find_lookalikes`, `cleanup.lookalike_key` | `LookAlike` |
| Image sequences | `ImageSequenceDetector`, `_expand_image_sequences` | `ImageSequence` |
| Copying, resume, same-name files, verify | `FileCopier`, `_existing_file_matches` | `FileCopier`, `CopyVerifier` |
| Free space check | `DiskSpaceChecker` | `DiskSpace` |
| Order of a run, validation, cancel | `FileProcessor.run`, `_validate_inputs`, signal handlers | `CopyRun` |
| Burn-in boxes | `src/burnin_ocr/regions.py` | `Box` |
| Name clean-up, timecodes | `cleanup.py`, `video.frame_to_timecode` | `NameCleanup`, `Timecode` |
| Reading a box over time | `tracker.py` | `BoxTracker` |
| Finding the boxes | `autodetect.py` | `FieldDetector` |
| Scan, merge, reports | `scanner.py` | `BurnInScanner`, `ScanReport` |
| Video frames, text recognition | `video.py`, `engine.py` (OpenCV, RapidOCR) | `VideoFrames` (AVFoundation), `VisionTextReader` (Vision) |
| Main window, settings, validation | `copy_file_list_gui.py` | `AppModel`, `MainWindow` and its sections |
| Box and review screens | `src/gui/burnin_dialog.py`, `review_dialog.py` | `BurnInBoxesWindow`, `ReviewNamesSheet` and their models |

## Milestones

Every milestone: tests first, then code, then `swift test` green, then a commit and a report.

**M0. Skeleton.** `.gitignore` change and the Python tests committed (decision 4), the package with its shared types and test helpers, the XcodeGen project, an app that opens an empty window.
*Done when:* `swift test` runs, `xcodebuild` builds the app, the app launches.

**M1. Inputs.** Text decoding, file list, exclude list, EDL parser.
*Tests:* blank lines and `#` comments in lists; a UTF-8 BOM; UTF-8, UTF-16 and legacy single-byte files; an Avid EDL (`* SOURCE FILE:`) and a Premiere Pro or Resolve EDL (`* FROM CLIP NAME:` and `* TO CLIP NAME:`); the first kind winning when both are present; the seven generator names dropped; names kept once and sorted; the error for an EDL with neither kind of line; the same sample EDLs run through the Python parser give the same names.

**M2. Search.** Glob and regex patterns, the folder index, the finder, look-alikes.
*Tests:* a table of patterns and file names whose expected answers are produced by Python's own matcher (including the prefix match); case-sensitive file lists; EDL and burn-in names matched without case, with and without an extension, and with a dot inside the name; the looser second try for names with spaces, `&` and brackets; a listed name with `[` `]`; unanchored regular expressions and a bad one reported; excludes, then the size limit; first match only across sources and inside one; destinations left out of the search; look-alike matches including `|`.

**M3. Copy.** Destination paths, same-named files from different sources, partial file then rename, resume and size check, dry run, verify, free space, cancel and clean-up, progress.
*Tests:* the ten scenarios of `tests/test_copy_resume.py`; the hidden `.name.partial` file and its rename; same size skipped and different size replaced; with Verify, same size but different contents replaced; duplicates from a second source skipped and counted; a destination short of space skipped while the next one is copied to; a failure in the first destination still failing the run; cancel in the middle of a file; an unreadable source.

**M4. Image sequences.**
*Tests:* the fifteen scenarios of `tests/test_image_sequences.py`, plus a sequence that crosses from `0999` to `1000` matched from either side.

**M5. A whole run.** `CopyRun` ties inputs, search, sequences and copy together and writes the logs.
*Tests:* end-to-end runs on a temporary folder tree for each input kind; log, missing and existing files match the Python formats; the same tree run through the Python tool gives the same copied files and the same missing list.
*Then:* first review pass of the engine.

**M6. Burn-in rules.** Boxes, clean-up, timecode, tracker, field detector, scanner and merge, reports, all with pretend frames and a fake text reader.
*Tests:* the scenarios of `tests/test_burnin_rules.py` (19), `test_burnin_tracker.py` (14) and `test_burnin_autodetect.py` (8).

**M7. Burn-in on real video.** Video frames through AVFoundation, the Vision text reader, a test helper that renders burn-in clips natively so the tests need no outside files.
*Tests:* the five real-reading scenarios of `tests/test_burnin_ocr.py`; then tuning until the Swift scan gives the same names as the Python scan (after look-alike folding) on the test video and the experiment clips; a speed measurement.
*Risk:* this is where the reading rules meet a different recogniser. If a clip cannot be matched without a new rule, I stop and describe the rule before adding it.

**M8. The app.** Main window with every option, validation messages, settings remembered between launches, running, progress, log and result lists, cancel.
*Tests:* validation and option mapping in the models; settings round trip. The window itself is checked by launching the app.
*Then:* screenshots to you.

**M9. Burn-in screens.** Boxes window (draw, move, resize, delete, twelve colours, auto-detect with the left-out message, live read per box, frame slider) and review sheet (tick, edit, add, remove), and the scan, review, copy flow.
*Tests:* the box geometry and review list scenarios of `tests/test_burnin_gui.py` at model level.

**M10. Finish.** App icon, `macos/README.md`, a section in the main README, universal release build, Rosetta smoke test, a final comparison with Python, second review pass. Reports the app's architectures and minimum macOS. DMG only if you ask.

## Checking against Python

- **Matching:** expected answers for the pattern table come from running Python's matcher on the same inputs.
- **Whole runs:** when the project's `venv` is present, tests run `copy_file_list.py` and the Swift engine on the same temporary tree and compare the copied files and the missing list. Without the `venv` those tests are skipped, not failed.
- **Burn-in:** the Python scan results for the test video and the experiment clips are recorded once and the Swift scan is compared with them.
- **App:** launched and checked screen by screen, with screenshots.

## Inputs most likely to cause trouble

Each of these gets a test in the milestone that owns the code.

1. **Accented and non-Latin file names.** macOS stores some characters in a different form from the one in an EDL or a typed list. Names must still match. (M2)
2. **A source or destination volume that disappears mid-run**, or one macOS asks permission for. The run reports the failure per file and carries on or stops cleanly; it never leaves a partial file under the final name. (M3)
3. **Very large files.** Progress moves during the file, Cancel works inside it, and verification time is shown as its own phase. (M3)
4. **A regular expression written for Python.** A pattern Apple's engine rejects is reported by name before the run starts, not during it. (M2, M5)
5. **A video macOS cannot open, or one with a changing frame rate.** A clear message for the first; frame counts and report times stay consistent for the second. (M7)

---

# Build notes

## Found while building: more places the app differs from Python on purpose

These came up after the plan was approved. Each follows the plan's rule of doing what the Python
tool means to do. Say if any should go back to the Python way.

- **A destination folder that cannot be made is skipped** and the other destinations are still
  copied to, with the run ending as "finished with problems". Python stops the whole run there.
- **A regular expression the app cannot read stops the run before it searches**, whether it is a
  name in the list or an exclude pattern. Python warns about a name and treats it as not found,
  and ignores a bad exclude pattern, which would copy files meant to be left out.
- **A locked source file is copied**, and the copy stays locked. Python fails on it and leaves a
  locked partial file behind.
- **Accented names match however they are stored** (one character, or letter plus accent). Python
  compares the stored characters, so a name typed one way misses a file stored the other way.
  Copies keep the source's name byte for byte.
- **Old text encodings**: a list or EDL that is not UTF-8 is read as Windows-1252 or Mac OS Roman,
  whichever fits its accented letters better. Short files with one or two accented letters can go
  either way; Windows-1252 is chosen when there is nothing to tell them apart.
- **"First match only" inside one folder**: where a folder holds several matches, Python takes the
  one the disk lists first and the app the first by name. Seen in a comparison run: for
  `A001_C002` Python copied the `.wav` and the app the `.mov`.
- **Free space**: when a destination is short, the available and required figures go in the log.
  Python prints them to the terminal only.
- **The log** names typed-in names as `File List: N names typed in`, writes the EDL "no source
  fields" error once and without the doubled `Error: Error:`, and corrects the double space in
  `===  Session:`.
- **A scan that only writes its names** (Scan Only) ends its log with `Burn-in scan completed.
  Names written to: ...`. Python prints that line to the terminal and leaves it out of the log.

## Found while building: reading real video (M7)

**No new reading rule was needed.** The plan said I would stop and describe any new rule before
adding one. The rules ported in M6 read the clips as they are.

**Compared with the Python tool.** The same 19 scans (the Python test video and the experiment
clips, with boxes given and with boxes found), scored against the names really in each clip,
after look-alike folding. "Left over" counts wrong spellings that stayed in the list as names of
their own; each shows up as a name with no file, not as a wrong copy.

| The 19 scans | True names found | Wrong spellings left over |
|---|---|---|
| Python tool 3.5 | 213 of 219 | 8 |
| Swift engine | 218 of 219 | 4 |

The two give the same list on 14 of the 19. On the other 5 the Swift engine finds at least as
many true names: the same name shown large in one box and small in another (5 of 5 against 4 of
5), and small text at 640 by 360 (12 pixel text: 4 of 4 against 3 of 4; 10 pixel text: 3 of 4
against 1 of 4). The clips were then re-encoded the way an edit exports them and scanned again:
H.264, HEVC and DNxHR each gave 218 of 219. ProRes Proxy gave 213 of 219: at 640 by 360 its
compression loses the 10 and 12 pixel text, and reads everything larger. This was run by hand
with scripts kept outside the repo. One committed test repeats it for the Python test video
whenever that video is present.

**Speed, on this Mac (Apple silicon), 1920 by 1080, one box, 2,400 frames, about 400 reads.**

| | Decoding alone | Whole scan | Python tool, whole scan |
|---|---|---|---|
| H.264 | 2,160 frames a second | 114 frames a second | 160 |
| ProRes Proxy | 6,300 | 172 | 230 |
| Avid DNxHR LB | 630 | 118 | not measured |

(The DNxHR scan was timed before its layout was settled; its decoding is the same speed in both.)

Decoding is as fast as Python's or faster. Each text read costs more: about 45 ms to find the
lines in a box and 25 ms to read a line, against about 33 ms a read in the Python tool, and
Apple's recogniser does not go faster when asked for a smaller area or for two reads at once.
So a scan of a video with many short shots is slower than the Python tool's, by about a quarter
in the measurement above (a read every six frames, far more often than a real reference video
changes shot), and "speed looks at least as good" in *What I checked first* was wrong about the reads. Text recognition also shares the Mac's graphics hardware: with a video call
running, the same scans took about twice as long.

**What macOS does that the engine has to allow for.**

- *Decoding and reading wait on the system*, and Swift's shared task threads must not: with every
  one of them waiting for a frame, none arrives. That work runs on a thread of its own.
- *The first text read takes a long time once.* The first time a program reads text on a Mac,
  macOS prepares the recogniser, which took 42 seconds here; after that it takes a fraction of a
  second. A run shows this as its own stage, "Getting text recognition ready", with the note
  "The first scan on this Mac takes about a minute to start".
- *About 64 text reads waiting at the same moment never finish.* Reads go one at a time, which
  costs no speed because the recogniser already works that way.
- *The first read can fail on a busy Mac* with an error from inside macOS, while the next
  attempt works in a tenth of a second. A read that fails is tried up to three times.
- *Avid DNxHD and DNxHR video and MXF files* are kept from a program until it asks macOS for the
  professional formats, and they need Apple's Pro Video Formats to be installed.
- *A video's frame count is not stored in the file.* It is worked out from the length and the
  frame rate, and a scan counts the frames it reads.

**How frames are taken.** Asking a decoder for red, green and blue costs several times the
decoding for the kinds a reference video usually comes in, so H.264, HEVC and ProRes frames are
taken as the decoder makes them (1920 by 1080: H.264 2,160 frames a second against 560, HEVC
2,870 against 580, ProRes 6,300 against 510). Brightness is measured from that layout, only for
the part of the frame a box covers, and a frame is turned into red, green and blue only when its
text is read. Other kinds are no faster that way (DNxHR: 630 either way) and are asked for in
red, green and blue. The same clips gave the same true names in either layout.

**Finding the boxes** takes its sample frames one at a time, not all at once, so a long 4K
video does not fill the memory.

**The tests draw their own clips**, with the names burned in, and encode them with the encoder
in software: the one built into the processor wrote slightly different files when several were
being written at once, which made tests fail now and then.

## How the milestones are run

M0 is built first and committed. M1, M2, M3, M4 and M6 do not depend on each other, so each is built by a separate helper in its own copy of the repo (a git worktree), against the contracts below, and merged back into `swiftui-macos-port` after review. M5 and M7 to M10 follow in order.

## Conventions for all engine code

- Package `CopyFileListKit`, one library target, tools version 6.4 with the template's settings, `platforms: [.macOS(.v14)]`. Apple frameworks only.
- Paths in public API are file `URL`s. Names and patterns are `String`s.
- Public types are `Sendable` value types unless they hold a cache.
- The package builds with approachable concurrency, where an `async` function runs on its caller's actor. Long-running `async` API is therefore marked `@concurrent`, so a call from the app never does its work on the main thread.
- Errors are enums conforming to `LocalizedError`. Where the Python tool has a message for the same failure, the `errorDescription` is the same text.
- Code that reports to the run log takes `log: any RunLogging`. Lines the Python tool writes to the log file only are sent with `console: false`.
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`), one file per area in `Tests/CopyFileListKitTests/`, and the helpers in `Tests/CopyFileListKitTests/Support/`.
- Tests that compare with the Python tool use `PythonReference` and are skipped when no interpreter is found. Set `COPYFILELIST_PYTHON` to the project's `venv/bin/python` when the `venv` folder is not beside the code (as in a worktree).
- Doc comments on public API. Comments say why, not what.
- Commit messages never mention Claude or Anthropic and carry no co-author lines.

## Contracts between the parts

Shared, built in M0:

```swift
public protocol RunLogging: Sendable {
    func log(_ message: String, console: Bool)   // console false: the log file only
    func debug(_ message: String)
    func logMissing(_ name: String)              // a line of LOG.missing.txt
    func logExisting(_ fileName: String)         // a line of LOG.existing.txt
}
public struct NoLog: RunLogging                  // discards everything

public enum LookAlike {
    /// Case and spaces dropped, O as 0, and I, L and | as 1.
    public static func key(_ name: String) -> String
}
```

M1, `Input/`:

```swift
public enum TextDecoding {
    public static func decode(_ data: Data) -> String      // BOM honoured and removed, then UTF-8, then a legacy guess; never fails
    public static func read(_ url: URL) throws -> String
}
public enum NameList {                                      // file lists, burn-in name lists and exclude lists
    public static func parse(_ text: String) -> [String]    // trimmed lines; blank lines and # lines dropped; order and repeats kept
    public static func load(_ url: URL) throws -> [String]
}
public enum EDLParser {
    public enum Format: String, Sendable { case avid = "Avid", premiere = "Premiere Pro" }
    public struct Result: Sendable, Equatable { public var format: Format; public var fieldLineCount: Int; public var names: [String] }
    public static func parse(_ text: String) throws -> Result
    public static func parse(fileAt url: URL, log: any RunLogging) throws -> Result   // also writes the Python log lines
}
```

M2, `Search/`:

```swift
public enum MatchMode: Sendable { case glob, regex, name }   // file list, file list with regular expressions, EDL and burn-in names
public struct SearchFilters: Sendable {
    public var excludePatterns: [String]
    public var excludeUsesRegex: Bool
    public var maxSizeMB: Int?                                // nil: no limit
}
public struct FileIndex: Sendable {
    public struct Entry: Sendable { public let url: URL; public let name: String; public let sourceIndex: Int }
    public init(sources: [URL], excluding: [URL] = [], log: any RunLogging = NoLog())   // one walk; `excluding` are the destinations
    public let sources: [URL]
    public let entries: [Entry]                               // in walk order: a folder's files alphabetically, then its subfolders
    public let directoriesSearched: Int
}
public struct FileFinder: Sendable {
    public struct Outcome: Sendable { public var files: [URL]; public var excluded: Int; public var tooLarge: Int }
    public init(index: FileIndex, mode: MatchMode, filters: SearchFilters, firstMatchOnly: Bool, log: any RunLogging = NoLog())
    public func find(_ pattern: String) -> Outcome
    public func findLookAlikes(_ name: String) -> Outcome
}
```

M3, `Copy/`:

```swift
public struct PlannedCopy: Sendable, Hashable { public var source: URL; public var destination: URL }
public struct CopyPlan: Sendable {
    public var all: [PlannedCopy]            // every file bound for this destination, after duplicates are dropped
    public var toCopy: [PlannedCopy]
    public var replaced: Int
    public var existing: Int
    public var duplicates: Int
}
public enum CopyPlanner {
    /// `subfolders` maps a source file to the folder inside the destination it goes in (image sequences).
    public static func plan(files: [URL], destination: URL, subfolders: [URL: String], verify: Bool, log: any RunLogging) -> CopyPlan
}
public struct CopyProgress: Sendable {
    public var filesDone: Int; public var filesTotal: Int
    public var bytesDone: Int64; public var bytesTotal: Int64
    public var currentFile: URL?; public var bytesPerSecond: Double
}
public struct CopyOutcome: Sendable {
    public var copied: [PlannedCopy]; public var bytesCopied: Int64
    public var failures: [(file: PlannedCopy, message: String)]
    public var cancelled: Bool
}
public struct FileCopier: Sendable {
    public init(dryRun: Bool, verify: Bool, log: any RunLogging = NoLog())
    public func copy(_ files: [PlannedCopy], progress: @escaping @Sendable (CopyProgress) -> Void) async -> CopyOutcome   // stops at task cancellation, leaving no partial file
}
public enum CopyVerifier {
    public static func hash(of file: URL) throws -> (hex: String, sampled: Bool)
    public static func filesMatch(_ first: URL, _ second: URL) throws -> Bool
}
public struct XXHash64 { public init(seed: UInt64 = 0); public mutating func update(_ bytes: UnsafeRawBufferPointer); public func digest() -> UInt64 }
public enum DiskSpace {
    public static func availableBytes(at folder: URL) throws -> Int64
    public static func required(for bytes: Int64) -> Int64   // with the 5% margin
}
```

M4, `Sequences/`:

```swift
public struct ImageSequence: Sendable, Equatable {
    public var name: String            // the subfolder it is copied into
    public var directory: URL
    public var frames: [URL]           // in frame order
    public var firstFrame: Int; public var lastFrame: Int
    public var missingFrames: Int
}
public final class ImageSequenceDetector { public init(log: any RunLogging = NoLog()); public func detect(_ file: URL) -> ImageSequence? }
public struct SequenceExpansion: Sendable {
    public var files: [URL]            // matched files with each sequence frame replaced by its whole sequence
    public var subfolders: [URL: String]
    public var sequenceCount: Int; public var frameCount: Int
}
public func expandImageSequences(_ files: [URL], detector: ImageSequenceDetector, isFiltered: (URL) -> Bool, log: any RunLogging) -> SequenceExpansion
```

M6, `BurnIn/`: `Box` (with `Box.maxCount = 12`, parsing, formatting, validation), `NameCleanup`, `Timecode`, `PixelRect`, `TextLine`, `FrameImage` (brightness of one frame, plus the decoded frame it came from when there is one), `TextReader` (the three calls of the Python `OCREngine`: find lines, read a line, find text), `FrameSource` (what a scan needs from a video: frame rate, frame count, size, every frame in order, evenly spread samples), `BoxTracker`, `FieldDetector`, `BurnInScanner`, `ScanResult` and `ScanReport`. M7 adds `VideoFrames` (a `FrameSource` over AVFoundation) and `VisionTextReader`.

## Progress

- [x] M0 Skeleton (2026-12-15): package, shared types, test helpers, XcodeGen project, app that opens a window. 6 tests.
- [x] M1 Inputs (2026-12-15): text decoding, name lists, EDL parser. 93 tests.
- [x] M2 Search (2026-12-15): file index, name patterns, filters, finder, look-alikes. 143 tests.
- [x] M3 Copy (2026-12-15): planner, copier, sampled verify, XXH64, free space. 129 tests.
- [x] M4 Image sequences (2026-12-15): detector and expansion. 68 tests.
- [x] M5 A whole run (2026-12-15): run log, checks before a run, summary, `CopyRun`, and the app's
  models driven by the real engine. Whole suite: 537 engine tests and 77 model tests.
- [x] M6 Burn-in rules (2026-12-15): boxes, name clean-up, timecode, tracker, field detection,
  scan and merge, reports, all on pretend frames with a pretend text reader. 173 tests.
- [x] M7 Burn-in on real video (2026-12-15): frames through AVFoundation, text through Vision,
  the scan of a real file, and burn-in as the source of names for a run (copy, scan only, dry
  run, cancel). Compared with the Python tool on 19 scans. Whole suite: 792 engine tests and 78 model tests.
- [x] M8 The app (2026-12-15): the main window on the real engine: both folder lists, the three
  ways to say what to find, the options, the log file, Copy, Dry Run and Scan Only, progress,
  the five result lists, cancel, the Run menu, and settings remembered between launches. Checked
  by drawing the window in each state, in light and dark mode, and with real runs inside the
  app: an EDL copy, and a burn-in copy and a Scan Only from the Python test video. Found that
  way and fixed: a folder to copy to that did not exist yet was marked "Not connected", and
  stayed so after the run had made it. The lists now tell a drive that is not plugged in from a
  folder that is missing ("Will be created" for a folder to copy to, "Not found" for one to
  search), and look again when a drive comes or goes, when the app comes to the front and when
  a run ends. Still to do, together with the burn-in screens: clicking through the window by
  hand. Whole suite: 792 engine tests and 83 model tests.
- [x] M9 Burn-in screens (2026-12-15): the boxes window (draw, move, resize, delete, Auto-Detect, live
  read per box, frame slider) and the review window (tick, correct, add, remove), and the scan, review,
  copy flow. Both windows can be resized. 801 engine tests and 145 model tests pass. Also tried in the
  running app, in light and dark: every box edit, correcting and adding names, Return and Escape while
  editing, a scan reviewed and copied on the Python test video, and the slider on a 25-minute HD clip.
  Debug builds can press, drag and type in their own windows (`-script`). Not tried: macOS 14 itself;
  its way of sizing the two windows was only forced on macOS 27.
- [x] M10 Finish (2026-12-15): app icon, `macos/README.md`, a section in the main README, and the release
  build: Apple silicon and Intel, macOS 14.0 or later, signed for this Mac only. 824 engine tests and 161
  model tests pass. Compared with the Python tool on 21 larger runs of up to 1,031 files: the same files,
  contents and missing names. The second review pass led to these fixes, each with a test:
  - Search: a source inside a destination is searched, a folder that cannot be read is reported and counted,
    and `._` files are never picked over the clip they belong to.
  - Copy: a copy that arrives incomplete is an error, and cancelling also stops a check or a comparison.
  - Log: lines that could not be written are kept and written when possible, and a run does not start if its
    log would overwrite a file it reads.
  - App: corrections in the review are kept for the next run of the same video, cancelling it asks first when
    something was changed, and Escape puts back the name being edited. A run with nothing to look for is not
    shown as a success. Typing no longer turns `--` and quotes into other characters. Folders on a slow drive
    do not hold up the window.
  - Video: one that is stored turned is read upright.

  Not tried: a real Intel Mac, and macOS 14 itself. Under Rosetta everything works but reading burn-ins,
  which macOS does not offer there; the app says so.
