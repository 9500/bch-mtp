#!/bin/sh
# Builds a static binary and installs it as a systemd service on a host.
# usage: ./deploy.sh user@host fulcrum-host:port [chipnet-fulcrum-host:port]
# Without the last argument the service follows mainnet only.
set -eu
if [ $# -lt 2 ] || [ $# -gt 3 ]; then
    echo "usage: $0 user@host fulcrum-host:port [chipnet-fulcrum-host:port]" >&2
    exit 2
fi
HOST="$1"
FULCRUM="$2"
CHIPNET="${3:+ -chipnet-fulcrum $3}"
cd "$(dirname "$0")"
go test ./...
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o bch-mtp-backend .
sed -e "s/@FULCRUM@/$FULCRUM/" -e "s/@CHIPNET@/$CHIPNET/" bch-mtp-backend.service > bch-mtp-backend.service.out
scp -q bch-mtp-backend "$HOST:/usr/local/bin/bch-mtp-backend.new"
scp -q bch-mtp-backend.service.out "$HOST:/etc/systemd/system/bch-mtp-backend.service"
rm -f bch-mtp-backend bch-mtp-backend.service.out
ssh "$HOST" 'chmod 755 /usr/local/bin/bch-mtp-backend.new \
  && mv /usr/local/bin/bch-mtp-backend.new /usr/local/bin/bch-mtp-backend \
  && systemctl daemon-reload \
  && systemctl enable bch-mtp-backend \
  && systemctl restart bch-mtp-backend \
  && sleep 2 && systemctl --no-pager --lines=5 status bch-mtp-backend'
