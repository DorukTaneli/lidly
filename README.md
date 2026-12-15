<h1 align="center"><img src="assets/lidly.png" width="56" height="56" align="absmiddle" alt=""> lidly</h1>

Keep your MacBook awake for remote T3 Code sessions with the lid closed.

## Install

```sh
brew install doruktaneli/tap/lidly
lidly
```

Keep your Mac plugged in and signed in. lidly keeps it awake while T3 Code is working and for 30 minutes afterward. Before closing the lid, look for **T3** beside the sun in the menu bar.

Choose **Launch at Login** to start lidly automatically.

<details>
<summary>Menu bar icons and controls</summary>

- **Crescent** means standby or paused. Open the menu to see why.
- **Sun** means lidly is preventing sleep. You can also choose 30 minutes, one hour, or indefinitely (∞).
- **Exclamation mark** means macOS declined the sleep prevention request.

**End Session** releases the hold and ignores current T3 work until all jobs are idle. **Pause Automation** disables T3 and Wi-Fi triggers across restarts. Manual timers still work on AC power. Unplugging cancels all holds, including indefinite ones.

The countdown shows the minutes remaining. A new job restarts the timer.

</details>

<details>
<summary>Waking a sleeping Mac</summary>

For phone access, leave T3 Code running with T3 Connect enabled.

Send a Wake-on-LAN magic packet to the MacBook’s Wi-Fi address from your router. Allow about 20 seconds for T3 Connect to reconnect. A confirmed wake starts a 30-minute session.

</details>

<details>
<summary>How it works</summary>

On AC power with automation enabled, lidly checks the local T3 database once per second in read-only mode. Queued, preparing, starting and running jobs in non-archived threads count as work. A stale job can keep the Mac awake. If the database is unavailable or its schema changes, check the T3 status in the menu.

After a Wi-Fi wake, lidly briefly prevents sleep while checking macOS kernel logs for a magic packet. The sun may appear for up to 18 seconds during this check. Detection depends on log access and format and cannot authenticate the sender. lidly runs without administrator access, a network listener or changes to system power settings.

</details>

<details>
<summary>Build from source</summary>

Homebrew builds lidly locally using Apple’s Command Line Tools. To build and test it yourself, run these commands from the repository root.

```sh
./build.sh
./lidly --check
./lidly --menu-test
```

The build produces a locally signed app in `.build/lidly.app`. Quit any running copy before opening it with `open .build/lidly.app`. The checks briefly request sleep prevention and exercise the menu without changing your login item or preferences.

</details>

<details>
<summary>Uninstall</summary>

To uninstall, turn off **Launch at Login** if enabled, choose **Quit lidly**, then run `brew uninstall lidly`.

</details>

[MIT License](LICENSE) · [Branding guidelines](BRANDING.md)
