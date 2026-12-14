# DropItHere

A lightweight, native macOS **Dropzone & Staging Shelf** utility built with Swift, SwiftUI, and AppKit. Drop files, images, videos, text snippets, or links onto a frosted-glass squircle without stealing focus—hold items across macOS Spaces, transform them in one click, and drag the outputs straight into Slack, Mail, Figma, or Finder.

---

## Features

### Frosted-Glass Squircle & Triggers
* **Menu Bar Icon:** Click to toggle the squircle shelf anchored directly below the menu bar icon, or **drag files/text/links directly onto the menu bar icon**.
* **Top-Edge / Notch Drag Activation:** Drag any file or text near the top edge of the screen to summon the shelf automatically.
* **Global Hotkey (`⌥ + Space` or `⌘ + ⇧ + D`):** Toggle the shelf from anywhere and paste (`⌘V`) clipboard contents straight onto it.
* **Non-Activating Floating Panel:** Built on `NSPanel` (`.nonactivatingPanel`, `.popUpMenu` level, `.canJoinAllSpaces`, `.fullScreenAuxiliary`) with `NSVisualEffectView` (`.hudWindow`) so it floats above full-screen apps and Spaces without stealing focus.
* **Smart Auto-Dismiss:** Closes when tapping outside the box or after 8 seconds of inactivity (unless pinned open or hovered).

### Stacked Shelf Interactions
* **Stacked Thumbnails:** Multiple items stack neatly with a count badge (`3`) and Quick Look thumbnails.
* **Drag Directly on the Stack:** Drags **all** staged files out together via AppKit `NSDraggingSession`.
* **Click Once on the Stack:** Opens a hover popover listing individual items so you can drag single files out, preview with **Quick Look (`Spacebar`)**, or remove items (`Delete`).

### Context-Aware `Actions  ▾` Menu
The dropdown button underneath the squircle adapts automatically to what's staged (matching exact file extensions when multiple items are dropped):

| Category | Actions |
| :--- | :--- |
| **Images** (`PNG`, `JPG`, `WebP`, `HEIC`, `TIFF`) | Compress with default format/quality, **Convert To** (`PNG`, `JPG`, `WebP`, `HEIC`, `TIFF`), **Resize** (`75%`, `50%`, `25%`), **Max Dimension PNGs** (`1920px`–`256px`), and **Export Multi-Size PNGs** (`128/256/512/1024px`). |
| **Videos** (`MP4`, `MOV`, `M4V`) | **Compress (Visually Lossless HEVC)**, **Compress (Compact Medium MP4)**, **Convert Resolution** (`4K`, `1080p`, `720p`, `540p`), **Convert Format** (`MP4`, `MOV`, `M4V`), and **Extract Audio (`M4A`)** via native `AVFoundation`. |
| **Text & Rich Text** (`RTF`, `HTML`, `TXT`, `MD`) | **Strip Formatting (Plain `.txt`)** (saves clean `.txt` on the shelf and copies plain text to clipboard) and **Copy Plain Text**. |
| **Web Links** (YouTube, Instagram, Pinterest, etc.) | **Download Video** (`Best MP4`, `1080p MP4`, `720p MP4`), **Download Audio Only (`M4A`)**, and **Open in Browser** using `yt-dlp` + native `AVFoundation` stream muxing. |
| **Universal** (Any / Mixed Files) | **Smart Zip** (creates a `.zip` archive via `ditto`) and **Pinned Folders** (one-click Copy or Move to user-configured folders). |

---

## Requirements
* **macOS 14.0 (Sonoma)** or later
* **Optional (`yt-dlp` for Link Video Downloads):** Built-in one-click **Install yt-dlp** button inside **DropItHere → Settings** (downloads the official standalone `yt-dlp_macos` binary—no Homebrew required).

---

## Installation (Pre-built App)

1. Download **`DropItHere-v1.0.dmg`** from the [Releases](../../releases) page.
2. Open the `.dmg` and drag **DropItHere.app** into **Applications**.
3. **First Launch (Unsigned / Ad-hoc Build):**
   If macOS Gatekeeper warns that the app is from an unidentified developer, either:
   * **Right-click** `DropItHere.app` → **Open** → **Open**, or
   * Run in Terminal:
     ```zsh
     xattr -cr /Applications/DropItHere.app
     ```

---

## Building from Source

1. Clone the repository:
   ```zsh
   git clone https://github.com/<your-username>/DropItHere.git
   cd DropItHere
   ```
2. Open `DropItHere.xcodeproj` in **Xcode 16+** and press **`⌘R`** to build and run, or build via CLI:
   ```zsh
   xcodebuild -project DropItHere.xcodeproj -scheme DropItHere -configuration Release build
   ```
3. Run unit tests:
   ```zsh
   xcodebuild -project DropItHere.xcodeproj -scheme DropItHere -configuration Debug test
   ```

---

## Project Structure

```text
DropItHere/
├── App/
│   ├── DropItHereApp.swift          # App entry point & Settings scene
│   └── AppDelegate.swift            # NSStatusItem drag/click overlay, hotkeys & monitors
├── Core/
│   ├── AppSettings.swift            # UserDefaults-backed preferences & pinned folders
│   ├── DragMonitor.swift            # Global drag & top-edge/notch detection
│   ├── HotKeyManager.swift          # Carbon RegisterEventHotKey global shortcut
│   ├── LaunchAtLoginHelper.swift    # SMAppService launch-at-login wrapper
│   ├── ShelfManager.swift           # Observable staging shelf & pasteboard ingestion
│   └── TempStorage.swift            # Managed temporary staging directory & cleanup
├── Actions/
│   ├── ActionProtocol.swift         # Shared DropAction protocol & error types
│   ├── ImageAction.swift            # ImageIO compression, conversion & multi-size PNGs
│   ├── VideoAction.swift            # AVFoundation HEVC compression, resize & audio extract
│   ├── TextAction.swift             # NSAttributedString rich-text stripping
│   ├── LinkDownloadAction.swift     # yt-dlp wrapper + native AVFoundation muxing
│   ├── ZipAction.swift              # Native archive creation via ditto
│   └── FolderAction.swift           # Pinned folder copy/move with collision handling
├── UI/
│   ├── ShelfPanelController.swift   # Non-activating NSPanel, drop container & auto-hide
│   ├── ShelfPanelView.swift         # Frosted-glass squircle, Actions NSMenu & status pill
│   ├── StackedFilesView.swift       # Stacked thumbnails, single-click & multi-drag bridge
│   ├── SingleFilesHoverView.swift   # Popover list for dragging/previewing single files
│   ├── QuickLookCoordinator.swift   # Native Spacebar Quick Look preview panel
│   └── SettingsView.swift           # Preferences, pinned folders & yt-dlp installer
└── Resources/
    ├── Info.plist
    └── Assets.xcassets/             # Custom macOS AppIcon
```
