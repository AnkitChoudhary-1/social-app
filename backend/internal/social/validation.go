package social

import (
	"bytes"
	"errors"
	"image"
	"image/jpeg"
	"image/png"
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
	MaxMessageRunes = 2000
	MaxDisplayRunes = 60
	MaxBioRunes     = 300
	MaxQueryRunes   = 50
	MaxReportRunes  = 500
)

var (
	ErrNotFound           = errors.New("not found")
	ErrUsernameTaken      = errors.New("username taken")
	ErrCannotFollowSelf   = errors.New("cannot follow self")
	ErrCannotBlockSelf    = errors.New("cannot block self")
	ErrMediaNotConfigured = errors.New("media not configured")
	ErrInvalidCursor      = errors.New("invalid cursor")
	ErrInvalidLimit       = errors.New("invalid limit")
	ErrInvalidUsername    = errors.New("invalid username")
	ErrInvalidDisplayName = errors.New("invalid display name")
	ErrInvalidBio         = errors.New("invalid bio")
	ErrInvalidCaption     = errors.New("invalid caption")
	ErrInvalidComment     = errors.New("invalid comment")
	ErrInvalidMessage     = errors.New("invalid message")
	ErrCannotMessageSelf  = errors.New("cannot message self")
	ErrInvalidQuery       = errors.New("invalid query")
	ErrInvalidReport      = errors.New("invalid report")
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

func ValidateMessage(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	count := utf8.RuneCountInString(value)
	if count < 1 || count > MaxMessageRunes {
		return "", ErrInvalidMessage
	}
	for _, r := range value {
		if r == 0 || (r < 0x20 && r != '\n' && r != '\r' && r != '\t') || r == 0x7f {
			return "", ErrInvalidMessage
		}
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

func ValidateReport(targetType, rawReason string) (string, string, error) {
	kind := strings.ToLower(strings.TrimSpace(targetType))
	if kind != "user" && kind != "post" && kind != "comment" {
		return "", "", ErrInvalidReport
	}
	reason := strings.TrimSpace(rawReason)
	count := utf8.RuneCountInString(reason)
	if count < 1 || count > MaxReportRunes {
		return "", "", ErrInvalidReport
	}
	return kind, reason, nil
}

// ValidateImage accepts only JPEG and PNG payloads, verifies the header by
// decoding the image configuration, and limits dimensions to prevent abuse.
func ValidateImage(data []byte) (extension, contentType string, err error) {
	extension, contentType, _, err = ValidateAndSanitizeImage(data)
	return extension, contentType, err
}

// ValidateAndSanitizeImage validates the image header and dimensions, performs
// a full decode to reject truncated/corrupt payloads, and re-encodes the image
// without EXIF/GPS/text metadata before storage.
func ValidateAndSanitizeImage(data []byte) (extension, contentType string, sanitized []byte, err error) {
	if len(data) == 0 {
		return "", "", nil, ErrInvalidImage
	}
	if len(data) > MaxImageBytes {
		return "", "", nil, ErrImageTooLarge
	}
	contentType = http.DetectContentType(data)
	switch contentType {
	case "image/jpeg":
		extension = "jpg"
	case "image/png":
		extension = "png"
	default:
		return "", "", nil, ErrInvalidImage
	}
	config, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil || config.Width <= 0 || config.Height <= 0 || config.Width > maxImageSide || config.Height > maxImageSide {
		return "", "", nil, ErrInvalidImage
	}
	if int64(config.Width)*int64(config.Height) > maxImagePixels {
		return "", "", nil, ErrInvalidImage
	}
	if (contentType == "image/jpeg" && format != "jpeg") || (contentType == "image/png" && format != "png") {
		return "", "", nil, ErrInvalidImage
	}
	decoded, decodedFormat, err := image.Decode(bytes.NewReader(data))
	if err != nil || decodedFormat != format {
		return "", "", nil, ErrInvalidImage
	}
	var buf bytes.Buffer
	if format == "jpeg" {
		err = jpeg.Encode(&buf, decoded, &jpeg.Options{Quality: 88})
	} else {
		err = png.Encode(&buf, decoded)
	}
	if err != nil {
		return "", "", nil, ErrInvalidImage
	}
	return extension, contentType, buf.Bytes(), nil
}
