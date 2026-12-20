# Device Studio

Device Studio is a macOS SwiftUI workspace for working with local files and user-controlled devices.

## What it does

- Inspects files, binary data, JSON and binary property lists.
- Compares files and produces byte-level reports.
- Reviews and edits shell scripts locally.
- Browses folders on a device through an existing TCP shell session.
- Downloads device files and folders with a short-lived, tokenised HTTP receiver and the device's `curl`.
- Transfers a selected `.sh` file to `/tmp` and runs it with `/bin/bash` only after the user chooses **Download and run**.
- Shows terminal output and transfer progress.

## Privacy and publication scope

This repository is source-only. It deliberately excludes application bundles, compiled binaries, local preferences, saved profiles, shell history, device files, screenshots, logs, test fixtures and backups. It contains no usernames, home-directory paths, API keys, tokens or credentials.

The released source has no pre-filled device or Mac address. Enter an address only at runtime for a device you own or administer.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools
- Python 3 at `/usr/bin/python3` for short-lived local HTTP transfer helpers
- `curl` on the device for HTTP transfers
- `tar` and a POSIX-compatible shell on the device for downloads

## Build

    ./Scripts/build-macos.sh
    open "build/Device Studio.app"

The build creates a locally ad-hoc signed bundle in `build/`; no Apple Developer account is required.

## Device transfer model

### Download from a device

Device Studio opens a one-shot HTTP receiver on the chosen Mac interface. It generates a command that packages selected device files with `tar` and streams the archive to the Mac with a tokenised HTTP `PUT` request using `curl`. The Mac validates the archive and extracts only regular files and directories into a new folder. Device originals are not removed or changed.

### Upload and run a script

For a selected local `.sh` file, Device Studio starts a temporary tokenised HTTP server. On the explicit **Download and run** action, it sends a command through the existing shell that downloads the file to `/tmp`, marks it executable, then runs it with `/bin/bash`.

The app does not run a script unless that explicit action is chosen. Transfers use unencrypted HTTP/TCP on the local network: do not transfer passwords, keys or other secrets.

## Safety

Use Device Studio only with systems you own or are authorised to administer. Review a script before choosing **Download and run**. Check the terminal output and exit status after every transfer.

## Repository layout

- `Sources/` — SwiftUI application source
- `App/Info.plist` — macOS app-bundle metadata
- `Scripts/build-macos.sh` — reproducible local build script

## License

No licence has been granted yet. All rights reserved.
