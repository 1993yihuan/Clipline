> Forked from [alejandrobujan/tendedero](https://github.com/alejandrobujan/tendedero)

<div align="center">

<br>

# 🧺 Clipline

### **Capture it. Copy it. Drop it. Hang it all out to dry.**

*A cozy little clothesline tucked just above your macOS screen — so screenshots, notes, links, and files stay within arm's reach without turning your Desktop into a parking lot.*

<br>

**macOS 14+ Universal (`Apple Silicon` & `Intel`)** · **Free & Open Source** · **100% On-Device Privacy**

<br>

[**⬇️ Download Latest**](https://github.com/1993yihuan/Clipline/releases/latest) &nbsp;·&nbsp; [**✨ See What It Does**](#features) &nbsp;·&nbsp; [**🕹️ Gestures & Shortcuts**](#gestures) &nbsp;·&nbsp; [**🚀 Install**](#install)

<br>

**English** &nbsp;·&nbsp; [简体中文](docs/i18n/README.zh-Hans.md)

</div>

<br>

<!-- 🖼️ IMAGE PLACEHOLDER 1/4: Hero Banner
Replace this placeholder block with your artwork once ready (recommended: 1600×900, Light + Dark):
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="Clipline gliding down below the macOS menu bar with screenshots, a note card, and a file card hanging from a thin line.">
</picture>
-->

> **🖼️ [ Reserved Visual Slot 1 · Hero Banner ]**
> *Placeholder for the main cover artwork (`docs/images/hero-light.png` & `docs/images/hero-dark.png`, recommended `1600×900`): Clipline peeking beneath the macOS menu bar with screenshots, a styled note, and a file card.*

<br>

---

## ✨ Why You'll Love It

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🌤️ Out of Sight, Right Above You</h3>
      <p>Your screenshots, copied snippets, and temporary files hang invisibly above the top edge of your screen. Glide your pointer up to the menu bar — or tap a shortcut — and the line slides smoothly down. Move away and it vanishes.</p>
    </td>
    <td width="50%" valign="top">
      <h3>⚡ Zero-Delay Click to Copy</h3>
      <p>Click any card and it's on your clipboard <strong>instantly</strong> — even while the line is still sliding down or swaying in a gentle breeze. Large images and rich notes prepare quietly in the background so your workflow never stutters.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>📎 Not Just Screenshots</h3>
      <p>Hang screenshots, screen recordings, copied text, links, images, PDFs, archives, or whole folders. Drag anything straight to the top edge of your screen to clip it up — even when the line is empty.</p>
    </td>
    <td width="50%" valign="top">
      <h3>🔒 Private by Default</h3>
      <p>No account, no cloud sync, no analytics. OCR search, thumbnails, and notes all run locally on your Mac. Nothing you capture or copy ever leaves your machine.</p>
    </td>
  </tr>
</table>

<br>

---

## 🎐 Out of Sight. Within Reach.

Rest your pointer near the middle of the menu bar and Clipline glides down onto that display. Move away and it tucks right back up.

```text
  ╭────────────────────────────────────────────────────────────────────╮
  │     File   Edit   View        [ Rest pointer here ]        10:24  │
  ╰────────────────────────────────────────────────────────────────────╯
           │                        │                        │
     ╭─────┴─────╮            ╭─────┴─────╮            ╭─────┴─────╮
     │ 📌 Pinned │     🪢     │ 🖼️ Shot   │            │ 📝 Note   │
     │  Receipt  │            │  2s ago   │            │  # Ideas  │
     ╰───────────╯            ╰───────────╯            ╰───────────╯
       Pinned zone               Loose zone — click to copy, drag out
```

- **Tactile little details**: Cards gently tilt in 3D toward your pointer and sway in a light breeze (you can toggle this anytime in **Settings → Behavior**, and it automatically pauses when macOS **Reduce Motion** is on).
- **Crisp hover feedback**: Your pointer turns into a pointing hand over cards and lights up corner buttons with a subtle accent ring — even when Clipline is sitting quietly in the background.
- **Snappy cleanup**: Toss a card away and it drops off the line with a quick fall animation while the remaining cards slide right over to close the gap.

<!-- 🖼️ IMAGE PLACEHOLDER 2/4: Live Demo GIF
Replace this placeholder block with your animation once ready (recommended: 1280×720, Light + Dark):
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/demo-dark.gif">
  <img src="docs/images/demo-light.gif" alt="Pointer rests at the top edge, Clipline glides down with swaying cards, a single click copies immediately, and the line hides when the pointer leaves.">
</picture>
-->

> **🖼️ [ Reserved Visual Slot 2 · Live Interaction Demo (GIF) ]**
> *Placeholder for the motion walkthrough (`docs/images/demo-light.gif` & `docs/images/demo-dark.gif`, recommended `1280×720`): hover reveal → 3D tilt & breeze → instant click-to-copy → drop-off reflow.*

<br>

---

<a id="features"></a>

## 🧺 What's Hanging on the Line?

### 📸 Screenshots & Screen Recordings — Without Desktop Clutter
Let Clipline catch your screenshots<sup>1</sup> and they skip the Desktop completely. No floating corner thumbnail. No five-second wait. Every capture hangs the instant you snap it, and only the ones you drag out stay on disk.
- Screen recordings hang with a play button — **press and hold** one to trim it right away.
- Want every screenshot copied automatically the moment it hangs? Flip on **Copy each screenshot** in Settings.
- Want to watch extra folders (like Downloads or an export folder)? Add them under **Also watch folders**.

### 📝 Copied Text, Links, Images & Optional Passwords
Turn on exactly what you want in **Settings → Sources** (one toggle per type):
- **Text** hangs as a tidy glass-framed note: the first line becomes the title, Markdown renders cleanly, code keeps its indentation, and messy web HTML/RTF gets scrubbed into clean light paper in the background.
- **Links** hang with their site and path — double-click to pop them straight into your browser.
- **Images** copied from Preview, browsers, or <kbd>⌃</kbd>-screenshots hang right alongside regular captures.
- **Passwords (optional, Off by default)** — if you turn on the timer in Sources, passwords from password managers hang masked and disappear automatically after a short moment. Otherwise, password fields and Universal Clipboard items from other devices are never kept.

### 📁 Any File or Folder — Drag Up to Hang
Grab a PDF, ZIP, source file, image, URL, selected text, or an entire folder from Finder or any app and drag it to the top edge of your screen:
- The line slides out automatically to catch it — **even when empty**.
- Drop on the right for quick temporary staging, or drop on the **left pinned zone** (or hold <kbd>⌥</kbd>) to pin it right away.
- Dropping the same file twice won't clutter your line with duplicates.
- Taking a dropped file off the loose zone leaves your original file untouched in Finder — never trashed.
- Prefer right-clicking? Use **Finder → Services → Hang on Clipline** on any file or folder.

<br>

---

<a id="gestures"></a>

## 🕹️ Gestures That Just Click

<!-- 🖼️ IMAGE PLACEHOLDER 3/4: Bento Feature Grid / Gesture Showcase
Replace this placeholder block with your visual grid once ready (recommended: 1600×1000, Light + Dark):
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/bento-dark.png">
  <img src="docs/images/bento-light.png" alt="Visual overview of Clipline gestures: instant click-to-copy, pin button, drag-to-hang, floating Hold card, and OCR search.">
</picture>
-->

> **🖼️ [ Reserved Visual Slot 3 · Gestures & Features Bento ]**
> *Placeholder for the feature showcase collage (`docs/images/bento-light.png` & `docs/images/bento-dark.png`, recommended `1600×1000`): click to copy, one-click pin, drag to share/hang, floating Hold card, and instant OCR search.*

### Everyday Moves

| Action | What Happens |
|:--|:--|
| **Click** | Copy immediately — zero delay, even mid-animation. Notes preserve their styling. |
| **Double-click** | Open in Preview or default app. Links open in your browser. |
| **Press & hold** | Open images in **Markup**, trim screen recordings, or edit notes. |
| **Force click** or <kbd>Space</kbd> | Pop open **Quick Look** for a closer peek. |
| **Top-right pin button** | One-click **Pin / Unpin**. Pinned cards move left of the knot, stay protected from overflow, and hide their delete button so you can't lose them by accident. |
| **Top-left `×` button** or <kbd>⌫</kbd> | Drop it off the line (other cards immediately close the gap). |
| **Drag left / right on the line** | Smoothly pan across cards when the line overflows — works on both cards **and** the gaps between them (or use trackpad swipe / scroll wheel). |
| **Drag down into an app** | Hand off a copy — the card stays right on the line. |
| **Drag down into a folder** | Keep it there — the card leaves the line. |
| **Drag to the Trash** | Let it go. |
| <kbd>⌘</kbd> <kbd>Z</kbd> *(pointer on line)* | Undo your last discard, pin/unpin, or save to Desktop — including multi-selections! |

<details>
<summary><b>⚡ Power moves: Multi-select, Floating Hold, Hover Zoom & Right-click menu</b></summary>

<br>

| Action | What Happens |
|:--|:--|
| <kbd>⇧</kbd> **+ Click** | Select multiple cards at once. <kbd>⌘</kbd> <kbd>C</kbd>, <kbd>⌫</kbd>, right-click menu, and dragging act on the whole batch. Press <kbd>Esc</kbd> or click anywhere to clear. |
| **Right-click → Hold** | Lift a card off the line and float it in front of your windows while you work. Held notes have selectable text! |
| **Right-click → Share** | Send via AirDrop, Messages, Mail, and more — card stays on the line. |
| **Right-click → Copy Path / Show in Finder** | Handy shortcuts for files and screenshots. |
| **Right-click → Take down left / right** | Sweep away a whole side of the line in one click. |
| **Hover over a card** *(with Zoom on hover)* | See a crisp, larger preview right in the center of your screen. |

</details>

<br>

---

## 🔍 Search Everything & Fly by Keyboard

Can't remember where that receipt, error screenshot, or snippet went?

Press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>F</kbd> and start typing. Clipline filters the line live across:
- **Text inside screenshots** (read locally via on-device OCR the moment they hang)
- **Notes & links** (titles, body text, domains, and paths)
- **Files & folders** (file names, extensions, and types)

Hit <kbd>↩</kbd> to copy the newest match right away.

### ⌨️ Global Shortcuts — Zero Accessibility Permissions Needed

Customize all **3 shortcut slots** in **Settings → Shortcut**. Pick a classic key combo, or assign a super-fast **double-tap <kbd>⌥</kbd> <kbd>⌥</kbd>** or **double-tap <kbd>⌘</kbd> <kbd>⌘</kbd>**!

| Shortcut | Action |
|:--|:--|
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>T</kbd> *(default)* | Show or hide the line from any app |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>F</kbd> *(default)* | Lower the line and jump straight into Search |
| *(Optional 3rd slot)* | Take everything down in one press |
| <kbd>←</kbd> <kbd>→</kbd> *(after shortcut)* | Glide across cards (pinned items included), <kbd>↩</kbd> copies the highlighted one |
| <kbd>⌘</kbd> <kbd>1</kbd> – <kbd>9</kbd> *(after shortcut)* | Copy any of the 9 newest items (`1` = newest). Hold <kbd>⌘</kbd> to peek the numbers |

<br>

---

## 🎨 Make It Yours

- **Left-click** the menu bar icon to open the native **Settings** window (**General**, **Sources**, **Behavior**, **Shortcut**, **About**).
- **Right-click** (or <kbd>⌃</kbd>-click) the menu bar icon for the quick menu.
- Tune **card size** (Small / Medium / Large), **trigger area & delay** (even dodge the MacBook notch or switch to shortcut-only), **how many items / how long they stay**, **hover zoom**, **sounds**, and **3D tilt & breeze**.
- **Built-in updates**: Checks GitHub Releases every 24 hours (can be turned off anytime in **Settings → About**), verifies SHA-256 checksums before staging, and automatically rolls back if a new version fails launch verification.

<!-- 🖼️ IMAGE PLACEHOLDER 4/4: Settings & Shortcuts Preview
Replace this placeholder block with your screenshot once ready (recommended: 1400×900, Light + Dark):
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
  <img src="docs/images/settings-light.png" alt="Clipline native Settings window showing General, Sources, Behavior, Shortcut with double-tap Option/Command, and About pages.">
</picture>
-->

> **🖼️ [ Reserved Visual Slot 4 · Settings & Shortcuts Preview ]**
> *Placeholder for the Settings window showcase (`docs/images/settings-light.png` & `docs/images/settings-dark.png`, recommended `1400×900`): clean 5-tab native Settings UI & 3-slot shortcut configuration.*

<br>

---

<a id="install"></a>

## 🚀 Install in 30 Seconds

1. Grab the latest `Clipline-<VERSION>.dmg` from [**GitHub Releases**](https://github.com/1993yihuan/Clipline/releases/latest).
2. Open the disk image and drag `Clipline.app` into your **Applications** folder *(if you launch it elsewhere first, Clipline will also politely offer to move itself into `/Applications` for you)*.
3. Open it, rest your pointer at the top of your screen, and snap a screenshot!

> [!NOTE]
> **First-launch macOS Gatekeeper tip**
> Prebuilt releases from this fork are currently **ad-hoc signed** (not notarized with an Apple Developer ID). If macOS asks on first launch, head to **System Settings → Privacy & Security** and click **Open Anyway**. Because ad-hoc builds don't carry a fixed Team ID, macOS may occasionally re-confirm folder permissions after an update.

> [!TIP]
> **Privacy & network transparency**
> Clipline runs **100% locally** — zero accounts, zero analytics, zero uploads. The only optional network request is a read-only check against GitHub Releases for in-app updates, which you can disable anytime in **Settings → About**.

<br>

---

## 📋 Quick Specs

| | |
|:--|:--|
| **Compatibility** | macOS 14 Sonoma or later · Universal binary (`arm64` + `x86_64`) |
| **Languages** | Full coverage in English & Simplified Chinese (+ 13 community localizations) |
| **Built With** | Native Swift, AppKit & SwiftUI |
| **Network** | Optional GitHub Releases update check only (zero user content uploaded) |
| **License** | MIT for the code (see [LICENSE](LICENSE)) |

<br>

<details>
<summary><b>🛠️ For Developers: Build from source & project layout</b></summary>

<br>

```sh
git clone https://github.com/1993yihuan/Clipline.git
cd Clipline
scripts/build-app.sh
open build/Clipline.app
```

- Requires the Swift toolchain (Xcode is optional).
- `scripts/make-dmg.sh` builds the universal `Clipline-<VERSION>.dmg`.
- `swift scripts/check-strings.swift` verifies localization keys across `Sources/Tendedero/Resources/*.lproj`.
- Want to contribute? Check [CONTRIBUTING.md](CONTRIBUTING.md) first.

</details>

<br>

---

<sub>
<sup>1</sup> On first launch, Clipline offers to handle your screenshots. If you accept, it turns off the floating thumbnail and routes new captures to its screenshot folder (or any folder you choose in <b>Settings → Sources</b>). Your original macOS screenshot settings are saved and restored automatically if you turn it off or quit.
</sub>

<br>

<div align="center">

<!-- 🖼️ OPTIONAL FOOTER ICON PLACEHOLDER
<img src="docs/images/icon.png" width="56" height="56" alt="Clipline app icon">
-->

<sub>Code licensed under <a href="LICENSE">MIT</a>. Original Tendedero name and icon are not included in the MIT license.</sub>
<br>
<sub>Originally created by <a href="https://alejandrobujan.com">Alejandro Buján</a> · Forked and actively evolved at <a href="https://github.com/1993yihuan/Clipline">1993yihuan/Clipline</a>.</sub>

</div>
