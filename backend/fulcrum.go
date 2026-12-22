package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"sync"
	"time"
)

const (
	pingEvery   = 60 * time.Second
	readTimeout = 150 * time.Second // more than two pings with no traffic
	ioTimeout   = 10 * time.Second
	maxBackoff  = 15 * time.Second

	idVersion   = 1
	idFeatures  = 2
	idSubscribe = 3
	idPing      = 4
	idFirstFree = 10
)

// follower keeps one Electrum-protocol connection to Fulcrum open, subscribed
// to new block headers, and publishes a fresh snapshot for every new tip.
type follower struct {
	net   *network
	addr  string
	store *store
}

type rpcMessage struct {
	ID     *uint64           `json:"id"`
	Method string            `json:"method"`
	Params []json.RawMessage `json:"params"`
	Result json.RawMessage   `json:"result"`
	Error  json.RawMessage   `json:"error"`
}

type tipInfo struct {
	Height int    `json:"height"`
	Hex    string `json:"hex"`
}

// run reconnects forever, with backoff, until ctx is cancelled.
func (f *follower) run(ctx context.Context) {
	backoff := time.Second
	for {
		started := time.Now()
		err := f.session(ctx)
		f.store.markDown(time.Now())
		if ctx.Err() != nil {
			return
		}
		if time.Since(started) > time.Minute {
			backoff = time.Second
		}
		log.Printf("%s: fulcrum: %v; reconnecting in %s", f.net.name, err, backoff)
		select {
		case <-ctx.Done():
			return
		case <-time.After(backoff):
		}
		backoff = min(backoff*2, maxBackoff)
	}
}

// session runs one connection until it fails.
func (f *follower) session(ctx context.Context) error {
	dialer := net.Dialer{Timeout: ioTimeout, KeepAlive: 30 * time.Second}
	conn, err := dialer.DialContext(ctx, "tcp", f.addr)
	if err != nil {
		return err
	}
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()

	var writeMu sync.Mutex
	send := func(id uint64, method string, params ...any) error {
		if params == nil {
			params = []any{}
		}
		line, err := json.Marshal(map[string]any{"id": id, "method": method, "params": params})
		if err != nil {
			return err
		}
		writeMu.Lock()
		defer writeMu.Unlock()
		conn.SetWriteDeadline(time.Now().Add(ioTimeout))
		_, err = conn.Write(append(line, '\n'))
		return err
	}

	if err := send(idVersion, "server.version", "bch-mtp-backend", "1.4"); err != nil {
		return err
	}
	// The subscription is only sent once the server has shown, by its genesis
	// block, that it serves the chain this follower is for.
	if err := send(idFeatures, "server.features"); err != nil {
		return err
	}

	// Keep the connection alive; a dead peer then shows up as a read timeout.
	done := make(chan struct{})
	defer close(done)
	go func() {
		ticker := time.NewTicker(pingEvery)
		defer ticker.Stop()
		for {
			select {
			case <-done:
				return
			case <-ticker.C:
				if send(idPing, "server.ping") != nil {
					conn.Close()
					return
				}
			}
		}
	}()

	var (
		tip       tipInfo // latest tip announced by the server
		tipHeader []byte
		wantID    uint64 // id of the headers request for that tip
		nextID    uint64 = idFirstFree
	)
	onTip := func(raw json.RawMessage) error {
		if err := json.Unmarshal(raw, &tip); err != nil {
			return fmt.Errorf("bad tip: %w", err)
		}
		if tipHeader, err = hex.DecodeString(tip.Hex); err != nil || len(tipHeader) != headerSize {
			return errors.New("bad tip header")
		}
		count := min(mtpSpan, tip.Height+1)
		wantID = nextID
		nextID++
		return send(wantID, "blockchain.block.headers", tip.Height-count+1, count)
	}

	reader := bufio.NewReaderSize(conn, 64<<10)
	for {
		conn.SetReadDeadline(time.Now().Add(readTimeout))
		line, err := reader.ReadSlice('\n')
		if err != nil {
			return err
		}
		var msg rpcMessage
		if err := json.Unmarshal(line, &msg); err != nil {
			return fmt.Errorf("bad message: %w", err)
		}
		if len(msg.Error) > 0 && string(msg.Error) != "null" {
			return fmt.Errorf("server error: %s", msg.Error)
		}

		switch {
		case msg.ID != nil && *msg.ID == idFeatures:
			var features struct {
				Genesis string `json:"genesis_hash"`
			}
			if err := json.Unmarshal(msg.Result, &features); err != nil {
				return fmt.Errorf("bad features: %w", err)
			}
			if features.Genesis != f.net.genesis {
				return fmt.Errorf("server is not on %s (genesis %q)", f.net.name, features.Genesis)
			}
			if err := send(idSubscribe, "blockchain.headers.subscribe"); err != nil {
				return err
			}
		case msg.Method == "blockchain.headers.subscribe" && len(msg.Params) == 1:
			if err := onTip(msg.Params[0]); err != nil {
				return err
			}
		case msg.ID != nil && *msg.ID == idSubscribe:
			if err := onTip(msg.Result); err != nil {
				return err
			}
		case msg.ID != nil && *msg.ID == wantID && wantID != 0:
			var res struct {
				Hex string `json:"hex"`
			}
			if err := json.Unmarshal(msg.Result, &res); err != nil {
				return fmt.Errorf("bad headers: %w", err)
			}
			headers, err := hex.DecodeString(res.Hex)
			if err != nil {
				return fmt.Errorf("bad headers: %w", err)
			}
			// If the chain moved between the announcement and this answer,
			// drop it: the server has announced, or will announce, the new tip.
			if len(headers) < headerSize || !bytes.Equal(headers[len(headers)-headerSize:], tipHeader) {
				continue
			}
			snap, err := newSnapshot(tip.Height, headers, time.Now())
			if err != nil {
				return err
			}
			f.store.publish(snap)
			log.Printf("%s: tip: height=%d mtp=%d", f.net.name, snap.height, snap.mtp)
		}
	}
}
