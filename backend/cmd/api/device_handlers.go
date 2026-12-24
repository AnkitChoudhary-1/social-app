package main

import (
	"context"
	"errors"
	"net/http"
	"time"

	"social-app/backend/internal/push"
)

func (s *server) registerDevice(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "device-register", user, 120, 15*time.Minute) {
		return
	}
	var input struct {
		Token    string `json:"token"`
		Platform string `json:"platform"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.RegisterDevice(ctx, user, input.Token, input.Platform); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) unregisterDevice(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	var input struct {
		Token string `json:"token"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	if err := s.social.UnregisterDevice(ctx, user, input.Token); err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) likeComment(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "comment-like", user, 300, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	count, err := s.social.LikeComment(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"like_count": count})
}

func (s *server) unlikeComment(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "comment-like", user, 300, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	count, err := s.social.UnlikeComment(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"like_count": count})
}

// notifySocialEvent publishes an SSE notification.new event and fires an FCM push.
func (s *server) notifySocialEvent(ctx context.Context, targetID, actorID, kind, postID, body string) {
	if targetID == "" || targetID == actorID {
		return
	}
	if s.events != nil {
		s.events.publish([]string{targetID}, realtimeEvent{
			Type:     "notification.new",
			SenderID: actorID,
		})
	}
	actor := s.social.UsernameByID(ctx, actorID)
	title := "Zino"
	if actor != "" {
		title = "@" + actor
	}
	data := map[string]string{"type": kind}
	if postID != "" {
		data["post_id"] = postID
	}
	if actor != "" {
		data["username"] = actor
	}
	s.sendPushAsync(targetID, title, body, data)
}

// sendPushAsync fires FCM push notifications without blocking the HTTP response.
func (s *server) sendPushAsync(userID, title, body string, data map[string]string) {
	s.sendPushMessageAsync(userID, push.Message{
		Title: title,
		Body:  body,
		Data:  data,
	})
}

func (s *server) sendPushMessageAsync(userID string, msg push.Message) {
	if s.push == nil || userID == "" {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		tokens, err := s.social.DeviceTokensForUser(ctx, userID)
		if err != nil || len(tokens) == 0 {
			return
		}
		for _, tok := range tokens {
			m := msg
			m.Token = tok
			err := s.push.Send(ctx, m)
			if errors.Is(err, push.ErrInvalidToken) {
				_ = s.social.DeleteDeviceToken(ctx, tok)
			} else if err != nil {
				s.logger.Warn("fcm push failed", "error", err)
			}
		}
	}()
}
