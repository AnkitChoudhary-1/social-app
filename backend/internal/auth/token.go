package auth

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"fmt"
)

// NewOpaqueToken creates a token suitable for a cookie or secure mobile
// storage. The raw value is returned once; only TokenHash belongs in storage.
func NewOpaqueToken(bytes int) (string, error) {
	if bytes < 32 || bytes > 128 {
		return "", fmt.Errorf("token size must be between 32 and 128 bytes")
	}
	raw := make([]byte, bytes)
	if _, err := rand.Read(raw); err != nil {
		return "", fmt.Errorf("generate token: %w", err)
	}
	return base64.RawURLEncoding.EncodeToString(raw), nil
}

func TokenHash(token string) []byte {
	digest := sha256.Sum256([]byte(token))
	return digest[:]
}
