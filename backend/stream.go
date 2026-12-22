package main

import (
	"bytes"
	"net/http"
	"sync"
	"time"
)

var (
	headerEventStream = []string{"text/event-stream"}
	// Tells nginx, if that is the proxy in front, to pass events on as they
	// are written instead of collecting them.
	headerNoBuffering = []string{"no"}
	bodyBusy          = []byte("{\"error\":\"too many streams\"}\n")
	eventNoTips       = []byte("{}\n")
	eventKeepAlive    = []byte(": keep-alive\n\n")
)

const (
	// maxStreams is how many clients may hold a stream open at once.
	maxStreams = 1000
	// streamWriteTimeout is how long one event may take to reach a client
	// before the client is given up on.
	streamWriteTimeout = 10 * time.Second
)

// hub wakes every open stream when any network's tip changes.
type hub struct {
	mu sync.Mutex
	ch chan struct{}
}

func newHub() *hub {
	return &hub{ch: make(chan struct{})}
}

// changed returns a channel that is closed at the next wake.
func (h *hub) changed() <-chan struct{} {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.ch
}

func (h *hub) wake() {
	h.mu.Lock()
	defer h.mu.Unlock()
	close(h.ch)
	h.ch = make(chan struct{})
}

// serveStream keeps the connection open and sends the tips of every network,
// in the shape of /v1/tips, as server-sent events: once at the start, then
// each time a block arrives. The phone app listens to it and forwards each
// event to the watch.
//
// When no network has a tip to serve, the event is {}. Between events a
// comment line is sent every keepAlive, so both ends notice a dead
// connection.
func (a *api) serveStream(w http.ResponseWriter, r *http.Request) {
	if a.streams.Add(1) > maxStreams {
		a.streams.Add(-1)
		writeJSON(w, http.StatusServiceUnavailable, bodyBusy)
		return
	}
	defer a.streams.Add(-1)

	// The server's write timeout is meant for ordinary requests and would
	// end the stream after a few seconds. Each event gets a deadline of its
	// own instead.
	conn := http.NewResponseController(w)

	h := w.Header()
	h["Content-Type"] = headerEventStream
	h["Cache-Control"] = headerNoStore
	h["X-Accel-Buffering"] = headerNoBuffering
	w.WriteHeader(http.StatusOK)
	if r.Method == http.MethodHead {
		return
	}

	keepAlive := time.NewTicker(a.keepAlive)
	defer keepAlive.Stop()
	var sent []byte
	event := make([]byte, 0, 512)
	for tick := false; ; {
		// Taken before reading the tips, so a change in between is not missed.
		changed := a.hub.changed()
		tips := a.tipsBody()
		if tips == nil {
			tips = eventNoTips
		}
		switch {
		case !bytes.Equal(tips, sent):
			sent = tips
			event = append(append(append(event[:0], "data: "...), tips...), '\n')
		case tick:
			event = append(event[:0], eventKeepAlive...)
		default:
			event = event[:0]
		}
		if len(event) > 0 {
			conn.SetWriteDeadline(time.Now().Add(streamWriteTimeout))
			if _, err := w.Write(event); err != nil {
				return
			}
			if err := conn.Flush(); err != nil {
				return
			}
		}
		tick = false
		select {
		case <-changed:
		case <-keepAlive.C:
			// Also looks at the tips again: one stops being served when its
			// upstream link has been down for a while, without a wake.
			tick = true
		case <-r.Context().Done():
			return
		case <-a.closing:
			return
		}
	}
}
