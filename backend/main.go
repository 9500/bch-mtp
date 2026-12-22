// bch-mtp-backend serves the Bitcoin Cash chain tip (height, median time
// past and the last 11 block timestamps) to the watch face, for mainnet and
// optionally for chipnet.
//
// For each network it follows a Fulcrum server over the Electrum protocol, is
// told about each new block as it happens, and answers every request from
// memory. The phone app holds a stream open (/v1/stream) and is sent each new
// tip as it arrives.
package main

import (
	"context"
	"errors"
	"flag"
	"log"
	"net/http"
	"os/signal"
	"strconv"
	"sync/atomic"
	"syscall"
	"time"
)

var (
	headerJSON    = []string{"application/json"}
	headerNoStore = []string{"no-store"}
	bodyDown      = []byte("{\"error\":\"chain data unavailable\"}\n")
	bodyDisabled  = []byte("{\"error\":\"network not followed\"}\n")
)

// source is one followed network and where its latest snapshot is kept.
type source struct {
	net   *network
	store *store
}

type api struct {
	// sources are the followed networks, mainnet first.
	sources []*source
	// grace is how long the last snapshot is still served after the upstream
	// link drops. Past that, requests fail so the watch shows its data as old
	// instead of trusting a tip that may have moved.
	grace time.Duration
	// hub wakes the open streams when a tip changes.
	hub *hub
	// keepAlive is how often an idle stream is sent a comment line.
	keepAlive time.Duration
	// streams counts the open streams.
	streams atomic.Int32
	// closing is closed when the server shuts down, to end the streams.
	closing chan struct{}
}

// newAPI returns an api that follows no network yet.
func newAPI(grace, keepAlive time.Duration) *api {
	return &api{grace: grace, hub: newHub(), keepAlive: keepAlive, closing: make(chan struct{})}
}

// follow adds a network and returns the store its tips are to be published in.
func (a *api) follow(net *network, now time.Time) *store {
	st := newStore(now)
	st.changed = a.hub.wake
	a.sources = append(a.sources, &source{net: net, store: st})
	return st
}

func (a *api) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	switch r.URL.Path {
	case "/v1/tip", "/v1/mainnet/tip":
		a.serveTip(w, mainnet)
	case "/v1/chipnet/tip":
		a.serveTip(w, chipnet)
	case "/v1/tips":
		a.serveTips(w)
	case "/v1/stream":
		a.serveStream(w, r)
	case "/health":
		a.serveHealth(w)
	default:
		http.NotFound(w, r)
	}
}

func (a *api) source(net *network) *source {
	for _, s := range a.sources {
		if s.net == net {
			return s
		}
	}
	return nil
}

func writeJSON(w http.ResponseWriter, status int, body []byte) {
	h := w.Header()
	h["Content-Type"] = headerJSON
	h["Cache-Control"] = headerNoStore
	h["Content-Length"] = []string{strconv.Itoa(len(body))}
	w.WriteHeader(status)
	w.Write(body)
}

// serveTip answers with one network's tip.
func (a *api) serveTip(w http.ResponseWriter, net *network) {
	src := a.source(net)
	if src == nil {
		writeJSON(w, http.StatusNotFound, bodyDisabled)
		return
	}
	snap := src.store.current(a.grace)
	if snap == nil {
		writeJSON(w, http.StatusServiceUnavailable, bodyDown)
		return
	}
	writeJSON(w, http.StatusOK, snap.body)
}

// serveTips answers with the tip of every network that has one to serve, as
// {"mainnet":{...},"chipnet":{...}}. The watch apps use it to refresh both
// networks with a single request.
func (a *api) serveTips(w http.ResponseWriter) {
	body := a.tipsBody()
	if body == nil {
		writeJSON(w, http.StatusServiceUnavailable, bodyDown)
		return
	}
	writeJSON(w, http.StatusOK, body)
}

// tipsBody renders the tips of every network that has one to serve, on one
// line. It is nil when none has.
func (a *api) tipsBody() []byte {
	body := make([]byte, 0, 512)
	for _, src := range a.sources {
		snap := src.store.current(a.grace)
		if snap == nil {
			continue
		}
		if len(body) == 0 {
			body = append(body, '{')
		} else {
			body = append(body, ',')
		}
		body = strconv.AppendQuote(body, src.net.name)
		body = append(body, ':')
		body = append(body, snap.body[:len(snap.body)-1]...) // without its newline
	}
	if len(body) == 0 {
		return nil
	}
	return append(body, "}\n"...)
}

// serveHealth reports every followed network. It is healthy only when all of
// them have a tip to serve.
func (a *api) serveHealth(w http.ResponseWriter) {
	allOK := true
	var nets []byte
	for _, src := range a.sources {
		ok := src.store.current(a.grace) != nil
		allOK = allOK && ok
		nets = append(nets, ',')
		nets = strconv.AppendQuote(nets, src.net.name)
		nets = append(nets, `:{"ok":`...)
		nets = strconv.AppendBool(nets, ok)
		nets = append(nets, `,"upstream_connected":`...)
		nets = strconv.AppendBool(nets, src.store.downSince.Load() == 0)
		if snap := src.store.snap.Load(); snap != nil {
			nets = append(nets, `,"height":`...)
			nets = strconv.AppendInt(nets, int64(snap.height), 10)
			nets = append(nets, `,"mtp":`...)
			nets = strconv.AppendUint(nets, uint64(snap.mtp), 10)
			nets = append(nets, `,"updated_at":`...)
			nets = strconv.AppendInt(nets, snap.at.Unix(), 10)
		}
		nets = append(nets, '}')
	}
	body := strconv.AppendBool([]byte(`{"ok":`), allOK)
	body = append(body, nets...)
	body = append(body, "}\n"...)
	status := http.StatusOK
	if !allOK {
		status = http.StatusServiceUnavailable
	}
	writeJSON(w, status, body)
}

func main() {
	listen := flag.String("listen", ":8080", "HTTP listen address")
	fulcrum := flag.String("fulcrum", "127.0.0.1:50001", "mainnet Fulcrum address (Electrum protocol, plain TCP)")
	chipnetFulcrum := flag.String("chipnet-fulcrum", "", "chipnet Fulcrum address; empty to not follow chipnet")
	grace := flag.Duration("grace", 30*time.Second, "how long to keep serving after a Fulcrum link drops")
	keepAlive := flag.Duration("stream-keepalive", 30*time.Second, "how often an idle /v1/stream connection is sent a keep-alive line")
	flag.Parse()
	log.SetFlags(0) // journald adds the timestamps

	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer cancel()

	handler := newAPI(*grace, *keepAlive)
	follow := func(net *network, addr string) {
		st := handler.follow(net, time.Now())
		go (&follower{net: net, addr: addr, store: st}).run(ctx)
		log.Printf("following %s through fulcrum at %s", net.name, addr)
	}
	follow(mainnet, *fulcrum)
	if *chipnetFulcrum != "" {
		follow(chipnet, *chipnetFulcrum)
	}

	srv := &http.Server{
		Addr:              *listen,
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       90 * time.Second,
		MaxHeaderBytes:    8 << 10,
	}
	srv.RegisterOnShutdown(func() { close(handler.closing) })
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		srv.Shutdown(shutdown)
	}()

	log.Printf("listening on %s", *listen)
	if err := srv.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
