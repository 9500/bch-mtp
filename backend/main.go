// bch-mtp-backend serves the Bitcoin Cash chain tip (height, median time
// past, and the last 11 block timestamps) to the watch face.
//
// It follows a Fulcrum server over the Electrum protocol, is told about each
// new block as it happens, and answers every request from memory.
package main

import (
	"context"
	"errors"
	"flag"
	"log"
	"net/http"
	"os/signal"
	"strconv"
	"syscall"
	"time"
)

var (
	headerJSON    = []string{"application/json"}
	headerNoStore = []string{"no-store"}
	bodyDown      = []byte("{\"error\":\"chain data unavailable\"}\n")
)

type api struct {
	store *store
	// grace is how long the last snapshot is still served after the upstream
	// link drops. Past that, requests fail so the watch shows its data as old
	// instead of trusting a tip that may have moved.
	grace time.Duration
}

func (a *api) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	switch r.URL.Path {
	case "/v1/tip":
		a.serveTip(w)
	case "/health":
		a.serveHealth(w)
	default:
		http.NotFound(w, r)
	}
}

func (a *api) serveTip(w http.ResponseWriter) {
	h := w.Header()
	h["Content-Type"] = headerJSON
	h["Cache-Control"] = headerNoStore
	snap := a.store.current(a.grace)
	if snap == nil {
		h["Content-Length"] = []string{strconv.Itoa(len(bodyDown))}
		w.WriteHeader(http.StatusServiceUnavailable)
		w.Write(bodyDown)
		return
	}
	h["Content-Length"] = []string{strconv.Itoa(len(snap.body))}
	w.Write(snap.body)
}

func (a *api) serveHealth(w http.ResponseWriter) {
	h := w.Header()
	h["Content-Type"] = headerJSON
	h["Cache-Control"] = headerNoStore
	body := []byte(`{"ok":false`)
	status := http.StatusServiceUnavailable
	if a.store.current(a.grace) != nil {
		body = []byte(`{"ok":true`)
		status = http.StatusOK
	}
	body = append(body, `,"upstream_connected":`...)
	body = strconv.AppendBool(body, a.store.downSince.Load() == 0)
	if snap := a.store.snap.Load(); snap != nil {
		body = append(body, `,"height":`...)
		body = strconv.AppendInt(body, int64(snap.height), 10)
		body = append(body, `,"mtp":`...)
		body = strconv.AppendUint(body, uint64(snap.mtp), 10)
		body = append(body, `,"updated_at":`...)
		body = strconv.AppendInt(body, snap.at.Unix(), 10)
	}
	body = append(body, "}\n"...)
	w.WriteHeader(status)
	w.Write(body)
}

func main() {
	listen := flag.String("listen", ":8080", "HTTP listen address")
	fulcrum := flag.String("fulcrum", "127.0.0.1:50001", "Fulcrum address (Electrum protocol, plain TCP)")
	grace := flag.Duration("grace", 30*time.Second, "how long to keep serving after the Fulcrum link drops")
	flag.Parse()
	log.SetFlags(0) // journald adds the timestamps

	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer cancel()

	st := newStore(time.Now())
	go (&follower{addr: *fulcrum, store: st}).run(ctx)

	srv := &http.Server{
		Addr:              *listen,
		Handler:           &api{store: st, grace: *grace},
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       90 * time.Second,
		MaxHeaderBytes:    8 << 10,
	}
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		srv.Shutdown(shutdown)
	}()

	log.Printf("listening on %s, following fulcrum at %s", *listen, *fulcrum)
	if err := srv.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
