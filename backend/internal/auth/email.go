package auth

import (
	"bytes"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	netmail "net/mail"
	"net/smtp"
	"time"
)

type Mailer struct{ APIKey, Host, Port, Username, Password, From string }

func (m Mailer) Ready() bool {
	return (m.APIKey != "" && m.From != "") || (m.Host != "" && m.Port != "" && m.From != "")
}

func (m Mailer) SendVerification(email, token string) error {
	return m.send(email, token, "Verify your Social App email", "Verify email", "24 hours")
}

func (m Mailer) SendReset(email, token string) error {
	return m.send(email, token, "Reset your Social App password", "Reset password", "30 minutes")
}

func (m Mailer) send(email, token, subject, screen, lifetime string) error {
	if !m.Ready() {
		return fmt.Errorf("email delivery is not configured")
	}
	email, err := NormalizeEmail(email)
	if err != nil {
		return err
	}
	message := "Paste this code into Social App under " + screen + ". It expires in " + lifetime + ":\r\n\r\n" + token + "\r\n\r\nIf you did not request this, ignore this email. Never share this code.\r\n"
	if m.APIKey != "" {
		return m.sendResend(email, subject, message)
	}
	body := "From: " + m.From + "\r\n" +
		"To: " + email + "\r\n" +
		"Subject: " + subject + "\r\n" +
		"Content-Type: text/plain; charset=UTF-8\r\n\r\n" + message
	conn, err := net.DialTimeout("tcp", net.JoinHostPort(m.Host, m.Port), 3*time.Second)
	if err != nil {
		return err
	}
	defer conn.Close()
	if err = conn.SetDeadline(time.Now().Add(6 * time.Second)); err != nil {
		return err
	}
	c, err := smtp.NewClient(conn, m.Host)
	if err != nil {
		return err
	}
	defer c.Close()
	if err = c.StartTLS(&tls.Config{ServerName: m.Host, MinVersion: tls.VersionTLS12}); err != nil {
		return err
	}
	if m.Username != "" {
		if err = c.Auth(smtp.PlainAuth("", m.Username, m.Password, m.Host)); err != nil {
			return err
		}
	}
	if err = c.Mail(envelopeSender(m.From)); err != nil {
		return err
	}
	if err = c.Rcpt(email); err != nil {
		return err
	}
	w, err := c.Data()
	if err != nil {
		return err
	}
	if _, err = w.Write([]byte(body)); err != nil {
		return err
	}
	return w.Close()
}

func envelopeSender(from string) string {
	if address, err := netmail.ParseAddress(from); err == nil {
		return address.Address
	}
	return from
}

func (m Mailer) sendResend(to, subject, text string) error {
	payload, err := json.Marshal(map[string]any{"from": m.From, "to": []string{to}, "subject": subject, "text": text})
	if err != nil {
		return err
	}
	request, err := http.NewRequest(http.MethodPost, "https://api.resend.com/emails", bytes.NewReader(payload))
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "Bearer "+m.APIKey)
	request.Header.Set("Content-Type", "application/json")
	response, err := (&http.Client{Timeout: 8 * time.Second}).Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		return fmt.Errorf("email provider returned status %d", response.StatusCode)
	}
	return nil
}
