package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"sync/atomic"
	"time"
)

const (
	headerSize = 80 // bytes in a block header
	timeOffset = 68 // offset of the little-endian uint32 timestamp
	mtpSpan    = 11 // blocks whose median timestamp is the MTP
)

// network is one chain the backend can follow.
type network struct {
	name string
	// genesis is the hash of block 0, checked so that a server for another
	// chain is never served under this name. Chipnet shares its genesis block
	// with testnet4.
	genesis string
}

var (
	mainnet = &network{
		name:    "mainnet",
		genesis: "000000000019d6689c085ae165831e934ff763ae46a2a6c172b3f1b60a8ce26f",
	}
	chipnet = &network{
		name:    "chipnet",
		genesis: "000000001dd410c49a788668ce26751718cc797474d3152a5fc073dd44fd9f7b",
	}
)

// snapshot is one chain tip, with the response body already rendered so a
// request only has to copy bytes.
type snapshot struct {
	height int
	mtp    uint32
	body   []byte
	at     time.Time
}

// newSnapshot builds a snapshot from the concatenated raw headers of the
// last blocks up to and including the tip, oldest first.
func newSnapshot(tipHeight int, headers []byte, now time.Time) (*snapshot, error) {
	if len(headers) == 0 || len(headers)%headerSize != 0 {
		return nil, fmt.Errorf("headers are %d bytes, not a multiple of %d", len(headers), headerSize)
	}
	n := len(headers) / headerSize
	if n > mtpSpan {
		return nil, errors.New("more headers than the MTP span")
	}
	times := make([]uint32, n)
	for i := range times {
		times[i] = binary.LittleEndian.Uint32(headers[i*headerSize+timeOffset:])
	}
	sorted := slices.Clone(times)
	slices.Sort(sorted)
	mtp := sorted[n/2]

	body := make([]byte, 0, 192)
	body = append(body, `{"height":`...)
	body = strconv.AppendInt(body, int64(tipHeight), 10)
	body = append(body, `,"mtp":`...)
	body = strconv.AppendUint(body, uint64(mtp), 10)
	body = append(body, `,"times":[`...)
	for i, t := range times {
		if i > 0 {
			body = append(body, ',')
		}
		body = strconv.AppendUint(body, uint64(t), 10)
	}
	body = append(body, "]}\n"...)
	return &snapshot{height: tipHeight, mtp: mtp, body: body, at: now}, nil
}

// store holds the latest snapshot in memory. Readers never block.
type store struct {
	snap atomic.Pointer[snapshot]
	// downSince is the Unix time the upstream link was lost, 0 while it is up.
	downSince atomic.Int64
	// changed, if set, is called after each new snapshot.
	changed func()
}

func newStore(now time.Time) *store {
	s := &store{}
	s.downSince.Store(now.Unix())
	return s
}

func (s *store) publish(snap *snapshot) {
	s.snap.Store(snap)
	s.downSince.Store(0)
	if s.changed != nil {
		s.changed()
	}
}

func (s *store) markDown(now time.Time) {
	s.downSince.CompareAndSwap(0, now.Unix())
}

// current returns the snapshot to serve, or nil when there is none or the
// upstream link has been down longer than grace, so the data may be stale.
func (s *store) current(grace time.Duration) *snapshot {
	snap := s.snap.Load()
	if snap == nil {
		return nil
	}
	if down := s.downSince.Load(); down != 0 && time.Now().Unix()-down > int64(grace/time.Second) {
		return nil
	}
	return snap
}
