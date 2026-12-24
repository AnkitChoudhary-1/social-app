package main

import (
	"context"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

func (s *server) getPost(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	post, err := s.social.Post(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, post)
}
func (s *server) updateCaption(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "post-edit", user, 60, 15*time.Minute) {
		return
	}
	var input struct {
		Caption *string `json:"caption"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	if input.Caption == nil {
		writeError(w, 400, "invalid_caption")
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	post, err := s.social.UpdateCaption(ctx, user, r.PathValue("id"), *input.Caption)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, 200, post)
}
func (s *server) postLikes(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.PostLikes(ctx, user, r.PathValue("id"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, 200, page)
}
func (s *server) followRequests(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "requests-user", user, 600, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.FollowRequests(ctx, user, cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, 200, page)
}
func (s *server) respondFollowRequest(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "requests-user", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.RespondFollowRequest(ctx, user, r.PathValue("id"), r.Method == "POST"); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(204)
}

// Stream the object without redirecting or disclosing a reusable storage URL.
func (s *server) postImage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	key, err := s.social.ImageKey(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	reader, ok := s.social.Media.(interface {
		Open(context.Context, string) (io.ReadCloser, error)
	})
	if !ok {
		writeError(w, 503, "media_not_configured")
		return
	}
	body, err := reader.Open(ctx, key)
	if err != nil {
		s.logger.Error("post image read failed")
		writeError(w, 502, "media_unavailable")
		return
	}
	defer body.Close()
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	contentType := "image/jpeg"
	if strings.HasSuffix(key, ".png") {
		contentType = "image/png"
	} else if strings.HasSuffix(key, ".gif") {
		contentType = "image/gif"
	}
	w.Header().Set("Content-Type", contentType)
	if _, err = io.Copy(w, body); err != nil && r.Context().Err() == nil {
		s.logger.Error("post image response interrupted")
	}
}

func (s *server) postMediaImage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	index, err := strconv.Atoi(r.PathValue("index"))
	if err != nil || index < 0 {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	key, contentType, err := s.social.PostMediaKey(ctx, user, r.PathValue("id"), index)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	reader, ok := s.social.Media.(interface {
		Open(context.Context, string) (io.ReadCloser, error)
	})
	if !ok {
		writeError(w, 503, "media_not_configured")
		return
	}
	body, err := reader.Open(ctx, key)
	if err != nil {
		s.logger.Error("post media read failed")
		writeError(w, 502, "media_unavailable")
		return
	}
	defer body.Close()
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if contentType == "" {
		contentType = "image/jpeg"
		if strings.HasSuffix(key, ".png") {
			contentType = "image/png"
		} else if strings.HasSuffix(key, ".gif") {
			contentType = "image/gif"
		}
	}
	w.Header().Set("Content-Type", contentType)
	if _, err = io.Copy(w, body); err != nil && r.Context().Err() == nil {
		s.logger.Error("post media response interrupted")
	}
}
