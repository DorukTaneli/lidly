<h1 align="center"><img src="assets/lidly.png" width="56" height="56" align="absmiddle" alt=""> lidly</h1>

Keep your MacBook awake for remote T3 Code sessions with the lid closed. On AC power, lidly keeps your Mac awake while a job runs and for 30 minutes after the last job finishes.

## Install

On macOS with [Homebrew](https://brew.sh) and Apple's Command Line Tools installed, run

```sh
brew install doruktaneli/tap/lidly
lidly
```

Choose **Launch at Login** in the menu bar to start lidly when you sign in. Start T3 Code separately and enable T3 Connect for phone access.

## Use lidly

Keep your Mac plugged in and signed in. Before closing the lid, look for the **sun** with **T3** beside it. After work finishes, the countdown shows how long lidly will keep the Mac awake. A new job restarts the timer.

- **Crescent** means standby or paused. Open the menu to see why.
- **Sun** means lidly is preventing sleep. You can also choose 30 minutes, one hour, or indefinitely (∞).
- **Exclamation mark** means macOS declined the sleep prevention request.

**End Session** releases the hold and ignores current T3 work until all jobs are idle. **Pause Automation** disables T3 and Wi-Fi triggers across restarts. Manual timers still work on AC power. Unplugging cancels all holds, including indefinite ones.

### If the Mac is already asleep

Send a Wake-on-LAN magic packet to the MacBook’s Wi-Fi address from your router. Allow about 20 seconds for T3 Connect to reconnect. A confirmed wake starts a 30-minute session.

<details>
<summary>How detection works</summary>

On AC power with automation enabled, lidly checks the local T3 database once per second in read-only mode. Queued, preparing, starting and running jobs in non-archived threads count as work. A stale job can keep the Mac awake. If the database is unavailable or its schema changes, check the T3 status in the menu.

After a Wi-Fi wake, lidly briefly prevents sleep while checking macOS kernel logs for a magic packet. The sun may appear for up to 18 seconds during this check. Detection depends on log access and format and cannot authenticate the sender. lidly runs without administrator access, a network listener or changes to system power settings.

</details>

## Update or uninstall

Quit lidly before updating, then run

```sh
brew update && brew upgrade lidly
lidly
```

To uninstall, turn off **Launch at Login** if enabled, choose **Quit lidly**, then run `brew uninstall lidly`.

If you already uninstalled, remove the leftover login item with `rm -f ~/Library/LaunchAgents/local.tane.lidly.plist`. To forget saved preferences too, run `defaults delete local.tane.lidly`.

<details>
<summary>Build and test from source</summary>

```sh
./build.sh
./lidly --check
./lidly --menu-test
```

The build produces a locally signed app in `.build/lidly.app`. Quit any running copy before opening it with `open .build/lidly.app`. The checks briefly request sleep prevention and exercise the menu without changing your login item or preferences.

</details>
