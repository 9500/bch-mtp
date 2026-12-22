package main

import (
	"bufio"
	"context"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

func testHeader(height int, timestamp uint32) []byte {
	h := make([]byte, headerSize)
	binary.LittleEndian.PutUint32(h, uint32(height)) // makes each header unique
	binary.LittleEndian.PutUint32(h[timeOffset:], timestamp)
	return h
}

func TestSnapshotUsesMedianOfUnorderedTimestamps(t *testing.T) {
	// Block timestamps are not required to increase, so the median must come
	// from the sorted values, not from the middle block.
	times := []uint32{100, 900, 200, 800, 300, 700, 400, 650, 500, 600, 550}
	var headers []byte
	for i, ts := range times {
		headers = append(headers, testHeader(i, ts)...)
	}
	snap, err := newSnapshot(10, headers, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	if snap.mtp != 550 {
		t.Errorf("mtp = %d, want 550", snap.mtp)
	}
	want := `{"height":10,"mtp":550,"times":[100,900,200,800,300,700,400,650,500,600,550]}` + "\n"
	if string(snap.body) != want {
		t.Errorf("body = %s, want %s", snap.body, want)
	}
	var parsed struct {
		Height int
		Mtp    uint32
		Times  []uint32
	}
	if err := json.Unmarshal(snap.body, &parsed); err != nil || len(parsed.Times) != 11 {
		t.Errorf("body is not the expected JSON: %v", err)
	}
}

func TestSnapshotRejectsBadHeaders(t *testing.T) {
	if _, err := newSnapshot(1, make([]byte, 79), time.Now()); err == nil {
		t.Error("accepted a truncated header")
	}
	if _, err := newSnapshot(1, nil, time.Now()); err == nil {
		t.Error("accepted no headers")
	}
}

// fakeFulcrum speaks just enough of the Electrum protocol for the follower.
type fakeFulcrum struct {
	ln      net.Listener
	mu      sync.Mutex
	genesis string
	times   []uint32 // times[h] is the timestamp of block h
	conn    net.Conn
}

func newFakeFulcrum(t *testing.T, blocks int) *fakeFulcrum {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeFulcrum{ln: ln, genesis: mainnet.genesis}
	for h := 0; h < blocks; h++ {
		f.times = append(f.times, uint32(1_000_000+h*600))
	}
	t.Cleanup(func() { ln.Close(); f.drop() })
	go f.accept()
	return f
}

func (f *fakeFulcrum) accept() {
	for {
		conn, err := f.ln.Accept()
		if err != nil {
			return
		}
		f.mu.Lock()
		f.conn = conn
		f.mu.Unlock()
		go f.serve(conn)
	}
}

func (f *fakeFulcrum) tipJSON() string {
	h := len(f.times) - 1
	return fmt.Sprintf(`{"height":%d,"hex":"%s"}`, h, hex.EncodeToString(testHeader(h, f.times[h])))
}

func (f *fakeFulcrum) serve(conn net.Conn) {
	sc := bufio.NewScanner(conn)
	for sc.Scan() {
		var req struct {
			ID     uint64
			Method string
			Params []int
		}
		// server.version has string params; only the id and method matter there.
		json.Unmarshal(sc.Bytes(), &req)
		f.mu.Lock()
		result := "null"
		switch req.Method {
		case "server.features":
			result = fmt.Sprintf(`{"genesis_hash":"%s","protocol_max":"1.6"}`, f.genesis)
		case "blockchain.headers.subscribe":
			result = f.tipJSON()
		case "blockchain.block.headers":
			var raw []byte
			for h := req.Params[0]; h < req.Params[0]+req.Params[1]; h++ {
				raw = append(raw, testHeader(h, f.times[h])...)
			}
			result = fmt.Sprintf(`{"count":%d,"hex":"%s","max":2016}`, req.Params[1], hex.EncodeToString(raw))
		}
		fmt.Fprintf(conn, `{"id":%d,"jsonrpc":"2.0","result":%s}`+"\n", req.ID, result)
		f.mu.Unlock()
	}
}

// mine adds a block and announces it, like Fulcrum does on a new tip.
func (f *fakeFulcrum) mine() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.times = append(f.times, f.times[len(f.times)-1]+600)
	fmt.Fprintf(f.conn, `{"jsonrpc":"2.0","method":"blockchain.headers.subscribe","params":[%s]}`+"\n", f.tipJSON())
}

func (f *fakeFulcrum) drop() {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.conn != nil {
		f.conn.Close()
	}
}

func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func TestFollowerTracksTipNotificationsAndReconnects(t *testing.T) {
	fake := newFakeFulcrum(t, 21) // tip is height 20
	st := newStore(time.Now())
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go (&follower{net: mainnet, addr: fake.ln.Addr().String(), store: st}).run(ctx)

	height := func() int {
		if s := st.snap.Load(); s != nil {
			return s.height
		}
		return -1
	}

	waitFor(t, "first snapshot", func() bool { return height() == 20 })
	if got, want := st.snap.Load().mtp, uint32(1_000_000+15*600); got != want {
		t.Errorf("mtp at height 20 = %d, want %d (block 15)", got, want)
	}
	if st.downSince.Load() != 0 {
		t.Error("store still marked down after the first snapshot")
	}

	fake.mine()
	waitFor(t, "snapshot after a new block", func() bool { return height() == 21 })
	if got, want := st.snap.Load().mtp, uint32(1_000_000+16*600); got != want {
		t.Errorf("mtp at height 21 = %d, want %d (block 16)", got, want)
	}

	fake.drop()
	waitFor(t, "link marked down", func() bool { return st.downSince.Load() != 0 })
	fake.mu.Lock()
	fake.times = append(fake.times, fake.times[len(fake.times)-1]+600) // block found while disconnected
	fake.mu.Unlock()
	waitFor(t, "resync after reconnect", func() bool { return height() == 22 && st.downSince.Load() == 0 })
}

func TestFollowerHandlesShortChain(t *testing.T) {
	fake := newFakeFulcrum(t, 4) // heights 0..3: fewer than 11 blocks exist
	st := newStore(time.Now())
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go (&follower{net: mainnet, addr: fake.ln.Addr().String(), store: st}).run(ctx)
	waitFor(t, "snapshot", func() bool { return st.snap.Load() != nil })
	if s := st.snap.Load(); s.height != 3 || s.mtp != 1_000_000+2*600 {
		t.Errorf("got height %d mtp %d", s.height, s.mtp)
	}
}

func TestFollowerRefusesServerOnAnotherChain(t *testing.T) {
	fake := newFakeFulcrum(t, 21) // answers with the mainnet genesis block
	st := newStore(time.Now())
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	err := (&follower{net: chipnet, addr: fake.ln.Addr().String(), store: st}).session(ctx)
	if err == nil || !strings.Contains(err.Error(), "not on chipnet") {
		t.Errorf("session error = %v, want a wrong-chain error", err)
	}
	if st.snap.Load() != nil {
		t.Error("published a snapshot from a server on another chain")
	}
}

func testSnapshot(t *testing.T, height int, firstTime uint32) *snapshot {
	t.Helper()
	var headers []byte
	for h := 0; h < 11; h++ {
		headers = append(headers, testHeader(h, firstTime+uint32(h))...)
	}
	snap, err := newSnapshot(height, headers, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	return snap
}

func TestTipEndpoint(t *testing.T) {
	st := newStore(time.Now())
	handler := &api{sources: []*source{{net: mainnet, store: st}}, grace: 30 * time.Second}
	get := func(path string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
		return rec
	}

	if rec := get("/v1/tip"); rec.Code != http.StatusServiceUnavailable {
		t.Errorf("before any data: status %d, want 503", rec.Code)
	}
	if rec := get("/v1/tips"); rec.Code != http.StatusServiceUnavailable {
		t.Errorf("tips before any data: status %d, want 503", rec.Code)
	}

	snap := testSnapshot(t, 10, 5000)
	st.publish(snap)

	for _, path := range []string{"/v1/tip", "/v1/mainnet/tip"} {
		rec := get(path)
		if rec.Code != http.StatusOK || rec.Body.String() != string(snap.body) {
			t.Errorf("%s with data: status %d body %q", path, rec.Code, rec.Body.String())
		}
		if ct := rec.Header().Get("Content-Type"); ct != "application/json" {
			t.Errorf("%s content type %q", path, ct)
		}
	}
	if rec := get("/v1/chipnet/tip"); rec.Code != http.StatusNotFound {
		t.Errorf("chipnet when not followed: status %d, want 404", rec.Code)
	}

	// Link just dropped: still served. Down longer than the grace: refused.
	st.markDown(time.Now())
	if rec := get("/v1/tip"); rec.Code != http.StatusOK {
		t.Errorf("within grace: status %d, want 200", rec.Code)
	}
	st.downSince.Store(time.Now().Add(-time.Minute).Unix())
	if rec := get("/v1/tip"); rec.Code != http.StatusServiceUnavailable {
		t.Errorf("past grace: status %d, want 503", rec.Code)
	}
	if rec := get("/health"); rec.Code != http.StatusServiceUnavailable || !strings.Contains(rec.Body.String(), `"ok":false`) {
		t.Errorf("health past grace: %d %s", rec.Code, rec.Body.String())
	}

	if rec := get("/nope"); rec.Code != http.StatusNotFound {
		t.Errorf("unknown path: status %d, want 404", rec.Code)
	}
	post := httptest.NewRecorder()
	handler.ServeHTTP(post, httptest.NewRequest(http.MethodPost, "/v1/tip", nil))
	if post.Code != http.StatusMethodNotAllowed {
		t.Errorf("POST: status %d, want 405", post.Code)
	}
}

func TestTwoNetworks(t *testing.T) {
	main, chip := newStore(time.Now()), newStore(time.Now())
	handler := &api{sources: []*source{{net: mainnet, store: main}, {net: chipnet, store: chip}}, grace: 30 * time.Second}
	get := func(path string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
		return rec
	}
	type tip struct {
		Height int      `json:"height"`
		Mtp    uint32   `json:"mtp"`
		Times  []uint32 `json:"times"`
	}
	tips := func() map[string]tip {
		t.Helper()
		rec := get("/v1/tips")
		if rec.Code != http.StatusOK {
			t.Fatalf("tips: status %d", rec.Code)
		}
		var out map[string]tip
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("tips is not JSON: %v: %s", err, rec.Body.String())
		}
		return out
	}

	mainSnap := testSnapshot(t, 900_000, 1_700_000_000)
	main.publish(mainSnap)
	if rec := get("/v1/chipnet/tip"); rec.Code != http.StatusServiceUnavailable {
		t.Errorf("chipnet before its first tip: status %d, want 503", rec.Code)
	}
	if got := tips(); len(got) != 1 || got["mainnet"].Height != 900_000 {
		t.Errorf("tips with only mainnet up: %+v", got)
	}
	if rec := get("/health"); rec.Code != http.StatusServiceUnavailable {
		t.Errorf("health with chipnet down: status %d, want 503", rec.Code)
	}

	chipSnap := testSnapshot(t, 380_000, 1_795_000_000)
	chip.publish(chipSnap)
	if rec := get("/v1/chipnet/tip"); rec.Code != http.StatusOK || rec.Body.String() != string(chipSnap.body) {
		t.Errorf("chipnet tip: status %d body %q", rec.Code, rec.Body.String())
	}
	if rec := get("/v1/tip"); rec.Body.String() != string(mainSnap.body) {
		t.Errorf("/v1/tip is not mainnet: %q", rec.Body.String())
	}
	got := tips()
	if m, c := got["mainnet"], got["chipnet"]; len(got) != 2 ||
		m.Height != 900_000 || m.Mtp != 1_700_000_005 || len(m.Times) != 11 ||
		c.Height != 380_000 || c.Mtp != 1_795_000_005 || len(c.Times) != 11 {
		t.Errorf("tips with both up: %+v", got)
	}
	rec := get("/health")
	var health struct {
		OK      bool `json:"ok"`
		Chipnet struct {
			OK     bool `json:"ok"`
			Height int  `json:"height"`
		} `json:"chipnet"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &health); err != nil || rec.Code != http.StatusOK ||
		!health.OK || !health.Chipnet.OK || health.Chipnet.Height != 380_000 {
		t.Errorf("health with both up: %d %s (%v)", rec.Code, rec.Body.String(), err)
	}

	// Mainnet link down past the grace: chipnet is still served.
	main.downSince.Store(time.Now().Add(-time.Minute).Unix())
	if got := tips(); len(got) != 1 || got["chipnet"].Height != 380_000 {
		t.Errorf("tips with only chipnet up: %+v", got)
	}
}

// openStream starts a server with timeouts far shorter than the test takes,
// to show that a stream outlives them, and opens a stream on it. The returned
// function reads the next line that is not blank.
func openStream(t *testing.T, handler *api) (resp *http.Response, nextLine func() string) {
	t.Helper()
	srv := httptest.NewUnstartedServer(handler)
	srv.Config.ReadTimeout = 50 * time.Millisecond
	srv.Config.WriteTimeout = 50 * time.Millisecond
	srv.Config.RegisterOnShutdown(func() { close(handler.closing) })
	srv.Start()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	t.Cleanup(func() {
		cancel()
		srv.Close()
	})
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, srv.URL+"/v1/stream", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { resp.Body.Close() })
	lines := bufio.NewReader(resp.Body)
	return resp, func() string {
		t.Helper()
		for {
			line, err := lines.ReadString('\n')
			if err != nil {
				t.Fatalf("stream ended: %v", err)
			}
			if line = strings.TrimRight(line, "\n"); line != "" {
				return line
			}
		}
	}
}

func TestStreamSendsTipsAtOnceAndOnEachBlock(t *testing.T) {
	handler := newAPI(30*time.Second, 20*time.Millisecond)
	main := handler.follow(mainnet, time.Now())
	chip := handler.follow(chipnet, time.Now())
	main.publish(testSnapshot(t, 500, 1000))

	resp, nextLine := openStream(t, handler)
	if got := resp.Header.Get("Content-Type"); got != "text/event-stream" {
		t.Errorf("Content-Type = %q", got)
	}
	// nextEvent skips the keep-alive lines.
	nextEvent := func() map[string]struct{ Height int } {
		t.Helper()
		for {
			line := nextLine()
			if line == ": keep-alive" {
				continue
			}
			data, isData := strings.CutPrefix(line, "data: ")
			if !isData {
				t.Fatalf("unexpected line %q", line)
			}
			var tips map[string]struct{ Height int }
			if err := json.Unmarshal([]byte(data), &tips); err != nil {
				t.Fatalf("event %q: %v", data, err)
			}
			return tips
		}
	}

	if tips := nextEvent(); len(tips) != 1 || tips["mainnet"].Height != 500 {
		t.Errorf("first event = %v, want the mainnet tip at 500", tips)
	}
	// Well past the server's timeouts, the stream is still open.
	time.Sleep(150 * time.Millisecond)
	chip.publish(testSnapshot(t, 70, 2000))
	if tips := nextEvent(); len(tips) != 2 || tips["chipnet"].Height != 70 {
		t.Errorf("after a chipnet block: %v", tips)
	}
	main.publish(testSnapshot(t, 501, 1600))
	if tips := nextEvent(); tips["mainnet"].Height != 501 || tips["chipnet"].Height != 70 {
		t.Errorf("after a mainnet block: %v", tips)
	}
}

func TestStreamKeepsAliveAndReportsLostNetworks(t *testing.T) {
	handler := newAPI(30*time.Second, 20*time.Millisecond)
	main := handler.follow(mainnet, time.Now())

	_, nextLine := openStream(t, handler)
	if line := nextLine(); line != "data: {}" {
		t.Errorf("with no tip yet, first line = %q, want an empty event", line)
	}
	if line := nextLine(); line != ": keep-alive" {
		t.Errorf("while idle, got %q, want a keep-alive", line)
	}
	main.publish(testSnapshot(t, 500, 1000))
	for line := nextLine(); !strings.HasPrefix(line, `data: {"mainnet":`); line = nextLine() {
		if line != ": keep-alive" {
			t.Fatalf("unexpected line %q", line)
		}
	}
	// The upstream link has been down for longer than the grace period: the
	// tip is no longer vouched for, and the stream says so by itself.
	main.markDown(time.Now().Add(-time.Minute))
	for line := nextLine(); line != "data: {}"; line = nextLine() {
		if line != ": keep-alive" {
			t.Fatalf("unexpected line %q", line)
		}
	}
}

func TestStreamEndsWhenClientLeavesOrServerStops(t *testing.T) {
	handler := newAPI(30*time.Second, time.Hour)
	handler.follow(mainnet, time.Now())

	resp, nextLine := openStream(t, handler)
	nextLine()
	if n := handler.streams.Load(); n != 1 {
		t.Fatalf("open streams = %d, want 1", n)
	}
	resp.Body.Close()
	waitFor(t, "the stream to be released", func() bool { return handler.streams.Load() == 0 })

	// A stream still open when the server shuts down is ended by it.
	done := make(chan struct{})
	go func() {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/stream", nil))
		close(done)
	}()
	waitFor(t, "the stream to open", func() bool { return handler.streams.Load() == 1 })
	close(handler.closing)
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("stream still open after shutdown")
	}
}

func TestStreamRefusedWhenFull(t *testing.T) {
	handler := newAPI(30*time.Second, time.Hour)
	handler.follow(mainnet, time.Now())
	handler.streams.Store(maxStreams)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/stream", nil))
	if rec.Code != http.StatusServiceUnavailable {
		t.Errorf("status = %d, want 503", rec.Code)
	}
	if n := handler.streams.Load(); n != maxStreams {
		t.Errorf("open streams = %d after a refusal, want %d", n, maxStreams)
	}
}
