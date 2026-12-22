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

The MTP will trail the clock by about five minutes instead of about an hour. With a sync every five minutes, the watch will usually be a few blocks behind the tip; the sync app brings it up to date at once.

## How it works

There are three parts.

| Part | Folder | What it does |
|---|---|---|
| Watch face | repository root | Draws the face. A background service fetches the tip every five minutes, the shortest interval Garmin allows a watch face. |
| Sync app | `sync-app/` | A one-shot watch app for an immediate sync. It fetches the tips, hands them to the watch face and exits. |
| Backend | `backend/` | A small Go service that follows one Fulcrum server per network and serves the tips from memory. |

A watch face cannot make a web request on demand, but an app can. The sync app publishes its result as Connect IQ complications, which are the one way an app can hand data to a watch face, and the watch face reads them when it reappears. Touch-and-hold on the watch face launches the sync app.

The sync app cannot see which network the watch face is set to. It fetches every network the backend follows in one request and publishes one complication per network; the watch face uses the one for its network.

## Backend

For each network, the service keeps one Electrum-protocol connection to a Fulcrum server open, subscribed to new block headers. On each new block it fetches the last 11 headers, computes the MTP and renders the JSON response once. Requests are answered from that in-memory copy.

Mainnet is always followed. Chipnet is followed when `-chipnet-fulcrum` is given. Before subscribing, the service checks the server's genesis block, so a server for the wrong chain is refused instead of being served under the wrong name.

If a network's Fulcrum link is down for more than 30 seconds, its tip answers 503, so the watch ages its data instead of trusting a tip that may have moved.

| Endpoint | Response |
|---|---|
| `GET /v1/tip` | The mainnet tip: `{"height":982857,"mtp":1797951211,"times":[...11 timestamps, oldest first...]}` |
| `GET /v1/chipnet/tip` | The chipnet tip, in the same shape. 404 if chipnet is not followed. |
| `GET /v1/tips` | Every tip available: `{"mainnet":{...},"chipnet":{...}}` |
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

The service listens on plain HTTP. Connect IQ only allows HTTPS requests, so put it behind something that terminates TLS.

## Building the watch apps

You need the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) and a developer key.

Point the apps at your own backend first: the URLs are `TIP_URLS` in `source/SyncService.mc` and `TIPS_URL` in `sync-app/source/BchSyncApp.mc`.

```sh
# Watch face
monkeyc -f monkey.jungle -d fenix7 -o bin/bchmtp.prg -y developer_key.der

# Sync app
cd sync-app
monkeyc -f monkey.jungle -d fenix7 -o bin/bchsync.prg -y developer_key.der
```

Copy both `.prg` files to `GARMIN/APPS` on the watch over USB. Sign both with the same key: the sync app's data is private to apps from the same developer.

The phone must be connected, with Garmin Connect running, for any sync to happen.

## Limits

- Layout positions are fixed for the 260 x 260 fenix 7 screen. Other watches need their own tuning.
- The automatic sync cannot run more often than every five minutes.
- A Connect IQ app cannot choose where the watch goes when it exits. Started from the activity list, the sync app returns to that list, not to the watch face.

## License

MIT. See [LICENSE](LICENSE).
