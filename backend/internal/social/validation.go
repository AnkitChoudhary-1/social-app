package social

import (
	"bytes"
	"errors"
	"image"
	_ "image/jpeg"
	_ "image/png"
	"net/http"
	"regexp"
	"strings"
	"unicode/utf8"
)

const (
	MaxImageBytes   = 5 << 20
	maxImageSide    = 12000
	maxImagePixels  = 50_000_000
	MaxCaptionRunes = 2200
	MaxCommentRunes = 1000
	MaxDisplayRunes = 60
	MaxBioRunes     = 300
	MaxQueryRunes   = 50
)

var (
	ErrNotFound           = errors.New("not found")
	ErrUsernameTaken      = errors.New("username taken")
	ErrCannotFollowSelf   = errors.New("cannot follow self")
	ErrMediaNotConfigured = errors.New("media not configured")
	ErrInvalidCursor      = errors.New("invalid cursor")
	ErrInvalidLimit       = errors.New("invalid limit")
	ErrInvalidUsername    = errors.New("invalid username")
	ErrInvalidDisplayName = errors.New("invalid display name")
	ErrInvalidBio         = errors.New("invalid bio")
	ErrInvalidCaption     = errors.New("invalid caption")
	ErrInvalidComment     = errors.New("invalid comment")
	ErrInvalidQuery       = errors.New("invalid query")
	ErrInvalidImage       = errors.New("invalid image")
	ErrImageTooLarge      = errors.New("image too large")
)

var usernamePattern = regexp.MustCompile(`^[a-z0-9_]{3,30}$`)

func NormalizeUsername(raw string) (string, error) {
	username := strings.ToLower(strings.TrimSpace(raw))
	if !usernamePattern.MatchString(username) {
		return "", ErrInvalidUsername
	}
	return username, nil
}

func ValidateDisplayName(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	if utf8.RuneCountInString(value) > MaxDisplayRunes {
		return "", ErrInvalidDisplayName
	}
	return value, nil
}

func ValidateBio(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	if utf8.RuneCountInString(value) > MaxBioRunes {
		return "", ErrInvalidBio
	}
	return value, nil
}

func ValidateCaption(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	if utf8.RuneCountInString(value) > MaxCaptionRunes {
		return "", ErrInvalidCaption
	}
	return value, nil
}

func ValidateComment(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	count := utf8.RuneCountInString(value)
	if count < 1 || count > MaxCommentRunes {
		return "", ErrInvalidComment
	}
	return value, nil
}

func ValidateSearchQuery(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	count := utf8.RuneCountInString(value)
	if count < 1 || count > MaxQueryRunes {
		return "", ErrInvalidQuery
	}
	return value, nil
}

// ValidateImage accepts only JPEG and PNG payloads, verifies the header by
// decoding the image configuration, and limits dimensions to prevent abuse.
func ValidateImage(data []byte) (extension, contentType string, err error) {
	if len(data) == 0 {
		return "", "", ErrInvalidImage
	}
	if len(data) > MaxImageBytes {
		return "", "", ErrImageTooLarge
	}
	contentType = http.DetectContentType(data)
	switch contentType {
	case "image/jpeg":
		extension = "jpg"
	case "image/png":
		extension = "png"
	default:
		return "", "", ErrInvalidImage
	}
	config, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || config.Width <= 0 || config.Height <= 0 || config.Width > maxImageSide || config.Height > maxImageSide {
		return "", "", ErrInvalidImage
	}
	if int64(config.Width)*int64(config.Height) > maxImagePixels {
		return "", "", ErrInvalidImage
	}
	if (contentType == "image/jpeg" && format != "jpeg") || (contentType == "image/png" && format != "png") {
		return "", "", ErrInvalidImage
	}
	return extension, contentType, nil
}
