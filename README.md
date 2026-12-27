# Faro

Run your local sites on your Mac, look at them on your iPhone and iPad, and write down what to fix.

A fork of [Port Harbor](https://github.com/patrick-dt/port-harbor) by patrick-dt (MIT, see [LICENSE](LICENSE)). Shared as is, for anyone who wants the same setup. No releases, no support.

## What it does

- **One window.** Sidebar of running and stopped sites; the detail pane shows the server, phone URLs with a QR code, the last build, and a live log. Start, stop, restart and open from the toolbar, or right-click a site.
- **Quits when closed.** Closing the window quits Faro, and the servers and the phone page keep running. If a start or build is in progress, Faro stays open to notify you of the result.
- **How Faro Works.** Says what runs where. It opens the first time, and from the Help menu after that.
- **Servers menu.** Stop every server, or only Claude's leftovers.
- **Sites.** Any folder directly under the sites folder whose `package.json` has a `dev` script, or with a plain website in a `site` folder (served with Python's `http.server`). Each site has its own port, from 4401 up, that never changes. Start runs it there: `--host 127.0.0.1 --port` for Astro, Vite and Nuxt, `--hostname 127.0.0.1 --port` for Next.js, `PORT` and `HOST` for anything else. The package manager comes from the lockfile.
- **Phone.** Every site has one https address on your tailnet that never changes, with a QR code. Servers listen on this Mac only and Tailscale Serve passes requests on, so nobody else on the same Wi-Fi can open them. Faro opens the link itself to check it, and shows which phones have Tailscale on. Vite rejects host names it doesn't know, so Faro passes it the Mac's Tailscale name at start.
- **iPhone and iPad app.** Open your sites, and write notes on what to fix. See [ios/README.md](ios/README.md).
- **Phone page.** One address with every site, to keep on the phone's Home Screen. Tap a site to open it; if it's stopped, Faro starts it. Running sites have a Stop button. Turn it on in Settings. It runs as a small background process (a launch agent, `Faro --phone-page`), so it works with the window closed. It listens on this Mac only, and Tailscale Serve puts it on your tailnet over HTTPS, at port 8443 or the next one that's free.
- **Claude Code awareness.** Servers started by Claude are marked; ones whose session has closed are leftovers, with a one-click stop.
- **Settings.** Sites folder, editor, terminal, phone page, open at login.

Logs from Start and Build go to `~/Library/Logs/Faro/<site>.log`.

## Why it differs from Port Harbor

Port Harbor is a general port monitor: it lists every process listening on a port. Faro is narrower. It knows about one folder of sites and is for running those sites, so some things changed.

- **A window instead of a menu bar item.** Port Harbor lives in the menu bar. Faro is a regular app with a Dock icon, and it only scans while its window is visible.
- **Sites, not just ports.** Port Harbor can only act on servers that are already running. Faro also lists stopped sites and can start and build them, so it needs to know where the sites live (the sites folder setting).
- **Phone links.** A dev server on `localhost` cannot be opened from a phone. Faro gives each site an https address through Tailscale Serve.
- **Claude Code leftovers.** Coding agents start dev servers and often leave them running after the session ends. Faro reads each server's environment to tell which ones a closed session left behind, and stops them in one click.
- **Framework badges removed.** The Astro, Next.js and Sanity icons and their resource bundle are gone. The sidebar uses status dots instead.
- **macOS 15 and up.** Swift 6 tools, macOS 15 as the minimum, and the SDK version stamp below so the app gets the current system design.
- **Renamed.** Faro (Galician for lighthouse, a harbor's neighbor) so it can sit next to an installed Port Harbor: separate binary, bundle ID and environment variables (`FARO_VERSION`, `FARO_INSTALL_DIR`).

## Building

```sh
./scripts/package-app.sh   # builds, stamps the SDK version, signs ad hoc, installs /Applications/Faro.app
swift test
```

`package-app.sh` rewrites the binary's SDK version with `vtool`: SwiftPM records the deployment target there, and macOS would otherwise run the app in compatibility mode, without the current design.

The app icon is `Resources/AppIcon.icon` (open it in Icon Composer), shared with the iPhone and iPad app. `Resources/AppIcon.png` is a flat copy for the phone page and for Macs without Xcode.
