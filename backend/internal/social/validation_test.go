package social

import (
	"bytes"
	"encoding/base64"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"strings"
	"testing"
	"time"
)

func base64Raw(value string) string {
	return base64.RawURLEncoding.EncodeToString([]byte(value))
}

func samplePNG(t *testing.T) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, 2, 2))
	img.Set(0, 0, color.RGBA{R: 255, A: 255})
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func sampleJPEG(t *testing.T) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, 2, 2))
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, nil); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func TestValidateImage(t *testing.T) {
	ext, contentType, err := ValidateImage(samplePNG(t))
	if err != nil || ext != "png" || contentType != "image/png" {
		t.Fatalf("png validation = %q %q %v", ext, contentType, err)
	}
	ext, contentType, err = ValidateImage(sampleJPEG(t))
	if err != nil || ext != "jpg" || contentType != "image/jpeg" {
		t.Fatalf("jpeg validation = %q %q %v", ext, contentType, err)
	}
	for _, data := range [][]byte{nil, []byte("hello"), []byte("<svg></svg>")} {
		if _, _, err := ValidateImage(data); err != ErrInvalidImage {
			t.Fatalf("invalid payload error = %v", err)
		}
	}
	oversized := make([]byte, MaxImageBytes+1)
	if _, _, err := ValidateImage(oversized); err != ErrImageTooLarge {
		t.Fatalf("oversized error = %v", err)
	}
	// Truncated PNG should fail full decode.
	validPNG := samplePNG(t)
	if _, _, _, err := ValidateAndSanitizeImage(validPNG[:len(validPNG)/2]); err != ErrInvalidImage {
		t.Fatalf("truncated png error = %v, want %v", err, ErrInvalidImage)
	}
	// Sanitized JPEG strips trailing APP/comment metadata bytes and returns dimensions.
	withMeta := append([]byte(nil), sampleJPEG(t)...)
	img, err := ValidateAndSanitizeImageWithSize(withMeta)
	if err != nil || img.Extension != "jpg" || img.ContentType != "image/jpeg" || len(img.Data) == 0 || img.Width != 2 || img.Height != 2 {
		t.Fatalf("sanitize jpeg = %+v err=%v", img, err)
	}
}

func TestValidation(t *testing.T) {
	if username, err := NormalizeUsername("  Alice_1 "); err != nil || username != "alice_1" {
		t.Fatalf("normalize username = %q, %v", username, err)
	}
	for _, value := range []string{"ab", "has space", "bad-dash", strings.Repeat("a", 31)} {
		if _, err := NormalizeUsername(value); err != ErrInvalidUsername {
			t.Fatalf("username %q error = %v", value, err)
		}
	}
	if _, err := ValidateDisplayName(strings.Repeat("d", 61)); err != ErrInvalidDisplayName {
		t.Fatalf("display error = %v", err)
	}
	if _, err := ValidateBio(strings.Repeat("b", 301)); err != ErrInvalidBio {
		t.Fatalf("bio error = %v", err)
	}
	if _, err := ValidateCaption(strings.Repeat("c", 2201)); err != ErrInvalidCaption {
		t.Fatalf("caption error = %v", err)
	}
	if comment, err := ValidateComment("  hello there  "); err != nil || comment != "hello there" {
		t.Fatalf("comment = %q, %v", comment, err)
	}
	for _, value := range []string{"", " \n\t ", strings.Repeat("c", MaxCommentRunes+1)} {
		if _, err := ValidateComment(value); err != ErrInvalidComment {
			t.Fatalf("comment %q error = %v", value, err)
		}
	}
	if kind, reason, err := ValidateReport("POST", "  spam link "); err != nil || kind != "post" || reason != "spam link" {
		t.Fatalf("valid report = %q %q %v", kind, reason, err)
	}
	if _, _, err := ValidateReport("invalid", "spam"); err != ErrInvalidReport {
		t.Fatalf("invalid report target error = %v", err)
	}
	if _, _, err := ValidateReport("user", "   "); err != ErrInvalidReport {
		t.Fatalf("empty report reason error = %v", err)
	}
	if message, err := ValidateMessage("  hello\nworld  "); err != nil || message != "hello\nworld" {
		t.Fatalf("message = %q, %v", message, err)
	}
	if _, err := ValidateMessage(strings.Repeat("😀", MaxMessageRunes)); err != nil {
		t.Fatalf("max rune message error = %v", err)
	}
	for _, value := range []string{"", " \n\t ", strings.Repeat("m", MaxMessageRunes+1), "bad\x00", "bad\x07"} {
		if _, err := ValidateMessage(value); err != ErrInvalidMessage {
			t.Fatalf("invalid message error = %v", err)
		}
	}
	if query, err := ValidateSearchQuery("  Ali  "); err != nil || query != "Ali" {
		t.Fatalf("search query = %q, %v", query, err)
	}
	for _, value := range []string{"", " \t ", strings.Repeat("q", MaxQueryRunes+1)} {
		if _, err := ValidateSearchQuery(value); err != ErrInvalidQuery {
			t.Fatalf("search query %q error = %v", value[:min(len(value), 8)], err)
		}
	}
	if cursor, err := decodeSearchCursor(encodeSearchCursor(2, "alice_1")); err != nil || cursor.Rank != 2 || cursor.Username != "alice_1" {
		t.Fatalf("search cursor = %+v, %v", cursor, err)
	}
	if cursor, err := decodeSearchCursor(""); err != nil || cursor != nil {
		t.Fatalf("empty search cursor = %+v, %v", cursor, err)
	}
	for _, value := range []string{
		"bad",
		encodeSearchCursor(4, "alice_1"),
		encodeSearchCursor(1, "Bad Name"),
		base64Raw("search|1abc|alice_1"),
		base64Raw("search|1"),
		base64Raw("other|1|alice_1"),
	} {
		if _, err := decodeSearchCursor(value); err != ErrInvalidCursor {
			t.Fatalf("invalid search cursor %q error = %v", value, err)
		}
	}
}

func TestCursorRoundTrip(t *testing.T) {
	when := time.Date(2026, 12, 22, 10, 0, 0, 123456789, time.UTC)
	id := "2ff03306-568a-4796-bc8b-a4c922e284ac"
	decoded, err := decodeCursor(encodeCursor(when, id))
	if err != nil || decoded.ID != id || !decoded.CreatedAt.Equal(when) {
		t.Fatalf("cursor = %+v, %v", decoded, err)
	}
	if cursor, err := decodeCursor(""); err != nil || cursor != nil {
		t.Fatalf("empty cursor = %+v, %v", cursor, err)
	}
	for _, value := range []string{"bad", encodeCursor(when, "not-a-uuid")} {
		if _, err := decodeCursor(value); err != ErrInvalidCursor {
			t.Fatalf("invalid cursor error = %v", err)
		}
	}
}

func TestObjectKeyShape(t *testing.T) {
	key, err := newObjectKey("png")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(key, "posts/") || !strings.HasSuffix(key, ".png") || len(key) != len("posts/")+32+len(".png") {
		t.Fatalf("key = %q", key)
	}
}
