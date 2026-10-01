# Faro

A personal macOS menu bar app for local dev servers: which sites under `~/Projects` are running, start and stop them, build them, and open them on the phone.

A fork of [Port Harbor](https://github.com/patrick-dt/port-harbor) by patrick-dt (MIT, see [LICENSE](LICENSE)). Shared as is, for anyone who wants the same setup. No releases, no support.

## What it does

- **Menu bar menu.** Running servers with status dots, each with a submenu: open in the browser, phone QR code and URLs, open in the editor or terminal, restart, stop, build, log. Start and Build submenus for every site.
- **Sites window.** Sidebar of running and stopped sites; the detail pane shows the server, phone URLs with a QR code, the last build, and a live log.
- **Sites.** Any folder directly under the sites folder whose `package.json` has a `dev` script. Start runs it on the first free port from 4321, reachable from other devices: `--host --port` for Astro, Vite and Nuxt, `--hostname 0.0.0.0 --port` for Next.js, `PORT` and `HOST` for anything else. The package manager comes from the lockfile.
- **Phone.** Wi-Fi and Tailscale addresses (IPs, since Vite rejects unknown host names), with a QR code.
- **Claude Code awareness.** Servers started by Claude are marked; ones whose session has closed are leftovers, with a one-click stop.
- **Settings.** Sites folder, editor, terminal, default phone network, open at login.

Logs from Start and Build go to `~/Library/Logs/Faro/<site>.log`.

## Why it differs from Port Harbor

Port Harbor is a general port monitor: it lists every process listening on a port. Faro is narrower. It knows about one folder of sites and is for running those sites, so some things changed.

- **Native menu instead of a popover.** The SwiftUI popover with listener cards (`PortsMenu`, `ListenerCard`, `MenuChrome`, `MenuFooter`) is gone. A plain `NSMenu` looks and behaves like every other menu bar item. Details moved to a separate Sites window.
- **Sites, not just ports.** Port Harbor can only act on servers that are already running. Faro also lists stopped sites and can start and build them, so it needs to know where the sites live (the sites folder setting).
- **Phone URLs.** A dev server on `localhost` cannot be opened from a phone. Faro starts servers with `--host` and shows Wi-Fi and Tailscale addresses with a QR code.
- **Claude Code leftovers.** Coding agents start dev servers and often leave them running after the session ends. Faro reads each server's environment to tell which ones a closed session left behind, and stops them in one click.
- **Framework badges removed.** The Astro, Next.js and Sanity icons and their resource bundle are gone. The menu uses status dots instead.
- **macOS 15 and up.** Swift 6 tools, macOS 15 as the minimum, and the SDK version stamp below so the app gets the current system design.
- **Renamed.** Faro (Galician for lighthouse, a harbor's neighbor) so it can sit next to an installed Port Harbor: separate binary, bundle ID and environment variables (`FARO_VERSION`, `FARO_INSTALL_DIR`).

## Building

```sh
./scripts/package-app.sh   # builds, stamps the SDK version, signs ad hoc, installs /Applications/Faro.app
swift test
```

`package-app.sh` rewrites the binary's SDK version with `vtool`: SwiftPM records the deployment target there, and macOS would otherwise run the app in compatibility mode, without the current design.

The app icon is `Resources/AppIcon.png`.
