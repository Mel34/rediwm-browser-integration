# RediWM Browser Media

A Firefox extension and native Zig messaging host that publish one MPRIS player per media tab. The host runs **as the Firefox user** on the user's session D-Bus, even with system-wide installation. RediWM's existing media controller discovers these players without a browser-specific compositor interface.

## Status

The native host passed Linux Debug build qualification and per-tab / lifecycle tests with Firefox. This branch provides the system installer; **signed-XPI policy installation and clean removal are not yet qualified**. Do not remove a working per-user installation until the system deployment passes.

## Requirements

- Linux Firefox with native messaging and enterprise policies
- Zig (matching RediWM's active Zig toolchain) for builds
- libsystemd development headers and library, plus a C compiler/linker
- `jq`, `unzip`, `zip` for packaging / installation
- An AMO-signed XPI for normal Firefox releases

No Python module or Python interpreter is required for production. Python fixtures under `tests/` are development-only.

## Build

```sh
zig build
zig build -Doptimize=ReleaseSafe
./build.sh
```

`zig-out/bin/browser-media-host` is the native executable. `./build.sh` creates an **unsigned** development XPI in `dist/`, not a deployable managed extension.

## Mozilla signing

Create a private **unlisted** signed XPI through Mozilla's AMO signing service. An unlisted signed extension does not require a public add-on listing. Use the extension's fixed ID `media@rediwm` and keep your AMO credentials out of Git and command logs.

For example, after setting credentials in the environment:

```sh
web-ext sign --source-dir extension --channel unlisted --artifacts-dir dist
```

See [Mozilla's signing guidance](https://extensionworkshop.com/documentation/publish/signing-and-distribution-overview/). The installer checks for signing metadata but **Firefox itself validates the signature**.

## System installation (Arch Linux, native Firefox)

```sh
zig build
sudo ./install.sh --xpi /absolute/path/to/amo-signed.xpi
```

Installs:

| Artifact | System path |
| --- | --- |
| Host | `/usr/lib/rediwm/browser-media-host` |
| Native messaging manifest | `/usr/lib/mozilla/native-messaging-hosts/rediwm_media.json` |
| Signed extension | `/usr/share/rediwm/browser-media.xpi` |
| Managed Firefox policies | `/etc/firefox/policies/policies.json` |

The installer merges two entries into existing policies:

- `ExtensionSettings["media@rediwm"]`: `force_installed` from `file:///usr/share/rediwm/browser-media.xpi`
- `Preferences["media.hardwaremediakeys.enabled"]`: false, locked

Other existing policy entries remain unchanged. The installer refuses conflicting keys, avoids rewriting a different system native manifest, and requires root. It never edits `~/.mozilla/native-messaging-hosts`.

**Migration caveat:** a per-user `~/.mozilla/native-messaging-hosts/rediwm_media.json` takes precedence over the system manifest. Your existing test installation has one. After installing and verifying the system manifest, move the per-user manifest aside, then restart Firefox; retain the previous binary as a rollback until system qualification succeeds. Remove the temporary extension from `about:debugging` before evaluating the forced installation.

Verify:

1. Restart Firefox and open `about:policies` to confirm both managed entries.
2. Inspect `about:addons` to confirm the installed signed `media@rediwm` extension.
3. Play media in two tabs and inspect `playerctl -l`; expect two independent native MPRIS players and no Firefox built-in duplicate.
4. Qualify pause, seek, tab close, navigation, extension/browser restart and native host reconnection.

On other Firefox distributions, verify the supported global native host directory before deployment. Flatpak Firefox needs a separate policy/host packaging strategy; this installer does not support it.

## Removal

```sh
sudo ./install.sh --remove
```

Removal changes only policy keys matching the values installed by this project and deletes only its system artifacts. Modified managed keys cause a safe refusal; unrelated policies are preserved. Restart Firefox afterward. The prior per-user host remains untouched.

## Architecture

```text
Firefox tab page.js → relay.js → background.js
                                   │ native messaging
                                   ▼
                           browser-media-host (Zig)
                                   │ MPRIS session D-Bus
                                   ▼
                         RediWM media controller
```

The host handles multiple per-tab MPRIS names, dispatches browser commands and removes stale players on navigation, tab close, and host exit. It logs errors to stderr, not stdout, because stdout is reserved for native messaging frames.

## Development

```sh
./build.sh
npx web-ext lint -s extension
npx web-ext run -s extension
```

The previous `host.py` is retained temporarily as a behavioral reference during native transition; the system installer never uses it.

## License

MIT
