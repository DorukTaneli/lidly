# lidly

lidly is a macOS menu bar app that keeps your MacBook awake for remote T3 Code sessions with the lid closed. A Wi-Fi magic packet starts a 30-minute session on AC power. Active T3 jobs keep extending the timer.

lidly requires no administrator access, network listener or system power setting changes.

## Install

With the Xcode Command Line Tools installed, run the following from the repository root.

```sh
./build.sh
open "$HOME/Applications/lidly.app"
```

Choose **Launch at Login** from the menu bar if you want lidly to start when you sign in.

## Using it

Stay signed into macOS and leave T3 Code running with T3 Connect enabled. Keep the Mac on AC power and connected to home Wi-Fi. Close the lid, then use LuCI's broadcast Wake-on-LAN option with the active Wi-Fi address. If the private Wi-Fi address changes, check it with `ifconfig en0 | grep ether`. Allow about 20 seconds for the relay to reconnect.

The moon means standby. A bolt with minutes remaining means a timed session. T3 indicates a running task inside a session. The battery symbol means wake handling is suspended. Click the icon to check status, start a manual session, end a session or change startup preferences. Ending a session releases the sleep request. macOS decides when to sleep.

## How it works

The app compares the continuous and awake clocks to detect sleep. On AC power after a wifibt wake it briefly requests PreventSystemSleep, then checks the recent kernel wake record for an Ethernet magic packet signature. The temporary request expires after 18 seconds if unconfirmed. This depends on macOS log format and access. It cannot authenticate the sender. A regular lid opening or unrelated wake does not start a 30-minute session.

During a session the app checks local T3 run status in read-only mode every two seconds. A queued, preparing, starting or running job extends the remaining time to at least 30 minutes. Manual timed sessions use the same rule. A schema change or unavailable database can prevent extension. Check the T3 status in the menu. A stale running record could extend a session until you end it. Disconnecting AC power cancels the session. A new sleep resets the session. A manual session does not guarantee that physically closing the lid will be ignored. Use the Wi-Fi wake after closing it.

## Maintenance

Source and build script are in this folder. Quit lidly before rebuilding with `./build.sh`. Open the app in ~/Applications to start it again. The login item starts only this helper. It does not start T3 Code. The helper is locally ad-hoc signed.

To remove, uncheck Launch at Login in the menu, quit and move ~/Applications/lidly.app to Trash. Optional preference cleanup uses `defaults delete local.tane.lidly`.
