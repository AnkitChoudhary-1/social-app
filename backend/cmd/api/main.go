package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"golang.org/x/crypto/argon2"
	"social-app/backend/internal/auth"
	"social-app/backend/internal/db"
	"social-app/backend/internal/media"
	"social-app/backend/internal/push"
	"social-app/backend/internal/social"
)

const (
	accessLifetime  = 10 * time.Minute
	refreshLifetime = 30 * 24 * time.Hour
)

// version and commit are injected into release builds with -ldflags.
var (
	version = "dev"
	commit  = "unknown"
)

type server struct {
	logger     *slog.Logger
	auth       *auth.Service
	social     *social.Service
	events     *eventHub
	push       *push.Client
	mailer     auth.Mailer
	trustProxy bool
}

type credentials struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

type apiError struct {
	Error string `json:"error"`
}

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	s := &server{logger: logger, events: newEventHub(), trustProxy: os.Getenv("TRUST_PROXY") == "1"}
	if fcm, ok, err := push.NewFromEnv(); err != nil {
		logger.Error("fcm configuration invalid", "error", err)
		os.Exit(1)
	} else if ok {
		s.push = fcm
		logger.Info("fcm push notifications enabled")
	} else {
		logger.Warn("fcm not configured; off-app push notifications disabled")
	}
	resendKey := os.Getenv("RESEND_API_KEY")
	from := os.Getenv("RESEND_FROM")
	if resendKey == "" {
		from = os.Getenv("SMTP_FROM")
	}
	s.mailer = auth.Mailer{APIKey: resendKey, From: from, Host: os.Getenv("SMTP_HOST"), Port: os.Getenv("SMTP_PORT"), Username: os.Getenv("SMTP_USERNAME"), Password: os.Getenv("SMTP_PASSWORD")}
	if os.Getenv("DATABASE_URL") != "" {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		pool, err := db.Open(ctx)
		cancel()
		if err != nil {
			logger.Error("database unavailable")
			os.Exit(1)
		}
		migrationDir := os.Getenv("MIGRATIONS_DIR")
		if migrationDir == "" {
			migrationDir = "migrations"
		}
		ctx, cancel = context.WithTimeout(context.Background(), 30*time.Second)
		if err = db.Migrate(ctx, pool, migrationDir); err != nil {
			cancel()
			pool.Close()
			logger.Error("migration failed")
			os.Exit(1)
		}
		cancel()
		s.auth = &auth.Service{DB: pool}
		s.social = &social.Service{DB: pool, Log: logger}
		mediaCtx, mediaCancel := context.WithTimeout(context.Background(), 10*time.Second)
		mediaStore, configured, mediaErr := media.NewU3FromEnv(mediaCtx)
		mediaCancel()
		if mediaErr != nil {
			pool.Close()
			logger.Error("media storage unavailable")
			os.Exit(1)
		}
		if configured {
			s.social.Media = mediaStore
		} else {
			logger.Warn("media storage not configured; posting images is disabled")
		}
		defer pool.Close()
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.health)
	mux.HandleFunc("GET /version", s.versionInfo)
	mux.HandleFunc("POST /v1/auth/signup", s.signup)
	mux.HandleFunc("POST /v1/auth/login", s.login)
	mux.HandleFunc("POST /v1/auth/refresh", s.refresh)
	mux.HandleFunc("POST /v1/auth/logout", s.logout)
	mux.HandleFunc("POST /v1/auth/password-reset/request", s.resetRequest)
	mux.HandleFunc("POST /v1/auth/password-reset/complete", s.resetComplete)
	mux.HandleFunc("GET /v1/auth/sessions", s.sessions)
	mux.HandleFunc("DELETE /v1/auth/sessions/{id}", s.revokeSession)
	mux.HandleFunc("POST /v1/auth/logout-all", s.logoutAll)
	mux.HandleFunc("POST /v1/auth/verify-email", s.verifyEmail)
	mux.HandleFunc("GET /v1/me", s.me)
	mux.HandleFunc("PATCH /v1/me", s.updateMe)
	mux.HandleFunc("PUT /v1/me/avatar", s.uploadAvatar)
	mux.HandleFunc("DELETE /v1/me/avatar", s.deleteAvatar)
	mux.HandleFunc("GET /v1/feed", s.feed)
	mux.HandleFunc("GET /v1/explore", s.explore)
	mux.HandleFunc("GET /v1/bookmarks", s.bookmarks)
	mux.HandleFunc("POST /v1/posts", s.createPost)
	mux.HandleFunc("GET /v1/posts/{id}", s.getPost)
	mux.HandleFunc("PATCH /v1/posts/{id}", s.updateCaption)
	mux.HandleFunc("GET /v1/posts/{id}/likes", s.postLikes)
	mux.HandleFunc("GET /v1/posts/{id}/image", s.postImage)
	mux.HandleFunc("GET /v1/posts/{id}/media/{index}", s.postMediaImage)
	mux.HandleFunc("GET /v1/follow-requests", s.followRequests)
	mux.HandleFunc("POST /v1/follow-requests/{id}", s.respondFollowRequest)
	mux.HandleFunc("DELETE /v1/follow-requests/{id}", s.respondFollowRequest)
	mux.HandleFunc("DELETE /v1/posts/{id}", s.deletePost)
	mux.HandleFunc("POST /v1/posts/{id}/like", s.likePost)
	mux.HandleFunc("DELETE /v1/posts/{id}/like", s.unlikePost)
	mux.HandleFunc("POST /v1/posts/{id}/bookmark", s.bookmarkPost)
	mux.HandleFunc("DELETE /v1/posts/{id}/bookmark", s.unbookmarkPost)
	mux.HandleFunc("POST /v1/posts/{id}/share", s.sharePost)
	mux.HandleFunc("DELETE /v1/posts/{id}/share-links", s.revokePostShareLinks)
	mux.HandleFunc("GET /p/{token}", s.sharedPostPage)
	mux.HandleFunc("GET /p/{token}/image", s.sharedPostImage)
	mux.HandleFunc("GET /v1/posts/{id}/comments", s.listComments)
	mux.HandleFunc("POST /v1/posts/{id}/comments", s.createComment)
	mux.HandleFunc("DELETE /v1/comments/{id}", s.deleteComment)
	mux.HandleFunc("PUT /v1/comments/{id}/like", s.likeComment)
	mux.HandleFunc("DELETE /v1/comments/{id}/like", s.unlikeComment)
	mux.HandleFunc("GET /v1/profiles/{username}", s.profile)
	mux.HandleFunc("POST /v1/profiles/{username}/follow", s.follow)
	mux.HandleFunc("DELETE /v1/profiles/{username}/follow", s.unfollow)
	mux.HandleFunc("POST /v1/profiles/{username}/block", s.blockUser)
	mux.HandleFunc("DELETE /v1/profiles/{username}/block", s.unblockUser)
	mux.HandleFunc("GET /v1/profiles/{username}/followers", s.followers)
	mux.HandleFunc("GET /v1/profiles/{username}/following", s.following)
	mux.HandleFunc("GET /v1/profiles/{username}/posts", s.userPosts)
	mux.HandleFunc("POST /v1/reports", s.createReport)
	mux.HandleFunc("GET /v1/search/users", s.searchUsers)
	mux.HandleFunc("GET /v1/notifications", s.notifications)
	mux.HandleFunc("GET /v1/notifications/unread-count", s.unreadNotificationCount)
	mux.HandleFunc("POST /v1/notifications/read", s.markNotificationsRead)
	mux.HandleFunc("GET /v1/events", s.streamEvents)
	mux.HandleFunc("POST /v1/devices", s.registerDevice)
	mux.HandleFunc("DELETE /v1/devices", s.unregisterDevice)
	mux.HandleFunc("GET /v1/conversations", s.conversations)
	mux.HandleFunc("GET /v1/conversations/unread-count", s.unreadMessages)
	mux.HandleFunc("POST /v1/conversations", s.createConversation)
	mux.HandleFunc("GET /v1/conversations/{id}", s.conversation)
	mux.HandleFunc("GET /v1/conversations/{id}/messages", s.messages)
	mux.HandleFunc("POST /v1/conversations/{id}/messages", s.sendMessage)
	mux.HandleFunc("POST /v1/conversations/{id}/media", s.sendMediaMessage)
	mux.HandleFunc("POST /v1/conversations/{id}/read", s.markConversationRead)
	mux.HandleFunc("POST /v1/conversations/{id}/typing", s.typingIndicator)
	mux.HandleFunc("GET /v1/messages/{id}/media", s.messageMedia)
	mux.HandleFunc("PATCH /v1/messages/{id}", s.editMessage)
	mux.HandleFunc("DELETE /v1/messages/{id}", s.unsendMessage)
	mux.HandleFunc("POST /v1/messages/{id}/forward", s.forwardMessage)
	mux.HandleFunc("PUT /v1/messages/{id}/reaction", s.setMessageReaction)
	mux.HandleFunc("DELETE /v1/messages/{id}/reaction", s.removeMessageReaction)
	addr := os.Getenv("LISTEN_ADDR")
	if addr == "" {
		addr = ":8080"
	}
	server := &http.Server{Addr: addr, Handler: securityHeaders(requestLog(mux, logger)), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 30 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16 << 10}
	logger.Info("api listening", "addr", addr)
	if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		logger.Error("server stopped", "error", err)
		os.Exit(1)
	}
}

func (s *server) health(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

func (s *server) versionInfo(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"name": "social-app-api", "version": version, "commit": commit})
}

func (s *server) signup(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil || !s.mailer.Ready() {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	input, ok := decodeCredentials(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "signup-ip", s.clientIP(r), 5, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "signup-account", input.Email, 5, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	result, err := s.auth.Signup(ctx, input.Email, input.Password)
	if err != nil {
		// Duplicate and validation failures use a deliberately generic response.
		writeJSON(w, http.StatusAccepted, map[string]string{"status": "check_email"})
		return
	}
	if err = s.mailer.SendVerification(input.Email, result.VerificationToken); err != nil {
		s.logger.Error("verification delivery failed")
	}
	writeJSON(w, http.StatusAccepted, map[string]string{"status": "check_email"})
}
func (s *server) login(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	input, ok := decodeCredentials(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "login-ip", s.clientIP(r), 20, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "login-account", input.Email, 10, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	result, err := s.auth.Login(ctx, input.Email, input.Password, r.UserAgent(), s.clientIP(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"access_token": result.AccessToken, "refresh_token": result.RefreshToken, "access_expires_at": result.AccessExpiresAt, "refresh_expires_at": result.RefreshExpiresAt})
}
func (s *server) refresh(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		RefreshToken string `json:"refresh_token"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	if input.RefreshToken == "" {
		writeError(w, http.StatusUnauthorized, "invalid_refresh_token")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "refresh-ip", s.clientIP(r), 600, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "refresh-token", input.RefreshToken, 20, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	result, err := s.auth.Refresh(ctx, input.RefreshToken, r.UserAgent(), s.clientIP(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_refresh_token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"access_token": result.AccessToken, "refresh_token": result.RefreshToken, "access_expires_at": result.AccessExpiresAt, "refresh_expires_at": result.RefreshExpiresAt})
}
func (s *server) logout(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		RefreshToken string `json:"refresh_token"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "logout-ip", s.clientIP(r), 120, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if err := s.auth.Logout(ctx, input.RefreshToken); err != nil {
		writeError(w, 503, "temporarily_unavailable")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
func (s *server) resetRequest(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil || !s.mailer.Ready() {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		Email string `json:"email"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "reset-ip", s.clientIP(r), 5, 15*time.Minute) ||
		!s.allowAuthBucket(ctx, "reset-account", input.Email, 3, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	token, err := s.auth.RequestPasswordReset(ctx, input.Email)
	if err == nil && token != "" {
		if mailErr := s.mailer.SendReset(input.Email, token); mailErr != nil {
			s.logger.Error("reset delivery failed")
		}
	}
	// Always return the same response for valid request shape, including an
	// unknown address and delivery failure, to prevent account enumeration.
	writeJSON(w, http.StatusAccepted, map[string]string{"status": "check_email"})
}

func (s *server) resetComplete(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var raw struct {
		Token    string `json:"token"`
		Password string `json:"password"`
	}
	if !decodeJSON(w, r, &raw) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "reset-complete-ip", s.clientIP(r), 20, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if raw.Token != "" && !s.allowAuthBucket(ctx, "reset-complete-token", raw.Token, 10, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if err := s.auth.ResetPassword(ctx, raw.Token, raw.Password); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_or_expired_token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "password_updated"})
}

func (s *server) sessions(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	userID, err := s.auth.UserForAccessToken(ctx, bearer(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if !s.allowBucket(w, r, "sessions-list", userID, 120, 15*time.Minute) {
		return
	}
	items, err := s.auth.Sessions(ctx, userID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": items})
}

func (s *server) revokeSession(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	userID, err := s.auth.UserForAccessToken(ctx, bearer(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if !s.allowBucket(w, r, "sessions-revoke", userID, 60, 15*time.Minute) {
		return
	}
	if err = s.auth.RevokeSession(ctx, userID, r.PathValue("id")); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) logoutAll(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	userID, err := s.auth.UserForAccessToken(ctx, bearer(r))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if !s.allowBucket(w, r, "logout-all", userID, 30, 15*time.Minute) {
		return
	}
	if err = s.auth.LogoutAll(ctx, userID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) verifyEmail(w http.ResponseWriter, r *http.Request) {
	if s.auth == nil {
		writeError(w, http.StatusServiceUnavailable, "authentication_not_configured")
		return
	}
	var input struct {
		Token string `json:"token"`
	}
	if !decodeJSON(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if !s.allowAuthBucket(ctx, "verify-ip", s.clientIP(r), 20, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if input.Token != "" && !s.allowAuthBucket(ctx, "verify-token", input.Token, 10, 15*time.Minute) {
		writeError(w, http.StatusTooManyRequests, "try_again_later")
		return
	}
	if err := s.auth.VerifyEmail(ctx, input.Token); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_or_expired_token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "verified"})
}

func (s *server) authPlaceholder(w http.ResponseWriter, r *http.Request, flow string) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method_not_allowed")
		return
	}
	// The endpoint contract is present while persistence and email delivery are wired in.
	// Do not accept credentials until the complete transaction is implemented.
	if flow == "signup" || flow == "login" {
		var input credentials
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8<<10)).Decode(&input); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request")
			return
		}
		if strings.TrimSpace(input.Email) == "" || len(input.Password) < 12 {
			writeError(w, http.StatusBadRequest, "invalid_credentials")
			return
		}
	}
	writeError(w, http.StatusNotImplemented, "authentication_not_configured")
}

func decodeJSON(w http.ResponseWriter, r *http.Request, target any) bool {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method_not_allowed")
		return false
	}
	return decodeJSONBody(w, r, target)
}

func decodeJSONBody(w http.ResponseWriter, r *http.Request, target any) bool {
	if !strings.HasPrefix(strings.ToLower(r.Header.Get("Content-Type")), "application/json") {
		writeError(w, http.StatusUnsupportedMediaType, "json_required")
		return false
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10))
	if err := decoder.Decode(target); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request")
		return false
	}
	// Reject trailing JSON values instead of silently accepting the first one.
	if err := decoder.Decode(&struct{}{}); err != io.EOF {
		writeError(w, http.StatusBadRequest, "invalid_request")
		return false
	}
	return true
}

func decodeCredentials(w http.ResponseWriter, r *http.Request) (credentials, bool) {
	var input credentials
	ok := decodeJSON(w, r, &input)
	return input, ok
}

func bearer(r *http.Request) string {
	value := strings.TrimSpace(r.Header.Get("Authorization"))
	if len(value) > 7 && strings.EqualFold(value[:7], "bearer ") {
		return strings.TrimSpace(value[7:])
	}
	return ""
}

// clientIP returns the public client address for rate limiting and session
// metadata. Forwarded headers are trusted only when the app runs behind a
// proxy that overwrites or appends X-Forwarded-For.
func (s *server) clientIP(r *http.Request) string {
	if s.trustProxy {
		if forwarded := r.Header.Get("X-Forwarded-For"); forwarded != "" {
			parts := strings.Split(forwarded, ",")
			for i := len(parts) - 1; i >= 0; i-- {
				candidate := strings.TrimSpace(parts[i])
				if host, _, err := net.SplitHostPort(candidate); err == nil {
					candidate = host
				}
				candidate = strings.Trim(candidate, "[]")
				if net.ParseIP(candidate) != nil {
					return candidate
				}
			}
		}
	}
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		return host
	}
	return r.RemoteAddr
}

func rateBucket(kind, value string) string {
	if host, _, err := net.SplitHostPort(value); err == nil {
		value = host
	}
	sum := sha256.Sum256([]byte(strings.ToLower(strings.TrimSpace(value))))
	return kind + ":" + hex.EncodeToString(sum[:])
}

func (s *server) allowAuthBucket(ctx context.Context, kind, value string, maximum int, window time.Duration) bool {
	allowed, err := s.auth.Allow(ctx, rateBucket(kind, value), maximum, window)
	return err == nil && allowed
}

func hashPassword(password string, salt []byte) []byte {
	return argon2.IDKey([]byte(password), salt, 3, 64*1024, 2, 32)
}

func randomToken(bytes int) (string, error) {
	raw := make([]byte, bytes)
	if _, err := rand.Read(raw); err != nil {
		return "", err
	}
	return hex.EncodeToString(raw), nil
}
func contextTimeout(r *http.Request) (context.Context, context.CancelFunc) {
	return context.WithTimeout(r.Context(), 5*time.Second)
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, apiError{Error: code})
}
func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
		w.Header().Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		next.ServeHTTP(w, r)
	})
}

type statusWriter struct {
	http.ResponseWriter
	status int
}

func (w *statusWriter) WriteHeader(code int) {
	if w.status == 0 {
		w.status = code
	}
	w.ResponseWriter.WriteHeader(code)
}

func (w *statusWriter) Write(body []byte) (int, error) {
	if w.status == 0 {
		w.status = http.StatusOK
	}
	return w.ResponseWriter.Write(body)
}

func (w *statusWriter) Unwrap() http.ResponseWriter {
	return w.ResponseWriter
}

func (w *statusWriter) Flush() {
	if flusher, ok := w.ResponseWriter.(http.Flusher); ok {
		flusher.Flush()
	}
}

func newRequestID() string {
	var raw [12]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return ""
	}
	return hex.EncodeToString(raw[:])
}

// requestLog records only non-sensitive request metadata. Route patterns are
// used instead of raw paths so share tokens and other path secrets are never
// written to logs, and query strings, headers, bodies, and user identifiers are
// deliberately omitted.
func requestLog(next http.Handler, logger *slog.Logger) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		requestID := newRequestID()
		if requestID != "" {
			w.Header().Set("X-Request-Id", requestID)
		}
		writer := &statusWriter{ResponseWriter: w}
		defer func() {
			route := r.Pattern
			if route == "" {
				route = "unmatched"
			}
			status := writer.status
			if status == 0 {
				status = http.StatusOK
			}
			logger.Info("request",
				"request_id", requestID,
				"method", r.Method,
				"route", route,
				"status", status,
				"duration_ms", time.Since(start).Milliseconds(),
			)
		}()
		next.ServeHTTP(writer, r)
	})
}
