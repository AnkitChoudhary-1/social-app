package main

import (
	"context"
	"html"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

func (s *server) publicBaseURL(r *http.Request) string {
	if configured := strings.TrimRight(strings.TrimSpace(os.Getenv("PUBLIC_BASE_URL")), "/"); configured != "" {
		return configured
	}
	scheme := "https"
	if s.trustProxy {
		if proto := strings.TrimSpace(strings.Split(r.Header.Get("X-Forwarded-Proto"), ",")[0]); proto == "http" || proto == "https" {
			scheme = proto
		}
	} else if r.TLS == nil {
		scheme = "http"
	}
	host := r.Host
	if host == "" {
		return ""
	}
	return scheme + "://" + host
}

func (s *server) sharePost(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "share-user", userID, 120, 15*time.Minute) {
		return
	}
	var input struct {
		Channel           string `json:"channel"`
		RecipientUsername string `json:"recipient_username"`
	}
	if !decodeOptionalJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	result, err := s.social.SharePost(ctx, userID, r.PathValue("id"), input.Channel, input.RecipientUsername, s.publicBaseURL(r))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *server) revokePostShareLinks(w http.ResponseWriter, r *http.Request) {
	userID, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "share-user", userID, 60, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.RevokePostShareLinks(ctx, userID, r.PathValue("id")); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) sharedPostPage(w http.ResponseWriter, r *http.Request) {
	if s.social == nil {
		writeError(w, http.StatusServiceUnavailable, "social_not_configured")
		return
	}
	token := r.PathValue("token")
	ctx, cancel := contextTimeout(r)
	defer cancel()
	preview, err := s.social.SharedPostByToken(ctx, token)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	imagePath := "/p/" + url.PathEscape(token) + "/image"
	imageURL := s.publicBaseURL(r) + imagePath
	if strings.Contains(strings.ToLower(r.Header.Get("Accept")), "application/json") {
		writeJSON(w, http.StatusOK, map[string]any{
			"post_id":             preview.PostID,
			"caption":             preview.Caption,
			"image_url":           imageURL,
			"created_at":          preview.CreatedAt,
			"author_username":     preview.AuthorUsername,
			"author_display_name": preview.AuthorDisplayName,
		})
		return
	}
	author := "@" + preview.AuthorUsername
	if preview.AuthorDisplayName != "" {
		author = preview.AuthorDisplayName + " (@" + preview.AuthorUsername + ")"
	}
	title := html.EscapeString(author + " on Social App")
	desc := html.EscapeString(preview.Caption)
	if desc == "" {
		desc = html.EscapeString("View this shared photo from " + author)
	}
	escImg := html.EscapeString(imageURL)
	escImgPath := html.EscapeString(imagePath)
	escAuthor := html.EscapeString(author)
	escCaption := html.EscapeString(preview.Caption)

	w.Header().Set("Content-Security-Policy", "default-src 'none'; img-src 'self'; style-src 'unsafe-inline'")
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = io.WriteString(w, `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">`+
		`<title>`+title+`</title>`+
		`<meta property="og:type" content="article">`+
		`<meta property="og:title" content="`+title+`">`+
		`<meta property="og:description" content="`+desc+`">`+
		`<meta property="og:image" content="`+escImg+`">`+
		`<style>body{margin:0;font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#000;color:#fff;display:flex;justify-content:center;padding:24px}main{max-width:520px;width:100%;background:#111;border-radius:16px;overflow:hidden;border:1px solid #222}img{display:block;width:100%;max-height:70vh;object-fit:contain;background:#000}.meta{padding:16px}.author{font-weight:600;margin:0 0 6px}.caption{margin:0;color:#ddd;line-height:1.4;white-space:pre-wrap}</style>`+
		`</head><body><main><img src="`+escImgPath+`" alt="`+title+`"><div class="meta"><p class="author">`+escAuthor+`</p>`+
		`<p class="caption">`+escCaption+`</p></div></main></body></html>`)
}

func (s *server) sharedPostImage(w http.ResponseWriter, r *http.Request) {
	if s.social == nil {
		writeError(w, http.StatusServiceUnavailable, "social_not_configured")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	preview, err := s.social.SharedPostByToken(ctx, r.PathValue("token"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	reader, ok := s.social.Media.(interface {
		Open(context.Context, string) (io.ReadCloser, error)
	})
	if !ok {
		writeError(w, http.StatusServiceUnavailable, "media_not_configured")
		return
	}
	body, err := reader.Open(ctx, preview.ImageKey)
	if err != nil {
		s.logger.Error("shared post image read failed", "error", err)
		writeError(w, http.StatusBadGateway, "media_unavailable")
		return
	}
	defer body.Close()
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	contentType := "image/jpeg"
	if strings.HasSuffix(preview.ImageKey, ".png") {
		contentType = "image/png"
	}
	w.Header().Set("Content-Type", contentType)
	if _, err = io.Copy(w, body); err != nil && r.Context().Err() == nil {
		s.logger.Error("shared post image response interrupted", "error", err)
	}
}
