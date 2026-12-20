# Device Studio

Device Studio is a desktop app for inspecting and comparing local files, editing shell scripts and browsing devices you manage. It runs on Windows and macOS.

## Download for Windows

**Choose one file, save it and double-click it.** The app includes its own .NET runtime. No installer, Git or SDK is needed.

| Your PC | Download |
| --- | --- |
| Intel or AMD (most PCs) | [**Windows x64 (.exe)**](https://github.com/ltomo2/device-studio/releases/download/windows-v1.0.0/DeviceStudio-Windows-x64.exe) |
| Arm-based PC or Windows 11 in Parallels on Apple silicon | [**Windows ARM64 (.exe)**](https://github.com/ltomo2/device-studio/releases/download/windows-v1.0.0/DeviceStudio-Windows-arm64.exe) |

Not sure which one? In **Settings → System → About**, check **System type** for x64 or ARM64.

These builds are unsigned. [SHA-256 checksums](https://github.com/ltomo2/device-studio/releases/download/windows-v1.0.0/SHA256SUMS.txt) · [Release notes](https://github.com/ltomo2/device-studio/releases/tag/windows-v1.0.0) · [macOS setup](#macos-setup)

## What it does

- Inspects text and binary files, verifies checksums and saves byte edits to a new copy. The Mac version also includes JSON and binary property-list tools.
- Compares files and produces byte-level reports.
- Reviews and edits shell scripts locally.
- Browses folders on a device through an existing TCP shell session.
- Downloads device files and folders with a short-lived, tokenised HTTP receiver and the device's `curl`.
- Transfers a selected `.sh` file to `/tmp` and runs it with `/bin/bash` after you confirm execution.
- Shows terminal output and transfer progress.

## Privacy and publication scope

Windows executables are distributed as GitHub Release assets, not in the source tree. Saved profiles, command history and device files are not part of the downloads.

The released source has no pre-filled device or Mac address. Enter an address only at runtime for a device you own or administer.

## macOS setup

- macOS 14 or later
- Xcode Command Line Tools
- Python 3 at `/usr/bin/python3` for short-lived local HTTP transfer helpers
- `curl` on the device for HTTP transfers
- `tar` and a POSIX-compatible shell on the device for downloads

### Build and install on macOS

1. Install the Xcode Command Line Tools once, if they are not already installed:

       xcode-select --install

2. Clone this repository and install Device Studio for the current macOS user:

       git clone https://github.com/ltomo2/device-studio.git
       cd device-studio
       zsh Scripts/install-local.sh

The installer builds the app, verifies its ad-hoc signature, installs it to `~/Applications/Device Studio.app`, and opens it. If an older copy is present, it is preserved as a timestamped backup rather than deleted.

To install somewhere else or to build without opening the app:

       DEVICE_STUDIO_INSTALL_DIR="$HOME/Applications" DEVICE_STUDIO_NO_OPEN=1 zsh Scripts/install-local.sh

### Build only

    ./Scripts/build-macos.sh
    open "build/Device Studio.app"

The build creates a locally ad-hoc signed bundle in `build/`; no Apple Developer account is required.

## Build Windows from source (optional)

Skip this section if you downloaded an EXE. For development, install the .NET 10 SDK and use PowerShell:

    git clone https://github.com/ltomo2/device-studio.git
    cd device-studio\Windows\DeviceStudio.Windows
    dotnet run

To package a standalone executable, use the following command. Replace `win-x64` with `win-arm64` for ARM.

    dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true

## Device transfer model

### Download from a device

Device Studio opens a one-shot HTTP receiver on your computer. It generates a command that packages selected device files with `tar` and streams the archive to your computer with a tokenised HTTP `PUT` request using `curl`. Device Studio checks the archive and extracts only regular files and directories into a new folder. Device originals are not removed or changed.

### Upload and run a script

For a selected local `.sh` file, Device Studio starts a temporary tokenised HTTP server. After you confirm, it sends a command through the existing shell that downloads the file to `/tmp`, marks it executable, then runs it with `/bin/bash`.

The app does not run a script unless that explicit action is chosen. Transfers use unencrypted HTTP/TCP on the local network: do not transfer passwords, keys or other secrets.

## Safety

Use Device Studio only with systems you own or are authorised to administer. Review a script before running it. Check the terminal output and exit status after every transfer.

## Repository layout

- `Windows/DeviceStudio.Windows/` — Windows WPF application source
- `Sources/` — SwiftUI application source
- `App/Info.plist` — macOS app-bundle metadata
- `Scripts/build-macos.sh` — reproducible local build script
- `Scripts/install-local.sh` — build, signature-check and per-user install helper

## License

No licence has been granted yet. All rights reserved.
