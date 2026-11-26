# Melt

Melt is a local Mac utility for reviewing background apps and asking them to quit normally. It targets macOS 26 and uses AppKit and system frameworks.

## Build and run

From this project directory, with Xcode or the Swift 6.2+ Command Line Tools installed:

```sh
./scripts/build-app.sh
open dist/Melt.app
```

The script builds an optimized executable and ad-hoc signs the application bundle. Move the app to its intended location before enabling Launch at Login.

Run the tests with `swift test` when the selected Xcode has completed first-launch setup. With standalone Command Line Tools that include Swift Testing, use `./scripts/test.sh`.

## Use

- **Overview** shows current battery, memory pressure and Quiet Work Session. Check Now reads current app footprints and updates Suggested. It works during Quiet Work Session.
- **Cleanup → Running apps** lists eligible visible apps on demand, even when you first launch Melt. Refresh if the snapshot expires. A quit request names the app and lets macOS show its normal save prompt.
- **Settings** manages exclusions, optional launch at login and app-by-app opt-in for unknown work status. Apps with detected build activity remain ineligible for suggestions.
- Close the window to keep monitoring through the menu bar. Use **Quit Melt** to end monitoring.

Melt observes time in the background during the current awake, unlocked session. Its memory value is an estimated footprint, and CPU is an energy proxy. Build detection covers recognizable tools in readable process trees. App-specific playback, call and idle signals are unavailable. Third-party security app protection uses a bundle-ID list. Exclude any other apps you want Melt to skip.

Melt uses no remote services. The home AI milestone requires the gateway contract. See [performance and verification](docs/performance.md) for release evidence.
# Melt
