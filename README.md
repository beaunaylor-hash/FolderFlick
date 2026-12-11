# FolderFlick

Hold a file in Finder, slide onto one of four folders arranged around it, and release to move it there.

FolderFlick is a macOS menu-bar app for filing one document, image, or other regular file at a time. Your recent destinations, pinned folders, and move history stay on your Mac.

![Four folder targets around the held file](docs/folder-circle.png)

## Download for Mac

[Download FolderFlick for macOS (ZIP)](https://github.com/beaunaylor-hash/FolderFlick/releases/latest/download/FolderFlick.zip)

The download runs on Apple silicon and Intel Macs with macOS 13 or later.

1. Unzip the download, move **FolderFlick.app** to Applications, and open it. This community build is ad-hoc signed and has not been notarized by Apple. If macOS blocks the first launch, follow [Apple’s instructions for opening an app you trust](https://support.apple.com/en-us/102445).
2. Choose **Enable Finder Gesture** and allow FolderFlick under **System Settings → Privacy & Security → Accessibility**. Some Finder views also ask for permission to read the selected file through Finder automation.
3. Press a file in Finder and hold still for about half a second. Slide to a highlighted destination and release. The four targets sit above, to the right, below, and to the left of the file.
4. To undo the last move, click the folder icon in the menu bar and choose **Undo Move**. Undo is also available after quitting and reopening the app.

Release in place or between the targets to cancel. Moving the pointer immediately gives Finder its usual drag. **Move a File…** in the menu bar opens a file picker and works independently of the Finder gesture.

## How suggestions work

FolderFlick offers four targets for writable folders on the file's volume. The top target is the best match. Photos start with Pictures, audio with Music, video with Movies, and documents with Documents. FolderFlick samples filenames in Documents, Music, Movies, Pictures, folders you have visited or pinned, and recent move destinations. It also checks their immediate subfolders. For example, if Studio A already holds Atlas mixes and Live B holds Beacon mixes, those two projects get different suggestions even when both files are WAVs. Matching names in previous moves also count. The sample runs in the background and stays in memory. Names such as “Invoice” or “Receipt” can surface a matching folder you have used, pinned, or visited. Standard home folders fill empty spots on a fresh install. When fewer than four eligible destinations exist, an empty slot opens a folder picker. The menu shows each folder's path so you can tell identical names apart.

The first version moves individual regular files within one volume. A name collision leaves both files in place. Undo checks that the moved file still has the same identity and that its original name is available.

## Development

With Xcode or the Apple Command Line Tools installed, build and open a local copy:

```sh
bash build.sh "$HOME/Applications"
open "$HOME/Applications/FolderFlick.app"
```

The native app uses Swift, AppKit, and SwiftUI. The build uses the locally installed Apple toolchain and creates an ad-hoc-signed app for the Mac's processor. To sign successive local builds with the same development certificate, set `FOLDERFLICK_SIGN_IDENTITY` to its identity before building. Use `FOLDERFLICK_UNIVERSAL=1 bash build.sh` to create the universal release ZIP at `.build/FolderFlick.zip`.

Run `bash test.sh` in a macOS desktop session to check ranking, file operations, Undo, and the destination palette.

To exercise the hold gesture in a real Finder window, quit FolderFlick, then run `bash test.sh --finder` from a terminal with Accessibility access. The test opens a temporary file in Finder, sends mouse events to that file, moves it and undoes the move. Leave the pointer still during this check.

Released under the [MIT license](LICENSE).
