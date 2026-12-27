<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

<h1 align="center">Kare</h1>

<p align="center">Screenshots for Mac, on your clipboard the moment you let go.</p>

<p align="center"><a href="README.tr.md">Türkçe</a></p>

![Drawing on a selection](docs/draw.png)

| Shortcut | |
|---|---|
| ⇧⌘4 | Select an area and copy it |
| ⇧⌘3 | Copy the whole screen |
| ⇧⌘2 | Select, draw on it, copy |
| ⇧⌘1 | History |
| ⇧⌘6 | Select text on the screen |

## Capture and draw

Drag to select, click to take a window, press ↩ for the whole screen. The screen is frozen while you choose, so open menus stay in the shot. Arrows, boxes, ellipses, pen, highlighter, text, numbered steps and redaction are one key away; hover a button to see it.

## Select text on the screen

![Selecting text on a frozen screen](docs/text.png)

The screen dims and the text stays lit. Drag over text to select it like in a document, or drag from an empty spot to take a region. Tables keep their columns. Recognition runs on your Mac with Apple Vision; it can still misread a letter now and then.

## History

![History with several items selected](docs/history.png)

Everything you capture or copy is kept and searchable, including the text inside images. Click to copy, drag into any app, or hold ⌘ to pick several and drag them together. After the first drag the panel stays open until you close it.

Images are plain PNG files in `~/Pictures/Kare`. Items are removed after 90 days unless pinned; you can change that.

## Your shortcuts

![Shortcut editor drawn as a keyboard](docs/shortcuts.png)

Change any of them in Settings. If you pick one that macOS already uses, Kare takes it over while it runs and gives it back when it quits, without touching your system settings. This relies on undocumented system functions, so a future macOS could change it.

## Privacy

Images, text and history stay on your Mac. Kare connects only to GitHub, once a day, to look for a new version; you can turn that off in Settings. Copies that password managers mark as concealed are not saved, and you can pause clipboard history from the menu.

## Install

macOS 14 or later, Apple silicon or Intel:

```sh
curl -fsSL https://raw.githubusercontent.com/alpermercan/kare/main/install.sh | bash
```

macOS asks for Screen Recording permission on first launch. When a new version is out, the menu bar menu offers to install it.

The app is signed but not yet notarized by Apple. The command above checks the signature itself. If you download the zip with a browser instead, macOS blocks the first launch until you allow it in System Settings > Privacy & Security.

## Develop

You need Xcode; there are no other dependencies.

```sh
git clone https://github.com/alpermercan/kare.git
cd kare
./build.sh --install
```

Without an Apple Development certificate the build is signed ad hoc and macOS asks for permission again after every rebuild.

```sh
swift build
APP_TEST_HOME=/tmp/app-test .build/debug/App --selftest
```

The self-test captures the real screen into that folder, invisibly, and uses its own clipboard. The terminal needs Screen Recording permission.

The app's name lives in `app.env`. Change it, run `./build.sh --install`, and permissions, settings and history carry over. `./release.sh "notes"` publishes the version in `app.env`. If you publish a fork, also change `REPOSITORY` and `TEAM_ID` there, the values at the top of `install.sh`, and the bundle identifier in `Resources/Info.plist` and `AppInfo.swift`.

Inspired by Lightshot, [Tendedero](https://github.com/alejandrobujan/tendedero) and [ClipBoardLine](https://github.com/orkunisitmak/clipboardline).

[MIT](LICENSE) © Alper Mercan
