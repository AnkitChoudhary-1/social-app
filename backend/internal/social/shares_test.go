package social

import (
	"bytes"
	"testing"
)

func TestShareTokenIsOpaqueUniqueAndHashed(t *testing.T) {
	raw1, hash1, err := newShareToken()
	if err != nil {
		t.Fatal(err)
	}
	raw2, hash2, err := newShareToken()
	if err != nil {
		t.Fatal(err)
	}
	if len(raw1) < 40 || raw1 == raw2 {
		t.Fatalf("unexpected share tokens: len=%d equal=%v", len(raw1), raw1 == raw2)
	}
	if bytes.Equal(hash1, hash2) || len(hash1) != 32 {
		t.Fatalf("unexpected share token hashes: len=%d equal=%v", len(hash1), bytes.Equal(hash1, hash2))
	}
	if !bytes.Equal(hashShareToken(raw1), hash1) {
		t.Fatal("hashShareToken is not deterministic")
	}
}
