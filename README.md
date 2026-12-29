# Computa Stats

A lightweight macOS menu bar app for seeing how much RAM your Mac is using and which apps use the most. Click the chip and percentage to open the panel.

- See app, wired and compressed memory, memory pressure, swap and CPU usage.
- Check the three largest foreground apps by estimated memory footprint.
- Choose **More** for battery health and estimated runtime, live network traffic and startup disk space.
- Turn on **Open at Login** to start automatically when you sign in. The app runs in the menu bar without a Dock icon.

## Build locally

Tested on an Apple silicon Mac running macOS 26 with Swift 6.4. Use Xcode or Apple Command Line Tools with a macOS 26 or newer SDK. The build uses only Apple frameworks.

Download and extract the source, open Terminal in the extracted folder and run

```sh
zsh build.sh
open "Computa Stats.app"
```

Keep the app in a stable location before enabling Open at Login. Quit the running app before rebuilding. The build script signs the bundle locally for development.

## Understanding the readings

RAM and CPU update every three seconds. The app list refreshes while the panel is open. Compressed memory counts toward total usage. RAM uses binary units to match the installed memory size. CPU is the busy share of all cores over the sampling interval.

The app list groups accessible child processes with their nearest regular Mac app. Background services and detached helpers can be missing, so totals may differ from Activity Monitor.

Battery estimates come from macOS and can change with workload. Battery health comes from System Information. Network rates reflect Wi-Fi and Ethernet interface activity, including local traffic. Storage uses decimal GB and excludes reclaimable space from the free figure.

## Privacy

Computa Stats reads local system counters. It has no analytics, account or remote service. App names and system readings stay on your Mac.

## Developer check

With the app closed, run the following to exercise the panel and details window. The check prints local metrics and saves private previews containing app names and readings in a temporary directory. Review them locally and keep them out of commits and releases.

```sh
preview=$(mktemp -d)
"Computa Stats.app/Contents/MacOS/ComputaStats" --check "$preview"
open "$preview"
```

## License

[MIT](LICENSE). You can use, modify and distribute Computa Stats, including commercially. Keep the copyright and license notice with copies or substantial portions.
