# BCH MTP watch face

A Garmin watch face that shows the Bitcoin Cash chain tip: the median time past (MTP) as a Unix timestamp, and the block height. It is built for the fenix 7.

![The watch face showing live chain data](screenshots/7-real-sync.png)

## What it shows

- **Clock and date**, small, at the top.
- **MTP** as a 10-digit Unix timestamp, with the same moment as UTC clock time above it. A setting swaps it with the block height as the main value.
- **Block ruler**: the last 11 blocks on a two-hour ruler that ends at "now". The tall green tick is the median block, whose timestamp is the MTP.
- **Sync status**: how long ago the watch last heard from the backend.

When the data gets old, the face says so:

| Time since last sync | What happens |
|---|---|
| Under 10 minutes | Normal face, green dot |
| Over 10 minutes | Main value dims, amber "STALE" warning |
| Over 30 minutes | The clock takes over as the large element; the last known value is shown small. A setting switches this fallback to the watch's own Unix time instead. |

[screenshots/overview.png](screenshots/overview.png) shows every state side by side.

## How it works

There are three parts.

| Part | Folder | What it does |
|---|---|---|
| Watch face | repository root | Draws the face. A background service fetches the tip every five minutes, the shortest interval Garmin allows a watch face. |
| Sync app | `sync-app/` | A one-shot watch app for an immediate sync. It fetches the tip, hands it to the watch face and exits. |
| Backend | `backend/` | A small Go service that follows a Fulcrum server and serves the tip from memory. |

A watch face cannot make a web request on demand, but an app can. The sync app publishes its result as a Connect IQ complication, which is the one way an app can hand data to a watch face, and the watch face reads it when it reappears. Touch-and-hold on the watch face launches the sync app.

## Backend

The service keeps one Electrum-protocol connection to Fulcrum open, subscribed to new block headers. On each new block it fetches the last 11 headers, computes the MTP and renders the JSON response once. Requests are answered from that in-memory copy.

If the Fulcrum link is down for more than 30 seconds, `/v1/tip` answers 503, so the watch ages its data instead of trusting a tip that may have moved.

| Endpoint | Response |
|---|---|
| `GET /v1/tip` | `{"height":982840,"mtp":1797940748,"times":[...11 timestamps, oldest first...]}` |
| `GET /health` | Status, upstream connection state and the current tip |

Run it locally (Go 1.26, no dependencies):

```sh
cd backend
go test ./...
go run . -listen :8080 -fulcrum fulcrum-host:50001
```

Install it on a Linux host as a systemd service:

```sh
./deploy.sh root@your-host fulcrum-host:50001
```

The service listens on plain HTTP. Connect IQ only allows HTTPS requests, so put it behind something that terminates TLS.

## Building the watch apps

You need the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) and a developer key.

Point the apps at your own backend first: the URL is `TIP_URL` in `source/SyncService.mc` and in `sync-app/source/BchSyncApp.mc`.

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
