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
	ln    net.Listener
	mu    sync.Mutex
	times []uint32 // times[h] is the timestamp of block h
	conn  net.Conn
}

func newFakeFulcrum(t *testing.T, blocks int) *fakeFulcrum {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeFulcrum{ln: ln}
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
	go (&follower{addr: fake.ln.Addr().String(), store: st}).run(ctx)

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
	go (&follower{addr: fake.ln.Addr().String(), store: st}).run(ctx)
	waitFor(t, "snapshot", func() bool { return st.snap.Load() != nil })
	if s := st.snap.Load(); s.height != 3 || s.mtp != 1_000_000+2*600 {
		t.Errorf("got height %d mtp %d", s.height, s.mtp)
	}
}

func TestTipEndpoint(t *testing.T) {
	st := newStore(time.Now())
	handler := &api{store: st, grace: 30 * time.Second}
	get := func(path string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
		return rec
	}

	if rec := get("/v1/tip"); rec.Code != http.StatusServiceUnavailable {
		t.Errorf("before any data: status %d, want 503", rec.Code)
	}

	var headers []byte
	for h := 0; h < 11; h++ {
		headers = append(headers, testHeader(h, uint32(5000+h))...)
	}
	snap, _ := newSnapshot(10, headers, time.Now())
	st.publish(snap)

	rec := get("/v1/tip")
	if rec.Code != http.StatusOK || rec.Body.String() != string(snap.body) {
		t.Errorf("with data: status %d body %q", rec.Code, rec.Body.String())
	}
	if ct := rec.Header().Get("Content-Type"); ct != "application/json" {
		t.Errorf("content type %q", ct)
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
