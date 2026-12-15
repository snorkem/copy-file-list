# Copy File List for macOS

A Mac app that does the job of the Python tool in this repository: it finds the files named in a list, an EDL or the burn-in of a reference video, and copies them from one set of folders to another. It is written in Swift and needs no Python and no other installs.

**Version:** 1.0.0

**Requires:** macOS 14 Sonoma or later, on Apple silicon or Intel. So far it has been tried on macOS 27 on Apple silicon only.

## Using it

1. **Search in:** add the folders or drives to look in, with **+** or by dragging them from the Finder. Their subfolders are searched too.
2. **Copy to:** add one or more folders to copy into. Each gets a full set of the files.
3. **Find:** choose where the names come from.
   - **File List:** a text file with one name or pattern on each line, or names typed in with **Type Names…**. `*` and `?` work as wildcards.
   - **EDL:** the clip names in the EDL.
   - **Video Burn-in:** the file names burned into a video. See [below](#names-burned-into-a-video).
4. Press **Dry Run** to see what would be copied, then **Copy**.

The tabs at the bottom list what was copied, what was not found, what was skipped and what failed. **Copy Names** puts the names that were not found on the clipboard.

### Options

| Option | What it does |
|---|---|
| First match only | Stops at the first file found for each name. |
| Copy image sequences | When a file found is one frame of a sequence, copies every frame into a subfolder. |
| Verify copies | Checks each copy against its source by size and hash. Files up to 1 GB are hashed whole. Larger ones are hashed at the start, middle and end, so a 50 GB file takes no longer than a small one. |
| Regular expressions | Reads the file list and the exclude patterns as regular expressions. They follow [Apple's rules](https://developer.apple.com/documentation/foundation/nsregularexpression), which differ from Python's in places. |
| Skip files over | Leaves out files larger than this many megabytes. |
| Exclude | Patterns for files to leave out, from a text file or typed in. |
| Debug log | Writes a detailed log beside the normal one. |

### Log files

They are written beside the log file you choose, with these endings:

| Ending | Contents |
|---|---|
| (none) | What the run did |
| `.missing.txt` | Names that were not found |
| `.existing.txt` | Files that were already at the destination |
| `.debug.txt` | The debug log |
| `.burnin.txt` | Names read from a video |
| `.burnin.csv` | When, where and how clearly each name was read |
| `.burnin.reviewed.txt` | The names kept in the review |

A dry run writes only the burn-in files, and the debug log when that option is on.

## Names burned into a video

Choose **Video Burn-in** and a video, then press **Copy**. The app reads the names, shows them for you to check, and searches for the ones you keep.

- **Set Boxes…** marks where the names are. Drag on the picture to draw up to 12 boxes, and leave room for longer names. The list shows what each box reads on the frame in view. With no boxes set, the app finds them itself; **Auto-Detect** does that in the window, so you can check them first.
- **Reviewing the names:** only ticked names are searched for. Double-click a name to correct it. Readings that differ only by case, spaces or look-alike characters (0 and O, 1 and I) are merged into the one seen most, and listed unticked in case one is really a different file. While the app stays open it remembers your changes for the last video reviewed, so a dry run and the copy after it need the names corrected only once.
- **Scan Only** reads the names and writes the burn-in files without searching or copying.

**The first scan on a Mac waits about a minute** while macOS gets its text recognition ready. Later scans start at once.

**Which videos can be read:** those macOS can play, such as MOV and MP4 files with H.264, HEVC or ProRes video. For Avid DNxHD and DNxHR video and for MXF files, also install Apple's [Pro Video Formats](https://support.apple.com/en-us/106396).

**Not with Rosetta:** on an Apple silicon Mac, text recognition does not work while the app runs with Rosetta. Everything else does. If the app says so, select it in the Finder, choose **File > Get Info** and turn off **Open using Rosetta**.

## Differences from the Python tool

The app follows the Python tool, and differs on purpose where that tool missed files:

- **Names with dots:** an EDL or burn-in name such as `A001.C002` also finds `A001.C002.mov`.
- **Names with square brackets:** a listed `clip[1].mov` finds the file `clip[1].mov`.
- **Image sequences** that run from frame `0999` into `1000` are gathered the same way whichever frame was matched: frames with the same number of digits belong together.
- **Text files:** accented characters anywhere in an EDL are read correctly, and so is a file list saved as "UTF-8 with BOM".
- **A destination inside a source folder** is not searched, so earlier copies are not found again.
- **Folders that cannot be read** are named in the log, and the run ends as "Finished with problems".
- **The `.missing.txt` file** can be used as the file list of the next run. Its headings are not taken for names.

There is no command-line version of the app. For scripts, use `copy_file_list.py`.

## Building it

It was made with Xcode 27. Open `macos/CopyFileList.xcodeproj` and run it, or build the finished app for both kinds of Mac from the repository's top folder:

```bash
xcodebuild -project macos/CopyFileList.xcodeproj -scheme CopyFileList -configuration Release -destination 'generic/platform=macOS' -derivedDataPath macos/DerivedData build
```

The app is then at `macos/DerivedData/Build/Products/Release/Copy File List.app`.

It is signed for the Mac it was built on only. On another Mac, macOS blocks it the first time: open it once, then go to **System Settings > Privacy & Security** and choose **Open Anyway**.

### What is where

| Folder | Contents |
|---|---|
| `App/` | The windows |
| `CopyFileListKit/Sources/CopyFileListKit/` | The engine: searching, copying, EDLs, logs, reading burn-ins |
| `CopyFileListKit/Sources/AppModels/` | What the windows show and do, without the windows themselves |
| `CopyFileListKit/Tests/` | The tests of both |
| `tools/make-icon.swift` | Draws the app's icon |

`project.yml` describes the Xcode project. After changing it, or adding or removing a file in `App/`, make the project again with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate --spec macos/project.yml
```

### Tests

```bash
swift test --package-path macos/CopyFileListKit
```

Some tests run `copy_file_list.py` on the same files and compare the results. They use the `venv` folder at the top of the repository, and are skipped without it.
