package main

import (
	"context"
	"encoding/json"
	"net/http"
	"sync"
	"time"
)

type realtimeEvent struct {
	Type           string `json:"type"`
	ConversationID string `json:"conversation_id,omitempty"`
	MessageID      string `json:"message_id,omitempty"`
	SenderID       string `json:"sender_id,omitempty"`
	IsActive       *bool  `json:"is_active,omitempty"`
	LastActiveAt   string `json:"last_active_at,omitempty"`
}

type eventHub struct {
	mu       sync.RWMutex
	clients  map[string]map[chan []byte]struct{}
	lastSeen map[string]time.Time
}

func newEventHub() *eventHub {
	return &eventHub{
		clients:  make(map[string]map[chan []byte]struct{}),
		lastSeen: make(map[string]time.Time),
	}
}

func (h *eventHub) unsubscribeWithStatus(userID string, ch chan []byte) (bool, time.Time) {
	var becameOffline bool
	var seenAt time.Time
	h.mu.Lock()
	if subs, ok := h.clients[userID]; ok {
		delete(subs, ch)
		if len(subs) == 0 {
			delete(h.clients, userID)
			becameOffline = true
			seenAt = time.Now().UTC()
			h.lastSeen[userID] = seenAt
		}
	}
	h.mu.Unlock()
	close(ch)
	return becameOffline, seenAt
}

func (h *eventHub) subscribeManaged(userID string) (chan []byte, bool) {
	ch := make(chan []byte, 32)
	h.mu.Lock()
	becameOnline := len(h.clients[userID]) == 0
	if h.clients[userID] == nil {
		h.clients[userID] = make(map[chan []byte]struct{})
	}
	h.clients[userID][ch] = struct{}{}
	h.mu.Unlock()
	return ch, becameOnline
}

func (h *eventHub) isOnline(userID string) bool {
	if h == nil || userID == "" {
		return false
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.clients[userID]) > 0
}

func (h *eventHub) lastActive(userID string) *time.Time {
	if h == nil || userID == "" {
		return nil
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	if t, ok := h.lastSeen[userID]; ok {
		cp := t
		return &cp
	}
	return nil
}

func (h *eventHub) publish(userIDs []string, evt realtimeEvent) {
	if h == nil {
		return
	}
	payload, err := json.Marshal(evt)
	if err != nil {
		return
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	for _, uid := range userIDs {
		for ch := range h.clients[uid] {
			select {
			case ch <- payload:
			default:
			}
		}
	}
}

func (s *server) broadcastPresence(userID string, online bool, seenAt time.Time) {
	if s.events == nil || userID == "" {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if !online && !seenAt.IsZero() {
			s.social.SetLastActive(ctx, userID, seenAt)
		}
		showSelf := s.social.ShowActiveStatus(ctx, userID)
		peers := s.social.ConversationPeerIDs(ctx, userID)
		if len(peers) == 0 {
			return
		}
		active := online && showSelf
		evt := realtimeEvent{
			Type:     "presence",
			SenderID: userID,
			IsActive: &active,
		}
		if showSelf && !online && !seenAt.IsZero() {
			evt.LastActiveAt = seenAt.UTC().Format(time.RFC3339)
		}
		visiblePeers := make([]string, 0, len(peers))
		for _, peer := range peers {
			if s.social.ShowActiveStatus(ctx, peer) {
				visiblePeers = append(visiblePeers, peer)
			}
		}
		if len(visiblePeers) > 0 {
			s.events.publish(visiblePeers, evt)
		}
	}()
}

func (s *server) streamEvents(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	rc := http.NewResponseController(w)
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache, no-store")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	_ = rc.SetWriteDeadline(time.Time{})
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(": connected\n\n"))
	_ = rc.Flush()

	ch, becameOnline := s.events.subscribeManaged(user)
	if becameOnline {
		s.broadcastPresence(user, true, time.Time{})
	}
	defer func() {
		becameOffline, seenAt := s.events.unsubscribeWithStatus(user, ch)
		if becameOffline {
			s.broadcastPresence(user, false, seenAt)
		}
	}()

	keepalive := time.NewTicker(25 * time.Second)
	defer keepalive.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case msg := <-ch:
			_, _ = w.Write([]byte("data: "))
			_, _ = w.Write(msg)
			_, _ = w.Write([]byte("\n\n"))
			_ = rc.Flush()
		case <-keepalive.C:
			_, _ = w.Write([]byte(": ping\n\n"))
			_ = rc.Flush()
		}
	}
}
