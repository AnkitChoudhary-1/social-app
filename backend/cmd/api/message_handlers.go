package main

import (
	"context"
	"io"
	"net/http"
	"time"
)

func (s *server) broadcastConversation(ctx context.Context, conversationID, eventType, messageID, senderID string) {
	if s.events == nil {
		return
	}
	low, high, err := s.social.ConversationParticipants(ctx, conversationID)
	if err != nil {
		return
	}
	s.events.publish([]string{low, high}, realtimeEvent{
		Type:           eventType,
		ConversationID: conversationID,
		MessageID:      messageID,
		SenderID:       senderID,
	})
}

func (s *server) conversations(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.Conversations(ctx, user, cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *server) unreadMessages(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	count, err := s.social.UnreadMessageCount(ctx, user)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]int64{"count": count})
}

func (s *server) createConversation(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "conversation-start", user, 120, 15*time.Minute) {
		return
	}
	var input struct {
		Username string `json:"username"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	conversation, err := s.social.CreateConversation(ctx, user, input.Username)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, conversation)
}

func (s *server) conversation(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	conversation, err := s.social.Conversation(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, conversation)
}

func (s *server) messages(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	limit, cursor, err := parsePageQuery(r)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	page, err := s.social.Messages(ctx, user, r.PathValue("id"), cursor, limit)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, page)
}

func (s *server) sendMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 300, 15*time.Minute) {
		return
	}
	var input struct {
		Body      string `json:"body"`
		ReplyToID string `json:"reply_to_id"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.SendMessage(ctx, user, r.PathValue("id"), input.Body, input.ReplyToID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.new", message.ID, user)
	writeJSON(w, http.StatusCreated, message)
}

func (s *server) sendMediaMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 120, 15*time.Minute) {
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 6<<20)
	if err := r.ParseMultipartForm(6 << 20); err != nil {
		writeJSON(w, http.StatusBadRequest, apiError{Error: "invalid_image"})
		return
	}
	file, _, err := r.FormFile("image")
	if err != nil {
		writeJSON(w, http.StatusBadRequest, apiError{Error: "invalid_image"})
		return
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, (5<<20)+1))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, apiError{Error: "invalid_image"})
		return
	}
	caption := r.FormValue("caption")
	replyToID := r.FormValue("reply_to_id")
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.SendMediaMessage(ctx, user, r.PathValue("id"), caption, replyToID, data)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.new", message.ID, user)
	writeJSON(w, http.StatusCreated, message)
}

func (s *server) messageMedia(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-user", user, 1200, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	data, contentType, err := s.social.MessageMedia(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

func (s *server) editMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 300, 15*time.Minute) {
		return
	}
	var input struct {
		Body string `json:"body"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.EditMessage(ctx, user, r.PathValue("id"), input.Body)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.updated", message.ID, user)
	writeJSON(w, http.StatusOK, message)
}

func (s *server) unsendMessage(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 300, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.UnsendMessage(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.updated", message.ID, user)
	writeJSON(w, http.StatusOK, message)
}

func (s *server) setMessageReaction(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 600, 15*time.Minute) {
		return
	}
	var input struct {
		Emoji string `json:"emoji"`
	}
	if !decodeJSONBody(w, r, &input) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.SetMessageReaction(ctx, user, r.PathValue("id"), input.Emoji)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.reaction", message.ID, user)
	writeJSON(w, http.StatusOK, message)
}

func (s *server) removeMessageReaction(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-send", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	message, err := s.social.RemoveMessageReaction(ctx, user, r.PathValue("id"))
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, message.ConversationID, "message.reaction", message.ID, user)
	writeJSON(w, http.StatusOK, message)
}

func (s *server) typingIndicator(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-typing", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	convID := r.PathValue("id")
	low, high, err := s.social.ConversationParticipants(ctx, convID)
	if err != nil {
		s.writeSocialError(w, err)
		return
	}
	if user != low && user != high {
		writeJSON(w, http.StatusNotFound, apiError{Error: "not_found"})
		return
	}
	peer := high
	if user == high {
		peer = low
	}
	s.events.publish([]string{peer}, realtimeEvent{
		Type:           "typing",
		ConversationID: convID,
		SenderID:       user,
	})
	w.WriteHeader(http.StatusNoContent)
}

func (s *server) markConversationRead(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	if !s.allowBucket(w, r, "message-read", user, 600, 15*time.Minute) {
		return
	}
	ctx, cancel := contextTimeout(r)
	defer cancel()
	convID := r.PathValue("id")
	if err := s.social.MarkConversationRead(ctx, user, convID); err != nil {
		s.writeSocialError(w, err)
		return
	}
	s.broadcastConversation(ctx, convID, "message.read", "", user)
	w.WriteHeader(http.StatusNoContent)
}
