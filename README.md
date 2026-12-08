<p align="center">
  <img src="docs/zitty-icon.png" width="128" alt="Zitty app icon">
</p>

# Zitty

> **This is a fork.** Zitty is an independent fork of
> [Tamio](https://github.com/missuo/tamio), based on that repository at commit
> [`7a88d3a`](https://github.com/missuo/tamio/commit/7a88d3a2e5fd4e71a28a56074a7ea27e9d9c7628).
> It is not affiliated with Tamio's maintainers, and **it will not track, merge
> or receive updates from upstream Tamio**. Upstream releases, its Homebrew
> cask, appcast and issue tracker do not apply to Zitty; do not report Zitty
> problems there.

Zitty is a native SSH client for macOS: a Ghostty terminal, local shells,
dual-pane SFTP, live server status, snippets, Docker management,
end-to-end encrypted iCloud sync, and an MCP server that lets AI agents work
on your servers with your approval.

**The iOS app is not available yet.** The Mac app is the current product; the
iOS target in this repository is upstream code that is still being brought up
to the Mac app's features.

![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)
[![License](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)

## Status

- Independent fork, currently in development.
- No official binary release or update feed yet.
- **No automatic updates.** There is no update feed yet, so in-app update
  checks are off. Zitty deliberately does not use Tamio's Sparkle appcast, so an
  upstream Tamio release can never replace this app.
- The Mac app is the focus of this fork; see the [Roadmap](#roadmap) for the
  iOS app, releases and updates.

## Roadmap

- **iOS app** — not available. The iOS target in this repository is upstream
  Tamio code; Zitty does not build, sign or ship it yet.
- **Public binary releases** — a signed, notarized DMG on GitHub Releases.
- **Update feed** — a Zitty-owned Sparkle appcast; in-app update checks stay
  off until it exists.

## Features

### Servers and terminals

- A fast [Ghostty](https://ghostty.org) terminal, with the app's terminal font,
  size and keybindings from Settings.
- Servers with groups, tags, a password or an SSH key, proxy commands and
  per-server startup snippets.
- Local terminals that start in the current folder; their tab title follows the
  shell's working directory, and several local shells in one folder are grouped.
- Multiple terminals per server, each with its own page.
- `⌘W` closes the terminal page in front; on other pages it closes the window.
- Finder's **New Zitty Tab at Folder** action opens a local terminal there.

### Snippets

- Saved commands, grouped and searchable, with a snippets button at the top
  right of every terminal page — SSH, Quick Connect and local terminals alike.
- **⌘⇧P** toggles the snippets panel for the current terminal. The shortcut is
  configurable in Settings and works only while a terminal page is in front.
- `↑` / `↓` select a snippet, `Return` runs the configured default action, and
  `Esc` closes the panel.
- Default action is configurable:
  - **Run** — type it and press Return;
  - **Insert Without Running** — put it on the shell's input line only;
  - **Copy to Clipboard** — copy it without touching the terminal.
- A snippet can be run, inserted, copied or edited individually from its
  context menu.

### Docker

- A Docker page for each server, with a connection and permission check before
  it opens.
- Containers: running and stopped, grouped by Compose project. Containers
  without Compose are listed alongside the project groups.
- Start, stop, restart and remove containers; a stopped container can be
  removed, while a running one must be stopped first.
- Container details in tabs:
  - **Overview** — image, command, ports, mounts, networks, environment,
    labels, Compose project/service, restart policy, health and ID;
  - **Logs** — follows the container, with a loading state and manual refresh;
  - **Stats** — CPU, memory, network, block I/O and PIDs;
  - **Inspect** — card-based, collapsible JSON with copy;
  - **Terminal** — an embedded shell inside the container.
- Image list with full repository/tag, image size and ID. Selecting an image
  shows its architecture, OS, author, digests, entrypoint, command, environment
  and labels.
- Import images from the Mac or from the server. The Images header opens a
  hover menu; local archives upload over SFTP, server archives load in place,
  and an existing tag prompts before the old image is kept under a
  `-backup-<timestamp>` tag.

### Files (SFTP)

- Two panes, this Mac and a server, each switchable to another server.
- Drag files between panes, from Finder, or out to Finder. Folders transfer
  whole.
- A transfer queue with progress, speed, time left, cancel and retry, plus a
  notification when a transfer finishes while Zitty is in the background.

### Live status

- A Servers table with live CPU, memory, disk, load and network status.
- A server inspector with overview, processes, containers and agent activity.
- Monitor pages with history and sparklines.

### iCloud sync and security

- End-to-end encrypted sync of servers, identities, snippets, port forwards,
  known host keys and agent activity. The passphrase is generated by Zitty and
  carried by iCloud Keychain.
- Servers and identities are encrypted on disk under a Keychain-held key.
- Host keys are checked; a changed key is refused.
- Agents never receive passwords, private keys or passphrases.

### Agents (MCP)

- A built-in MCP server over a private Unix socket, usable by Claude Code,
  Codex and any other MCP client.
- Agents can inspect servers, run commands or snippets, manage servers, keys,
  snippets and port forwards, and start or stop port forwards — with approval.
- Every server operation is recorded per server and grouped by the agent's task.
- Settings › MCP installs the Zitty skill and prints setup commands for Claude
  Code and Codex.

## Build from source

Requirements: macOS 14 or later, Xcode 26 or later, and
[XcodeGen](https://github.com/yonaskolb/XcodeGen) when regenerating the project.

```sh
git clone git@github.com:zingvy/zitty.git
cd zitty
bash Workflow/Scripts/build-macos.sh          # Debug, signed ad hoc
open DerivedData/Build/Products/Debug/Zitty.app
```

Or open `App.xcworkspace` and run the **Zitty** scheme. After editing
`Application/Zitty/project.yml`, run:

```sh
cd Application/Zitty
xcodegen generate
```

The local build is signed ad hoc. It is not notarized and is not a release
build.

Tests:

```sh
swift test --package-path Foundation/TamioModule
swift test --package-path Foundation/MachineStatus
swift test --package-path Foundation/TamioTerminal
```

## Fork policy

Zitty is a snapshot fork, not a downstream distribution. Upstream changes are
not pulled, merged, cherry-picked or released here. Tamio's Homebrew cask,
GitHub releases, appcast and issue tracker are intentionally not wired into
this app.

If upstream code or assets are reused, keep their copyright and license notices
in [LICENSE](./LICENSE) and [Resources/LICENSE](./Resources/LICENSE).

## Credits

Zitty is built on the work of the Tamio, catussh and Rayon projects:

- [missuo/tamio](https://github.com/missuo/tamio)
- [mizorewww/catussh](https://github.com/mizorewww/catussh)
- [Lakr233/Rayon](https://github.com/Lakr233/Rayon)

## License

[MIT](./LICENSE). Third-party licenses are listed in
[Resources/LICENSE](./Resources/LICENSE).
