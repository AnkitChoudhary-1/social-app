package main

import (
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
}

type eventHub struct {
	mu      sync.RWMutex
	clients map[string]map[chan []byte]struct{}
}

func newEventHub() *eventHub {
	return &eventHub{clients: make(map[string]map[chan []byte]struct{})}
}

func (h *eventHub) subscribe(userID string) (chan []byte, func()) {
	ch := make(chan []byte, 32)
	h.mu.Lock()
	if h.clients[userID] == nil {
		h.clients[userID] = make(map[chan []byte]struct{})
	}
	h.clients[userID][ch] = struct{}{}
	h.mu.Unlock()
	return ch, func() {
		h.mu.Lock()
		if subs, ok := h.clients[userID]; ok {
			delete(subs, ch)
			if len(subs) == 0 {
				delete(h.clients, userID)
			}
		}
		h.mu.Unlock()
		close(ch)
	}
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

func (s *server) streamEvents(w http.ResponseWriter, r *http.Request) {
	user, ok := s.requireSocialUser(w, r)
	if !ok {
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "streaming_unsupported"})
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache, no-store")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	_ = http.NewResponseController(w).SetWriteDeadline(time.Time{})
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(": connected\n\n"))
	flusher.Flush()

	ch, unsub := s.events.subscribe(user)
	defer unsub()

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
			flusher.Flush()
		case <-keepalive.C:
			_, _ = w.Write([]byte(": ping\n\n"))
			flusher.Flush()
		}
	}
}
