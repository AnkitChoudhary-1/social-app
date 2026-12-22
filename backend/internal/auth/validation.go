package auth

import (
	"fmt"
	"net/mail"
	"strings"
	"unicode/utf8"
)

const maxPasswordRunes = 1024

func NormalizeEmail(raw string) (string, error) {
	email := strings.ToLower(strings.TrimSpace(raw))
	parsed, err := mail.ParseAddress(email)
	if err != nil || parsed.Address != email || len(email) > 320 {
		return "", fmt.Errorf("invalid email")
	}
	return email, nil
}

func ValidatePassword(password string) error {
	runes := utf8.RuneCountInString(password)
	if runes < 12 || runes > maxPasswordRunes {
		return fmt.Errorf("password must contain between 12 and %d characters", maxPasswordRunes)
	}
	return nil
}
