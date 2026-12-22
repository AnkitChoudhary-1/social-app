package main

import (
	"errors"
	"net/http/httptest"
	"testing"

	"social-app/backend/internal/social"
)

func TestParsePageQuery(t *testing.T) {
	tests := []struct {
		name       string
		query      string
		wantLimit  int
		wantCursor string
		wantErr    error
	}{
		{name: "defaults", query: "", wantLimit: social.DefaultPageSize},
		{name: "limit and cursor", query: "limit=7&cursor=abc", wantLimit: 7, wantCursor: "abc"},
		{name: "limit too high", query: "limit=51", wantErr: social.ErrInvalidLimit},
		{name: "limit not a number", query: "limit=ten", wantErr: social.ErrInvalidLimit},
		{name: "limit zero", query: "limit=0", wantErr: social.ErrInvalidLimit},
		{name: "malformed cursor escape", query: "cursor=%%%", wantErr: social.ErrInvalidCursor},
		{name: "encoded bad cursor", query: "cursor=%25%25%25", wantLimit: social.DefaultPageSize, wantCursor: "%%%"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			r := httptest.NewRequest("GET", "/v1/feed?"+tc.query, nil)
			limit, cursor, err := parsePageQuery(r)
			if !errors.Is(err, tc.wantErr) {
				t.Fatalf("parsePageQuery() error = %v, want %v", err, tc.wantErr)
			}
			if tc.wantErr != nil {
				return
			}
			if limit != tc.wantLimit || cursor != tc.wantCursor {
				t.Fatalf("parsePageQuery() = %d, %q; want %d, %q", limit, cursor, tc.wantLimit, tc.wantCursor)
			}
		})
	}
}
