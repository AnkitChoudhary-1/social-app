package push

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

// ErrInvalidToken indicates FCM permanently rejected a device token (404/UNREGISTERED).
var ErrInvalidToken = errors.New("invalid fcm token")

type serviceAccount struct {
	ProjectID   string `json:"project_id"`
	ClientEmail string `json:"client_email"`
	PrivateKey  string `json:"private_key"`
	TokenURI    string `json:"token_uri"`
}

// Client sends push notifications via Firebase Cloud Messaging HTTP v1 using
// only the Go standard library (RS256 service-account JWT exchange).
type Client struct {
	projectID   string
	clientEmail string
	privateKey  *rsa.PrivateKey
	tokenURI    string
	http        *http.Client

	mu          sync.Mutex
	accessToken string
	tokenExpiry time.Time
}

type Message struct {
	Token    string
	Title    string
	Body     string
	Data     map[string]string
	DataOnly bool
}

// NewFromEnv loads FCM credentials from FCM_CREDENTIALS_FILE (or returns nil, false, nil if unset).
func NewFromEnv() (*Client, bool, error) {
	path := strings.TrimSpace(os.Getenv("FCM_CREDENTIALS_FILE"))
	if path == "" {
		return nil, false, nil
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, false, fmt.Errorf("read fcm credentials: %w", err)
	}
	c, err := NewFromJSON(raw)
	if err != nil {
		return nil, false, err
	}
	return c, true, nil
}

func NewFromJSON(raw []byte) (*Client, error) {
	var sa serviceAccount
	if err := json.Unmarshal(raw, &sa); err != nil {
		return nil, fmt.Errorf("parse fcm credentials: %w", err)
	}
	if sa.ProjectID == "" || sa.ClientEmail == "" || sa.PrivateKey == "" {
		return nil, errors.New("incomplete fcm service account credentials")
	}
	block, _ := pem.Decode([]byte(sa.PrivateKey))
	if block == nil {
		return nil, errors.New("invalid fcm private key pem")
	}
	keyAny, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, fmt.Errorf("parse fcm private key: %w", err)
	}
	rsaKey, ok := keyAny.(*rsa.PrivateKey)
	if !ok {
		return nil, errors.New("fcm private key is not RSA")
	}
	tokenURI := sa.TokenURI
	if tokenURI == "" {
		tokenURI = "https://oauth2.googleapis.com/token"
	}
	return &Client{
		projectID:   sa.ProjectID,
		clientEmail: sa.ClientEmail,
		privateKey:  rsaKey,
		tokenURI:    tokenURI,
		http:        &http.Client{Timeout: 10 * time.Second},
	}, nil
}

func (c *Client) bearerToken(ctx context.Context) (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.accessToken != "" && time.Now().Add(2*time.Minute).Before(c.tokenExpiry) {
		return c.accessToken, nil
	}
	now := time.Now().Unix()
	header := base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"RS256","typ":"JWT"}`))
	claimsBytes, err := json.Marshal(map[string]any{
		"iss":   c.clientEmail,
		"scope": "https://www.googleapis.com/auth/firebase.messaging",
		"aud":   c.tokenURI,
		"iat":   now,
		"exp":   now + 3600,
	})
	if err != nil {
		return "", err
	}
	unsigned := header + "." + base64.RawURLEncoding.EncodeToString(claimsBytes)
	digest := sha256.Sum256([]byte(unsigned))
	sig, err := rsa.SignPKCS1v15(rand.Reader, c.privateKey, crypto.SHA256, digest[:])
	if err != nil {
		return "", fmt.Errorf("sign jwt: %w", err)
	}
	assertion := unsigned + "." + base64.RawURLEncoding.EncodeToString(sig)

	form := "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" + assertion
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.tokenURI, strings.NewReader(form))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := c.http.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<16))
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("fcm oauth failed: status %d", resp.StatusCode)
	}
	var out struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int64  `json:"expires_in"`
	}
	if err := json.Unmarshal(body, &out); err != nil || out.AccessToken == "" {
		return "", errors.New("invalid fcm oauth response")
	}
	c.accessToken = out.AccessToken
	ttl := out.ExpiresIn
	if ttl <= 0 {
		ttl = 3600
	}
	c.tokenExpiry = time.Now().Add(time.Duration(ttl) * time.Second)
	return c.accessToken, nil
}

func (c *Client) Send(ctx context.Context, msg Message) error {
	token, err := c.bearerToken(ctx)
	if err != nil {
		return err
	}
	message := map[string]any{
		"token": msg.Token,
		"data":  msg.Data,
	}
	if msg.DataOnly {
		message["android"] = map[string]any{
			"priority": "high",
		}
	} else {
		message["notification"] = map[string]string{
			"title": msg.Title,
			"body":  msg.Body,
		}
		message["android"] = map[string]any{
			"priority": "high",
			"notification": map[string]string{
				"channel_id": "zino_default",
			},
		}
	}
	payload := map[string]any{
		"message": message,
	}
	raw, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	endpoint := "https://fcm.googleapis.com/v1/projects/" + c.projectID + "/messages:send"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<16))
	if resp.StatusCode == http.StatusNotFound || bytes.Contains(body, []byte("UNREGISTERED")) {
		return ErrInvalidToken
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("fcm send failed: status %d", resp.StatusCode)
	}
	return nil
}
