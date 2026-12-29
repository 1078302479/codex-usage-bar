<div align="center">
  <img src="docs/images/app-icon.png" width="128" alt="CodexUsageBar icon">
  <h1>CodexUsageBar for macOS</h1>
  <p>A native macOS menu bar app for Codex quota, reset times, and token activity.</p>
  <p><a href="README.md">简体中文</a> · <strong>English</strong></p>
  <p><a href="https://github.com/1078302479/codex-usage-bar/releases/latest">macOS release</a> · <a href="#screenshots">macOS screenshots</a> · <a href="#build-from-source">Build from source</a> · <a href="docs/architecture.md">Architecture</a></p>
</div>

The [Windows edition](https://github.com/1078302479/codex-usage-bar-win) now has its own repository. View remaining quotas, reset countdowns and reset credits in the Codex sidebar. [Installation guide](https://github.com/1078302479/codex-usage-bar-win/blob/main/README.en.md) · [Windows downloads](https://github.com/1078302479/codex-usage-bar-win/releases)

## v0.2.6 · Menu bar icons and Reset Radar retries

- The forecast radar and reset lightning bolt now match the menu bar text color for better visibility across displays and wallpapers. Quota colors and layout stay the same.
- If your Mac wakes before the network is ready, Reset Radar checks again when connectivity returns. Failed checks retry after 5, 15 and 30 seconds, then return to the five-minute interval. Server rate limits and the 60-second cooldown after a successful check still apply.

[Release notes](docs/releases/v0.2.6.md)

## v0.2.5 · Reset Radar

- When a new forecast follows a platform reset, the panel shows both the completed reset and the next forecast. Fixed a missing countdown when the feed supplied a deadline.
- The panel and Settings show elapsed time since the previous reset in minutes, hours or days. The first minute reads “<1m ago”. A full 24 hours counts as one day, even across midnight.

[Release notes](docs/releases/v0.2.5.md)

## v0.2.4 · Redesigned account switching and restart flow

- Removed the 0.8s hold-to-switch bar. Viewing a backup account now shows a top action banner with inline two-tap confirmation to switch and restart.
- Added quick account switching and direct launch to the menu bar right-click menu.
- Supports direct launch when ChatGPT is closed, faster local pre-switch verification, staged progress, and "Open ChatGPT" / "Force Restart" actions if quitting stalls past 3 seconds.

[Release notes](docs/releases/v0.2.4.md)

## v0.2.3 · Online update fix

- Fixed online updates failing at architecture verification: the updater now reads the update package's architectures via system APIs instead of invoking the external `lipo` tool.
- If an update package does not support the current architecture, the updater now says so clearly and stops.

[Release notes](docs/releases/v0.2.3.md)

## v0.2.2 · Codex Reset Radar

- The menu bar shows a radar for previews and a lightning bolt for platform resets. The panel shows the previous reset time and elapsed time.
- View 30 days of resets and credit announcements in Settings → Notifications. Hover over a day for counts. Simulations keep your real history visible.
- Radar and all four alerts default to on. Existing opt-outs are preserved. Banners require macOS notification permission. Radar checks public data from codex-reset.com every five minutes without sending account or quota data. A platform reset does not guarantee individual recovery.
- The forecast shows “Tight margin” when projected quota at reset is below 10% without running out early.

[Release notes](docs/releases/v0.2.2.md)

## v0.2.1 · ChatGPT account switching fix

Fixed a startup failure after switching accounts in recent ChatGPT versions. CodexUsageBar now identifies the active account from the backend’s `CODEX_HOME` and no longer passes the unsupported `usagebar_account_id` option. Logins remain separate and sessions stay shared.

If the configuration error is still visible, quit the affected window, update CodexUsageBar and switch accounts again. No edits to `config.toml` are needed.

[Release notes](docs/releases/v0.2.1.md)

## v0.2.0 · Tide Studio & Dual Platform

- **Dual-Platform Tide**: Enable Antigravity in Settings → Connection & Updates to view both Codex and Antigravity quotas in one popup and menu bar.
- **Forecast v2 & Reminders**: Adds quota recovery alerts, all-account reset credit reminders, persistent time-weighted depletion forecasting with 7-day trend, and configurable time zone & bilingual UI.
- **Theme Engine & Seamless Widget**: Four light/dark skins (Tide, Liquid Glass, Mono, Terminal), custom liquid colors, animated fluid waves and Surfing pace, three-tier view modes & module ordering, multi-palette heatmap with sanitized PNG share cards, Mini Bottles menu style, and a borderless Codex-sidebar-integrated desktop widget.

[Release notes](docs/releases/v0.2.0.md)

## v0.1.20 · Tide interface

- Wave and Tide cards show both quota windows, reset countdowns, and a depletion forecast. Reset credits, Token activity, and the heatmap share the same popup.
- New menu bar styles include dual rings, two-color bars, and a status light. Settings opens centered and fits the available space on the current display.
- The app uses the Tide rings icon. Updates refresh the app bundle timestamp and keep rollback copies in a format excluded from Spotlight.

[Release notes](docs/releases/v0.1.20.md)

## v0.1.19 · Quota panel and account management

- Start switching from an alternate account's card, then confirm the client restart.
- See reset times alongside countdowns and spot expiring reset credits next to the section title.
- A more compact light and dark panel, a one-line Token summary, and per-account quota and credit counts in Settings.

[Release notes](docs/releases/v0.1.19.md)

## v0.1.17 · Active account verification recovery

- Fixes a wait for an exited verification process that could block refreshes. Rechecks the active account after startup, wake, or a Codex restart and retries temporary read failures.
- Preserves the signed-in status of saved accounts. If the app cannot identify the active account, it explains why and offers a retry.

[Stable downloads](https://github.com/1078302479/codex-usage-bar/releases/latest) · [Release notes](docs/releases/v0.1.17.md)

## v0.1.16 · Duplicate login prevention

- Adding a backup account now checks its identity. If the account is already signed in, the app clears the duplicate backup login and asks you to choose another account.
- Verifies the current login from the running Codex backend's login directory, even while quota data is loading.

[Stable downloads](https://github.com/1078302479/codex-usage-bar/releases/latest) · [Release notes](docs/releases/v0.1.16.md)

## v0.1.15 · Account detection and menu bar colors

- Rechecks the active account after successful quota verification so that account switching can recover when login confirmation is pending.
- Shares red, amber, and green defaults between the menu bar and account picker. Custom ranges take priority.

[Stable downloads](https://github.com/1078302479/codex-usage-bar/releases/latest) · [Release notes](docs/releases/v0.1.15.md)

## v0.1.14 · Automatic update backup cleanup

After a successful in-app update, CodexUsageBar keeps one rollback copy of the previous version for 72 hours. If the app is closed when the backup expires, it removes the copy the next time it opens.

[Stable downloads](https://github.com/1078302479/codex-usage-bar/releases/latest) · [Release notes](docs/releases/v0.1.14.md)

## v0.1.13: low-quota alerts and account comparison

- Enable low-quota alerts for the signed-in account in Settings → Notifications. The default threshold is 10%.
- Compare remaining quota in the account picker. A shared toggle applies your percentage color rules to the picker and the quota card.

[Stable downloads](https://github.com/1078302479/codex-usage-bar/releases/latest) · [Release notes](docs/releases/v0.1.13.md)

## v0.1.12: redesigned UI and focus on the active account

The native popup and Settings now use consistent modular layouts, full-email account cards, a clearer account dropdown, quota bars, reset-credit timelines and Token activity. Browsing another account does not change the desktop login; only Switch and restart does.

Account browsing lasts for the current popup session. Closing restores the active login, and the menu bar always follows that login. Token activity remains available with more accounts; reset-credit details start collapsed. Free accounts show their applicable quota period.

Check for updates in Settings, review the release, download and verify, then explicitly install and restart. The old bundle is retained as a backup. v0.1.8 and earlier require one manual upgrade to obtain the updater.

[Stable downloads](https://github.com/1078302479/codex-usage-bar/releases/latest) · [Release notes](docs/releases/v0.1.12.md) · [Account switching](docs/account-switch.md)

## v0.1.7: account-switch project visibility fix

Fixes empty project lists after updating ChatGPT and switching accounts. Upgrade, finish running work, switch back to the original account, then switch to the alternate account again. Local project metadata and account caches are synchronized with backups; credentials remain separate. Confirmed on ChatGPT macOS 26.1103.31037. [Release notes](docs/releases/v0.1.7.md).

## Overview

CodexUsageBar is a lightweight macOS menu bar utility built with Swift, AppKit, and SwiftUI. It reads quota and official account token activity through your local Codex App Server. No API key entry, browser backend, or Python service is required by the native app.

This is an independent community project, not an official OpenAI application or an OpenAI-affiliated product.

## Features

- Compare quotas in the account picker and browse each account's quota, reset credits and Token activity. The menu bar follows the signed-in account. Account cards in Settings summarize remaining quota and reset credits.
- Start switching from an alternate account's card and confirm the client restart. Accounts share the local workspace and conversation list.
- Online update checks at startup and at most once every 24 hours, with a new-release entry in the popup and manual checks in settings. Review release notes, download and verify the matching archive, then explicitly install and restart.

- Remaining allowances, reset times in Beijing time, and countdowns for independent quota windows. Actual window durations come from the service.
- The menu bar uses red, amber, and green defaults. The account picker uses the standard text color by default and can follow custom percentage rules.
- Wave and Tide quota cards, a compact account and subscription header, and a depletion forecast based on the last 30 minutes, in both light and dark appearance.
- Configurable menu bar metrics, provider icon, labels, plan name, and separators.
- Stacked mode: weekly allowance above the 5-hour allowance, or a regular single-line layout.
- Compact resets: `HH:mm` for the short window and `MM-dd` for the long window, with independently optional descriptions.
- Official lifetime tokens, peak daily tokens, longest-running turn, and current/longest activity streaks.
- A 26-week heatmap with immediate hover/click details and exact daily token counts.
- Event-following refresh with quota-only fallback checks every 15 seconds while the panel is visible and every 60 seconds in the background. Explicit 1-, 5-, and 15-minute polling remains available.
- Official reset-credit count and per-card expiry dates, with cards that expire within 72 hours highlighted.
- Opt-in local expiry reminders 24 hours ahead, with fresh-validation catch-up, persistent account/card deduplication, and cancellation when usage, expiry, or account changes are detected.
- Automatic recovery from network request failures, timeouts, and child-process disconnections with 5/15/30/60/120/300-second backoff, capped at five minutes. A network-return hint expedites one coalesced query. Authentication, configuration, and compatibility errors require user action instead of repeated automatic retries.
- Explicit validation, stale-data, network-failure, login, and compatibility states, with the last successful validation and next retry time. Unverified cached data is labeled separately.
- Light, dark, and system appearance; an expanding/resizable popover; macOS login-item support.

Background resources: settings windows are released on close, and the quota panel releases its view while hidden. Quota monitoring and validation continue. Reopening restores current data and the panel height for the current run. Unchanged menu artwork is reused. Startup log discovery retains only the newest 24 candidates while still enumerating the directory.

## Screenshots

All screenshots below show **v0.2.0** rendered natively using sanitized sample data.

### Tide Popup (Light & Dark)

Inspect Wave (5h) and Tide (7d) fluid quota cards, Tide Forecast v2 time-weighted depletion curve with 7-day trend, reset credits, official Token activity, and the 26-week heatmap with sanitized PNG share card export in one popup. Switch Mini / Standard / Full density and skins right from the header.

<img src="docs/images/screenshots/tide-light.png" width="320" alt="v0.2.0 Tide popup in light mode"> <img src="docs/images/screenshots/tide-dark.png" width="320" alt="v0.2.0 Tide popup in dark mode">

### 4-Skin Theme Engine & Custom Liquid Colors

Includes **Tide, Liquid Glass, Mono, and Terminal** skins for both light and dark modes, 5 dual-color liquid presets plus custom hex pickers, and automatic heatmap palette pairing.

<img src="docs/images/screenshots/tide-glass-light.png" width="320" alt="Liquid Glass skin with Aurora liquid colors"> <img src="docs/images/screenshots/tide-terminal-dark.png" width="320" alt="Terminal skin in dark mode">

### Seamless Codex Sidebar Widget

A borderless desktop widget designed to blend right into the bottom-left Codex sidebar (Seamless / Soft Pill / Hairline styles), with free drag resizing, persistent position and dimensions across restarts, and per-app foreground/running visibility rules.

<img src="docs/images/screenshots/floating-widget-seamless.png" width="520" alt="v0.2.0 seamless desktop widget in light and dark Codex sidebar">

### Appearance Workbench & Menu Bar Customization

Configure skins, liquid colors, desktop widget visibility rules, module ordering, heatmap palettes, and optional Force Touch haptics & sound effects; choose from Mini Bottles, Dual Rings, Stacked Text, Two-Color Bars, or Signal Light in the menu bar with live light/dark previews.

<table>
  <tr><th>Appearance & Desktop Widget Workbench</th><th>Menu Bar Styles & Live Preview</th></tr>
  <tr>
    <td valign="top"><img src="docs/images/screenshots/settings-appearance.png" width="460" alt="v0.2.0 Appearance workbench with 4 skins, liquid colors, desktop widget, and module ordering"></td>
    <td valign="top"><img src="docs/images/screenshots/settings-menubar.png" width="460" alt="v0.2.0 Menu bar settings with Mini Bottles, live preview, and color thresholds"></td>
  </tr>
</table>

## Requirements

| Item | Requirement |
| --- | --- |
| OS | macOS 14 or later |
| Binary | Apple Silicon / arm64 |
| Codex | Installed and signed in with a ChatGPT account; required App Server methods must be supported |
| Network | Access to official Codex services |

No Intel binary is provided and Intel hardware has not been validated. API-key-only authentication does not provide the ChatGPT quota/account activity used by this app.

## Install

1. Download the latest DMG (e.g. `CodexUsageBar-0.2.6-mac-arm64.dmg`) from [Releases](https://github.com/1078302479/codex-usage-bar/releases/latest).
2. Open the DMG and drag **CodexUsageBar** into **Applications**.
3. Eject the installation disk and launch the app from Applications.
4. Optionally enable **Settings → About → Launch at login**; switch between System / English / Simplified Chinese and System / Beijing time zone under **Settings → Appearance**.

Quit older copies before updating, launch CodexUsageBar after installation. The bundle identity is retained to preserve existing preferences.

**Signing:** the first release is ad-hoc signed and is not Apple Developer ID signed or notarized. macOS may show a security prompt. Check the release source and SHA256 checksums; build from source if you prefer not to run an unnotarized binary. Login items can require approval in System Settings and should be registered after moving the app to a stable location.

## Getting started

The app discovers Codex automatically. If discovery fails, select the executable in the connection settings. Sign in through Codex itself and check the masked account shown in the panel: the CLI and desktop client may use different accounts.

The app does not directly read authentication files, persist tokens, or start model inference. Codex owns authentication and network requests. Display preferences and a masked quota cache are stored locally; cached quota is revalidated after every launch. Account token activity is kept in memory only.

## Data and refresh behavior

### Online software updates

Open **Settings → Connection & Refresh → Software Update** to see the installed version and last check, or check manually. The app triggers checks at startup and hourly, skipping automatic checks within 24 hours of the last success. Manual checks bypass this delay. Stable releases are the default; preview releases are opt-in. GitHub API failures fall back to the stable release page for manual downloads.

When a newer version is available, open its in-app release notes. Choose Download and verify; after checksum, bundle identity, version, signature and architecture checks pass, choose Install and restart. Stable releases are the default; preview releases are opt-in. Failed checks/downloads can be retried. The previous app is retained as a backup. No GitHub token or Codex account information is sent.

Online update checking is included in the refreshed v0.1.6 installer (build 11). If you downloaded v0.1.6 earlier, download it again and replace the installed app.

### Two-account monitoring (v0.1.6)

Enable **Settings → Connection & Refresh → Two-account monitoring**, choose **Sign in to a second account**, and select another ChatGPT account on the official login page. Account A follows the local Codex login; account B has an independent session. Both are checked concurrently, with compact quota/reset comparison rows. Select either card to view its reset credits, Token activity, and connection status below. A single menu bar item follows the account selected in the panel; selecting A or B switches both details and menu bar quota. The panel's top refresh button validates both accounts.

B uses `~/Library/Application Support/CodexUsageBar/accounts/secondary` as its isolated `CODEX_HOME`, with credentials managed by Codex in a user-private directory. The app never reads or copies A's authentication files. Disabling B stops monitoring but retains its login for later use. Reset-credit notifications follow the active primary account; the backup account does not send reminders. Signing into the same account twice does not combine or increase allowance.

Included in v0.1.6. Known desktop backend launch patterns identify the active account; unknown or conflicting instances disable switching. Switching gracefully quits and reopens ChatGPT: finish tasks and save work first. The original desktop workspace remains in use, with shared session/task state. No tokens are copied and no model proxy is used. Internal desktop overrides may change with client updates; verify the native Codex identity after restarting.

### Refresh rules

- Remaining allowance is `100 − usedPercent`, with independent windows.
- The default mode observes local quota events and validates changes against the service. Startup, opening the panel, waking, and reset boundaries also trigger checks.
- **Instant synchronization with the Codex client or other devices is not guaranteed.** Remote changes may appear at the next validation.
- Stale values have `*`; unknown, unverified, and reset-pending values show `--`. A timer never fabricates a refill to 100%.
- Activity comes from official `account/usage/read` and may lag. Missing data is not zero; local logs are not used to invent account-wide totals.
- Longest-running turn means the service's turn duration, not total conversation wall-clock time.
- Times use **Asia/Shanghai**. Heatmap dates preserve the service's date buckets.

See [architecture notes](docs/architecture.md) and the [official App Server documentation](https://learn.chatgpt.com/docs/app-server).

## Build from source

Use macOS with a Swift 6-capable Xcode/Command Line Tools installation. Python 3 is used for tests and packaging, not by the native runtime.

```sh
git clone https://github.com/1078302479/codex-usage-bar.git
cd codex-usage-bar
bash scripts/build-native.sh
```

Output: `build/CodexUsageBar.app`.

Checks:

```sh
bash scripts/test-native.sh
python3 -m unittest discover -s tests -v
node --check prototype/app.js
```

The native suite includes 39 core checks, 9 heatmap hit-region checks, and recent-file selection across 1,000 logs. Optional window lifecycle, real filesystem, and account probes:

```sh
bash scripts/test-native.sh --ui
bash scripts/test-native.sh --transport
bash scripts/test-native.sh --watch
.build/QuotaProbe
.build/QuotaProbe --activity
```

`--ui` exercises 30 settings-window cycles and 100 panel cycles with isolated preferences and no account requests, checking resource release, reopening, height retention, and menu artwork reuse. These checks do not validate extended uptime or real sleep/wake memory behavior.

The default suite also checks retry coordination, backoff, explicit retries, user-action errors, network-return hints, sleep cancellation, and stale-result isolation. `--transport` uses a temporary CLI fixture to test real stdio, child replacement, timeout recovery, and simulated in-flight sleep/wake. It does not change the real network or put the computer to sleep.

Live probes print masked account/usage metadata; review and redact their output before sharing. Restricted environments may block App Server, FSEvents, or disk-image operations; use a normal macOS terminal.

## Package a DMG

```sh
python3 -m pip install --target .build/dmg-python ds-store==1.3.1 mac-alias==2.2.2
bash scripts/build-dmg.sh
```

The script creates a read-only drag-to-install DMG and verifies its checksum. It does not install the app automatically. Build products and caches are excluded from Git.

## Repository layout

```text
native/Sources/     Native UI, quota client, local event monitoring and activity
native/Resources/   Approved application artwork and resource notes
native/Tests/       Quota, formatting, preference migration and heatmap checks
native/Tools/       Icon generation, installer artwork and diagnostic probes
scripts/           Build, test, package and early protocol experiments
prototype/         Early browser prototype; some interactions use demo data
tests/             Python adapter tests
docs/              Architecture, release notes and maintenance documentation
```

## Limits and feedback

**Codex Reset Radar** is enabled by default. An active preview shows a radar icon and card for up to 24 hours. A confirmed reset switches the icon to a lightning bolt. A confirmed reset starts its own 24-hour window from the recorded time, even without a preview. A countdown appears only for explicit targets or deadlines. Refreshing and restarting do not extend the window. History remains available under Settings → Notifications → Last 30 days. Times follow the app time zone. Settings → Notifications → Tests and diagnostics lets you simulate signals and resets without changing history, or send a test alert. Simulations open the menu bar panel and expire after two minutes. Preview times are examples set two hours ahead. Expand the radar to see a 30-day timeline and the four most recent events. While running, the app checks [codex-reset.com](https://codex-reset.com/) every five minutes and caches public records. Failed checks retry after 5, 15 and 30 seconds before returning to the five-minute interval. Reconnecting triggers an early check, subject to server rate limits and a 60-second cooldown after success. No account or quota data is sent. Signals, resets, credit announcements and monitored-account recovery alerts are on by default. Allow notifications in macOS to receive them. Each alert can be disabled separately. Failed submissions are retried up to three times while running, after 5, 30 and 120 seconds. Historical events are silent on first sync. The radar highlights early increases of at least five percentage points to 95% or higher within 30 minutes of a reported reset. This does not establish the cause or guarantee eligibility.

Expiry reminders are off by default. Opted-in users gain 15-minute card checks and a check before known reminder times. Card usage on another device is detected at the next validation. Normal quit preserves scheduled local notifications; shutdown, sleep, or Focus may delay delivery. Real system-banner delivery and reboot behavior still need validation after notification consent.

Expired authentication, real account switching, extended uptime, different Codex versions, and actual login-after-reboot behavior need broader validation. Real local account reads, reset-credit details, and the main native UI flows have been verified.

Report issues through [GitHub Issues](https://github.com/1078302479/codex-usage-bar/issues). Include macOS, architecture, Codex, and app versions. Remove account identifiers, email addresses, tokens, and personal usage information. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License and marks

This project is fully open source under the **[Apache License 2.0](LICENSE)**, permitting free use, modification, redistribution, and commercial use. Redistribution must comply with the license, including providing a copy of the license, retaining applicable copyright and attribution notices, and prominently marking modified files. See [NOTICE](NOTICE) for attribution. The software is provided "AS IS", without warranties.

This grant also covers the project's original code and its builds published as v0.1.1 in this repository. Codex, OpenAI, and other third-party names and marks remain the property of their owners. This license grants no additional rights to third-party trademarks or assets; the project name describes the supported service.
