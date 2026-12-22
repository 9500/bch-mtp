# BCH MTP watch face

A Garmin watch face that shows the Bitcoin Cash chain tip: the median time past (MTP) as a Unix timestamp, and the block height. It follows mainnet or the chipnet test network, and is built for the fenix 7.

| Mainnet | Chipnet |
|---|---|
| ![The watch face showing mainnet data](screenshots/7-real-sync.png) | ![The watch face showing chipnet data](screenshots/8-chipnet.png) |

## What it shows

- **Clock and date**, small, at the top.
- **MTP** as a 10-digit Unix timestamp, with the same moment as UTC clock time above it. A setting swaps it with the block height as the main value.
- **Block ruler**: the last 11 blocks on a time ruler that ends at "now". The tall coloured tick in the middle is the median block, whose timestamp is the MTP, with the five earlier blocks on its left and the five later ones on its right.
- **Sync status**: how long ago the watch last heard from the backend.
- **Battery and notifications**, optionally: see the settings.

When the data gets old, the face says so:

| Time since last sync | What happens |
|---|---|
| Under 10 minutes | Normal face, green dot |
| Over 10 minutes | Main value dims, amber "STALE" warning |
| Over 30 minutes | The clock takes over as the large element; the last known value is shown small. A setting switches this fallback to the watch's own Unix time instead. |

[screenshots/overview.png](screenshots/overview.png) shows every state side by side.

## Settings

The settings are in the watch face's Customize menu on the watch.

| Setting | Values |
|---|---|
| Network | Mainnet, or Chipnet. On chipnet the tag reads "CHIPNET" and the accent colour is blue instead of green. |
| Main value | Median time past, or block height |
| When sync is down | Clock takes over, or Unix time |
| Battery and notifications | Off, in the sync line, or under the clock |

The last setting adds the battery level and the number of waiting notifications, in one of two places:

| In the sync line | Under the clock |
|---|---|
| ![Battery percentage and notification count in the sync line](screenshots/9-extras-sync-line.png) | ![Battery bar under the clock and a notification badge beside it](screenshots/10-extras-under-clock.png) |
| A battery symbol with the percentage and an envelope with the count take the place of the sync text. The icon at the start of the line still tells the sync state: a dot, an amber triangle when stale, an orange "no entry" sign when down. | The battery is a bar under the clock, as wide as the clock's digits, and the count sits in a white badge beside the clock. The sync line stays as it is. Where the clock is the large element, the bar fills the line under it and the badge moves beside the date. |

In both, the battery turns amber at 20% and orange at 10%, and nothing is shown for notifications when there are none.

The watch keeps the last known tip of each network separately. After a switch, the other network's tip shows as soon as the next sync brings it, or at once if the sync app has fetched it before.

## The block ruler

The median block is always in the middle and all eleven blocks are always on the ruler, whatever the block interval.

- The right half runs from the MTP to "now". The latest block touches the right end only when it has just arrived; the gap grows as time passes without a block or without a sync.
- The left half has the same scale as the right half whenever the five earlier blocks fit in it, so the ruler is a true time ruler around the median. When they do not fit, the left half alone is compressed, in steps of 1.5x, 2x, 3x, 4x and so on. The earliest block then lands in the outer part of the half, not always on its end.
- Ticks are kept at least a few pixels apart, so blocks with nearly the same timestamp stay distinct.
- The dotted stretch before "now" is the time since the last sync, when the watch does not know what happened.

## One-minute blocks

The [Faster Blocks upgrade](https://gitlab.com/0353F40E/fablous) (CHIP-2025-03) cuts the target block interval from ten minutes to one. It has been active on chipnet since 15 November 2026 and activates on mainnet on 15 May 2027.

Nothing in this project depends on the block interval, so nothing needs to be updated on activation day:

- The MTP is still the median timestamp of the last 11 blocks, and block headers are unchanged, so the values are computed as before.
- The block ruler takes its scale from the blocks it shows.
- The block height passes 1,000,000 around the same time; seven digits fit in every layout.

The MTP will trail the clock by about five minutes instead of about an hour. Blocks will then arrive faster than the watch can fetch them on its own timers, so it will usually be a block or two behind the tip. The phone app closes that gap by sending each block as it arrives.

## How it works

There are four parts.

| Part | Folder | What it does |
|---|---|---|
| Watch face | repository root | Draws the face. Its background service fetches the tips on a timer, and is woken by the phone app's messages. |
| Sync app | `sync-app/` | A watch app with a background timer of its own, which fetches the tips and hands them to the watch face. Opened by hand, it syncs at once. |
| Phone app | `android/` | An Android app that holds a connection to the backend open and forwards each new block to the watch face. |
| Backend | `backend/` | A small Go service that follows one Fulcrum server per network, serves the tips from memory and streams them to the phone app. |

The watch has no internet connection of its own: everything goes through the Garmin Connect app on the phone. Garmin lets a watch face fetch from the web only in a background service, and only on a timer that runs every five minutes at the most. The parts work around that limit in three steps, each one the fallback of the next.

| Installed | A new block reaches the watch face |
|---|---|
| Watch face alone | within 5 minutes |
| Watch face and sync app | within about 2.5 minutes |
| Watch face, sync app and phone app | within seconds |

**The watch face's timer.** Every five minutes its background service fetches the tips of both networks from the backend.

**The sync app's timer.** The five-minute limit is per app, so the sync app has an allowance of its own. It fetches the tips every five minutes and publishes them as Connect IQ complications, which are the one way an app can hand data to a watch face. It also publishes when its timer runs, and the watch face sets its own timer halfway between two of those runs.

**The phone app's push.** A message from an app on the phone wakes the watch face's background service at any time, with no five-minute limit. The phone app listens to the backend's stream and sends the watch face the tips of both networks at each new block of the networks ticked on its screen. It sends one message at a time, at least 20 seconds apart, and tries again when Garmin Connect reports a failure. Garmin Connect's link to the watch is known to stall now and then; the two timers keep the watch face going meanwhile.

Touch-and-hold on the watch face opens the sync app for a sync at once.

The sync app cannot see which network the watch face is set to, and neither can the phone app. Both always deliver the tips of every network the backend follows, and the watch face uses the one for its network.

## Backend

For each network, the service keeps one Electrum-protocol connection to a Fulcrum server open, subscribed to new block headers. On each new block it fetches the last 11 headers, computes the MTP and renders the JSON response once. Requests are answered from that in-memory copy.

Mainnet is always followed. Chipnet is followed when `-chipnet-fulcrum` is given. Before subscribing, the service checks the server's genesis block, so a server for the wrong chain is refused instead of being served under the wrong name.

If a network's Fulcrum link is down for more than 30 seconds, its tip answers 503, so the watch ages its data instead of trusting a tip that may have moved.

| Endpoint | Response |
|---|---|
| `GET /v1/tip` | The mainnet tip: `{"height":982857,"mtp":1797951211,"times":[...11 timestamps, oldest first...]}` |
| `GET /v1/chipnet/tip` | The chipnet tip, in the same shape. 404 if chipnet is not followed. |
| `GET /v1/tips` | Every tip available: `{"mainnet":{...},"chipnet":{...}}` |
| `GET /v1/stream` | The same as `/v1/tips`, as [server-sent events](https://html.spec.whatwg.org/multipage/server-sent-events.html): one event at once, then one at each new block. `{}` when no network has a tip to serve. A comment line every 30 seconds keeps the connection alive. |
| `GET /health` | Per network: status, upstream connection state and the current tip. 200 only when every followed network has a tip to serve. |

Run it locally (Go 1.26, no dependencies):

```sh
cd backend
go test ./...
go run . -listen :8080 -fulcrum fulcrum-host:50001 -chipnet-fulcrum chipnet-fulcrum-host:50001
```

Install it on a Linux host as a systemd service:

```sh
./deploy.sh root@your-host fulcrum-host:50001 chipnet-fulcrum-host:50001
```

Leave out the last argument to follow mainnet only.

The service listens on plain HTTP. Connect IQ and Android only allow HTTPS requests, so put it behind something that terminates TLS. For `/v1/stream` that proxy must pass each event on as it is written and leave an idle connection open for more than 30 seconds. nginx is told not to buffer by a response header; its default timeouts are long enough.

## Building the watch apps

You need the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) and a developer key.

Point the apps at your own backend first: the URL is `TIPS_URL` in `source/SyncService.mc` and in `sync-app/source/Publisher.mc`.

```sh
# Watch face
monkeyc -f monkey.jungle -d fenix7 -o bin/bchmtp.prg -y developer_key.der

# Sync app
cd sync-app
monkeyc -f monkey.jungle -d fenix7 -o bin/bchsync.prg -y developer_key.der
```

Copy both `.prg` files to `GARMIN/APPS` on the watch over USB. Sign both with the same key: the sync app's data is private to apps from the same developer.

After installing:

- Open the sync app once. That starts its background timer, which then keeps running without the app being open.
- Select the watch face, or select another one and come back. The watch face asks for the phone app's messages when it starts.

The phone must be connected, with Garmin Connect running, for any sync to happen.

The watch face has unit tests for its timer arithmetic. They run in the Connect IQ simulator:

```sh
monkeyc -f monkey.jungle -d fenix7 -o bin/bchmtp-test.prg -y developer_key.der --unit-test
monkeydo bin/bchmtp-test.prg fenix7 -t
```

## Building the phone app

You need a JDK (17 or later) and the Android SDK, with `ANDROID_HOME` pointing at it. The build downloads the rest, including Garmin's library for talking to a watch, which is under Garmin's Connect IQ SDK licence and is not part of this repository.

The backend's address and the watch face's id are in `android/app/src/main/kotlin/bchmtp/push/Config.kt`. The id must be the one in the watch face's `manifest.xml`.

```sh
cd android
./gradlew testDebugUnitTest     # unit tests
./gradlew assembleDebug         # builds app/build/outputs/apk/debug/app-debug.apk
```

Install the APK with `adb install`, or copy it to the phone and open it there. It runs on Android 8 and later.

On the phone:

1. Garmin Connect must be installed, with the watch paired in it.
2. Open BCH MTP Push and switch on "Forward new blocks to the watch".
3. Allow its notification. It is what keeps the app running in the background.
4. Tap "Let this app run while the phone sleeps". Without it Android cuts the app off from the network while the phone sleeps. Garmin Connect needs the same exemption, in the phone's battery settings.
5. Tick the network the watch face is set to. Each forwarded block wakes the watch face, so a network it does not show only costs the watch battery.

The app's screen shows the state of each step of the way: the backend, the watch, and the last block forwarded.

## Limits

- Layout positions are fixed for the 260 x 260 fenix 7 screen. Other watches need their own tuning.
- Without the phone app, the watch face cannot learn of a block sooner than its timers allow: every two and a half minutes with the sync app, every five without.
- The phone app is for Android only.
- A push needs the whole chain to work: the phone online, Garmin Connect running, the watch in Bluetooth reach. When a push is lost, the watch face catches up at its next timer run.
- A Connect IQ app cannot choose where the watch goes when it exits. Started from the activity list, the sync app returns to that list, not to the watch face.

## License

MIT. See [LICENSE](LICENSE).
