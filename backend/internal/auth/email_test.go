package auth

import "testing"

func TestEnvelopeSender(t *testing.T) {
	cases := map[string]string{
		"noreply@example.com":              "noreply@example.com",
		"Social App <noreply@example.com>": "noreply@example.com",
		"  <noreply@example.com> ":         "noreply@example.com",
	}
	for input, want := range cases {
		if got := envelopeSender(input); got != want {
			t.Fatalf("envelopeSender(%q) = %q, want %q", input, got, want)
		}
	}
}
