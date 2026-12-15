<h1 align="center"><img src="assets/lidly.png" width="56" height="56" align="absmiddle" alt=""> lidly</h1>

lidly is a macOS menu bar app that keeps your MacBook awake for remote T3 Code sessions with the lid closed. On AC power, a T3 job or a Wi-Fi magic packet starts a session automatically. After the last job finishes, lidly keeps the Mac awake for another 30 minutes.

lidly requires no administrator access, network listener or system power setting changes.

## Install

Install with [Homebrew](https://brew.sh) on macOS, then start lidly from Terminal.

```sh
brew install doruktaneli/tap/lidly
lidly
```

Homebrew builds the app locally using Apple's Command Line Tools. The `lidly` command opens the menu bar app. Choose **Launch at Login** to start it automatically.

If switching from a local build, turn off **Launch at Login** in the old copy and quit it first. Enable it again in the Homebrew copy.

Quit lidly before updating with `brew upgrade lidly`, then run `lidly` again. To uninstall, turn off **Launch at Login**, quit lidly and run `brew uninstall lidly`.

### Build manually

With the Xcode Command Line Tools installed, run the following from the repository root.

```sh
./build.sh
open "$HOME/Applications/lidly.app"
```

Choose **Launch at Login** from the menu bar if you want lidly to start when you sign in.

## Using it

The **crescent** means lidly is on standby or paused. The **sun** means lidly is preventing sleep, including during a Wi-Fi wake check. An **exclamation mark** means sleep prevention failed. Open the menu for details.

Keep the Mac plugged in and signed into macOS. Leave T3 Code running with T3 Connect enabled for phone access.

- **Already working** — wait for **T3** beside the sun in the menu bar before closing the lid. No wake packet is needed.
- **Already sleeping** — use LuCI’s broadcast Wake-on-LAN option with the active Wi-Fi address. Check the address with `ifconfig en0 | grep ether` if it changes. Allow about 20 seconds for the relay to reconnect.
- **Countdown** — the number beside the sun shows minutes remaining after work finishes. A new task restarts the grace period. When it expires, lidly releases its request and macOS decides when to sleep.
- **On battery** — unplugging cancels all holds, including indefinite ones. Reconnecting power while a job is active starts a new session.

**End Session** releases the hold and ignores ongoing T3 activity until all jobs are idle. A new Wi-Fi wake can still start a session. **Pause Automation** turns off both automatic triggers until you choose **Resume Automation**, including across app restarts. Manual timers still work on AC power while paused. Use **End Session** to cancel a manual timer.

## How it works

The app compares the continuous and awake clocks to detect sleep. On AC power after a wifibt wake it briefly requests PreventSystemSleep, then checks the recent kernel wake record for an Ethernet magic packet signature. The temporary request expires after 18 seconds if unconfirmed. This depends on macOS log format and access. It cannot authenticate the sender. A regular lid opening or unrelated wake does not start a 30-minute session.

While automation is enabled on AC power, lidly checks the local T3 database once per second in read-only mode. Queued, preparing, starting and running jobs in non-archived threads count as work. A job also extends a shorter manual timer. There is no time limit on active work. A stale running record could keep the Mac awake until you end the session. A schema change or unavailable database can prevent detection. Check the T3 status in the menu.

## Checks

After building, run `./lidly --check` to test the timer and power rules and briefly acquire a real sleep assertion. Run `./lidly --menu-test` to exercise the menu controls without saving preference changes.

## Maintenance

Source and build script are in this folder. Quit lidly before rebuilding with `./build.sh`. Open the app in ~/Applications to start it again. The login item starts only this helper. It does not start T3 Code. The helper is locally ad-hoc signed.

To remove a manual build, uncheck Launch at Login in the menu, quit and move ~/Applications/lidly.app to Trash. Optional preference cleanup uses `defaults delete local.tane.lidly`.
