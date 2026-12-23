package social

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

type MessagePreview struct {
	ID        string    `json:"id"`
	Body      string    `json:"body"`
	SenderID  string    `json:"sender_id"`
	IsMine    bool      `json:"is_mine"`
	Read      bool      `json:"read"`
	CreatedAt time.Time `json:"created_at"`
}

type Conversation struct {
	ID          string          `json:"id"`
	User        Author          `json:"user"`
	LastMessage *MessagePreview `json:"last_message,omitempty"`
	UnreadCount int64           `json:"unread_count"`
	CreatedAt   time.Time       `json:"created_at"`
	UpdatedAt   time.Time       `json:"updated_at"`
}

type ConversationPage struct {
	Conversations []Conversation `json:"conversations"`
	NextCursor    string         `json:"next_cursor,omitempty"`
}

type Message struct {
	ID             string    `json:"id"`
	ConversationID string    `json:"conversation_id"`
	SenderID       string    `json:"sender_id"`
	Body           string    `json:"body"`
	Read           bool      `json:"read"`
	IsMine         bool      `json:"is_mine"`
	CreatedAt      time.Time `json:"created_at"`
}

type MessagePage struct {
	Messages   []Message `json:"messages"`
	NextCursor string    `json:"next_cursor,omitempty"`
}

type rowScanner interface {
	Scan(dest ...any) error
}

const conversationPeer = `CASE WHEN c.user_low = $1::uuid THEN c.user_high ELSE c.user_low END`

const conversationSelect = `c.id, c.created_at, COALESCE(c.last_message_at, c.created_at),
  peer.user_id, peer.username, peer.display_name, peer.avatar_key,
  COALESCE(lm.id::text, ''), COALESCE(left(lm.body, 160), ''), COALESCE(lm.sender_id::text, ''),
  lm.read_at IS NOT NULL, COALESCE(lm.created_at, c.created_at),
  (SELECT count(*) FROM messages m
    WHERE m.conversation_id = c.id AND m.sender_id <> $1::uuid AND m.read_at IS NULL)`

const conversationLastMessageJoin = `
LEFT JOIN LATERAL (
  SELECT id, body, sender_id, created_at, read_at
  FROM messages
  WHERE conversation_id = c.id
  ORDER BY created_at DESC, id DESC
  LIMIT 1
) lm ON true`

const conversationUnblocked = `
NOT EXISTS (
  SELECT 1 FROM user_blocks b
  WHERE (b.blocker_id = c.user_low AND b.blocked_id = c.user_high)
     OR (b.blocker_id = c.user_high AND b.blocked_id = c.user_low)
)`

func (s *Service) scanConversation(row rowScanner, viewerID string) (Conversation, error) {
	var conversation Conversation
	var avatarKey, lastID, lastBody, lastSender string
	var lastRead bool
	var lastCreated time.Time
	if err := row.Scan(
		&conversation.ID, &conversation.CreatedAt, &conversation.UpdatedAt,
		&conversation.User.UserID, &conversation.User.Username, &conversation.User.DisplayName, &avatarKey,
		&lastID, &lastBody, &lastSender, &lastRead, &lastCreated, &conversation.UnreadCount,
	); err != nil {
		return Conversation{}, err
	}
	var err error
	conversation.User.AvatarURL, err = s.avatarURL(avatarKey)
	if err != nil {
		return Conversation{}, err
	}
	if lastID != "" {
		conversation.LastMessage = &MessagePreview{
			ID:        lastID,
			Body:      lastBody,
			SenderID:  lastSender,
			IsMine:    lastSender == viewerID,
			Read:      lastRead,
			CreatedAt: lastCreated,
		}
	}
	return conversation, nil
}

func (s *Service) Conversation(ctx context.Context, viewerID, conversationID string) (Conversation, error) {
	if !validUUID(conversationID) {
		return Conversation{}, ErrNotFound
	}
	row := s.DB.QueryRow(ctx, `SELECT `+conversationSelect+`
FROM conversations c
JOIN profiles peer ON peer.user_id = `+conversationPeer+`
JOIN users pu ON pu.id = peer.user_id AND pu.status = 'active'
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
`+conversationLastMessageJoin+`
WHERE c.id = $2::uuid AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked, viewerID, conversationID)
	conversation, err := s.scanConversation(row, viewerID)
	if errors.Is(err, pgx.ErrNoRows) {
		return Conversation{}, ErrNotFound
	}
	return conversation, err
}

// CreateConversation returns the single one-to-one conversation for a pair,
// creating it when needed. Empty conversations are hidden from the inbox until
// the first message is sent.
func (s *Service) CreateConversation(ctx context.Context, userID, rawUsername string) (Conversation, error) {
	username, err := NormalizeUsername(rawUsername)
	if err != nil {
		return Conversation{}, err
	}
	tx, err := s.relationshipTx(ctx)
	if err != nil {
		return Conversation{}, err
	}
	defer tx.Rollback(ctx)

	var target string
	err = tx.QueryRow(ctx, `
SELECT p.user_id
FROM profiles p
JOIN users tu ON tu.id = p.user_id AND tu.status = 'active'
JOIN users vu ON vu.id = $2::uuid AND vu.status = 'active'
WHERE p.username = $1`, username, userID).Scan(&target)
	if errors.Is(err, pgx.ErrNoRows) {
		return Conversation{}, ErrNotFound
	}
	if err != nil {
		return Conversation{}, err
	}
	if target == userID {
		return Conversation{}, ErrCannotMessageSelf
	}
	var blocked bool
	if err = tx.QueryRow(ctx, `
SELECT EXISTS(
  SELECT 1 FROM user_blocks
  WHERE (blocker_id = $1::uuid AND blocked_id = $2::uuid)
     OR (blocker_id = $2::uuid AND blocked_id = $1::uuid)
)`, userID, target).Scan(&blocked); err != nil {
		return Conversation{}, err
	}
	if blocked {
		return Conversation{}, ErrNotFound
	}
	var id string
	err = tx.QueryRow(ctx, `
INSERT INTO conversations(user_low, user_high)
VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid))
ON CONFLICT (user_low, user_high) DO UPDATE SET user_low = EXCLUDED.user_low
RETURNING id`, userID, target).Scan(&id)
	if err != nil {
		return Conversation{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		return Conversation{}, err
	}
	return s.Conversation(ctx, userID, id)
}

func (s *Service) Conversations(ctx context.Context, viewerID, rawCursor string, limit int) (ConversationPage, error) {
	if limit < 1 || limit > MaxPageSize {
		return ConversationPage{}, ErrInvalidLimit
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return ConversationPage{}, err
	}
	var cursorTime, cursorID any
	if cursor != nil {
		cursorTime, cursorID = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `SELECT `+conversationSelect+`
FROM conversations c
JOIN profiles peer ON peer.user_id = `+conversationPeer+`
JOIN users pu ON pu.id = peer.user_id AND pu.status = 'active'
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
`+conversationLastMessageJoin+`
WHERE (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND c.last_message_at IS NOT NULL
  AND `+conversationUnblocked+`
  AND ($2::timestamptz IS NULL OR (c.last_message_at, c.id) < ($2::timestamptz, $3::uuid))
ORDER BY c.last_message_at DESC, c.id DESC
LIMIT $4`, viewerID, cursorTime, cursorID, limit+1)
	if err != nil {
		return ConversationPage{}, err
	}
	defer rows.Close()
	page := ConversationPage{Conversations: make([]Conversation, 0, limit)}
	var lastUpdated time.Time
	var lastID string
	hasMore := false
	for rows.Next() {
		if len(page.Conversations) == limit {
			hasMore = true
			break
		}
		conversation, err := s.scanConversation(rows, viewerID)
		if err != nil {
			return ConversationPage{}, err
		}
		page.Conversations = append(page.Conversations, conversation)
		lastUpdated, lastID = conversation.UpdatedAt, conversation.ID
	}
	if err := rows.Err(); err != nil {
		return ConversationPage{}, err
	}
	if hasMore {
		page.NextCursor = encodeCursor(lastUpdated, lastID)
	}
	return page, nil
}

func (s *Service) requireConversation(ctx context.Context, viewerID, conversationID string) error {
	if !validUUID(conversationID) {
		return ErrNotFound
	}
	var allowed bool
	err := s.DB.QueryRow(ctx, `
SELECT EXISTS(
  SELECT 1 FROM conversations c
  JOIN users vu ON vu.id = $2::uuid AND vu.status = 'active'
  JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
  WHERE c.id = $1::uuid AND (c.user_low = $2::uuid OR c.user_high = $2::uuid)
    AND `+conversationUnblocked+`
)`, conversationID, viewerID).Scan(&allowed)
	if err != nil {
		return err
	}
	if !allowed {
		return ErrNotFound
	}
	return nil
}

func (s *Service) Messages(ctx context.Context, viewerID, conversationID, rawCursor string, limit int) (MessagePage, error) {
	if limit < 1 || limit > MaxPageSize {
		return MessagePage{}, ErrInvalidLimit
	}
	if !validUUID(conversationID) {
		return MessagePage{}, ErrNotFound
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return MessagePage{}, err
	}
	if err = s.requireConversation(ctx, viewerID, conversationID); err != nil {
		return MessagePage{}, err
	}
	var cursorTime, cursorID any
	if cursor != nil {
		cursorTime, cursorID = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `
SELECT m.id, m.conversation_id, m.sender_id, m.body, m.created_at, m.read_at IS NOT NULL
FROM messages m
WHERE m.conversation_id = $1::uuid
  AND ($2::timestamptz IS NULL OR (m.created_at, m.id) < ($2::timestamptz, $3::uuid))
ORDER BY m.created_at DESC, m.id DESC
LIMIT $4`, conversationID, cursorTime, cursorID, limit+1)
	if err != nil {
		return MessagePage{}, err
	}
	defer rows.Close()
	page := MessagePage{Messages: make([]Message, 0, limit)}
	var lastCreated time.Time
	var lastID string
	hasMore := false
	for rows.Next() {
		if len(page.Messages) == limit {
			hasMore = true
			break
		}
		var message Message
		if err := rows.Scan(&message.ID, &message.ConversationID, &message.SenderID, &message.Body,
			&message.CreatedAt, &message.Read); err != nil {
			return MessagePage{}, err
		}
		message.IsMine = message.SenderID == viewerID
		page.Messages = append(page.Messages, message)
		lastCreated, lastID = message.CreatedAt, message.ID
	}
	if err := rows.Err(); err != nil {
		return MessagePage{}, err
	}
	if hasMore {
		page.NextCursor = encodeCursor(lastCreated, lastID)
	}
	return page, nil
}

func (s *Service) SendMessage(ctx context.Context, userID, conversationID, rawBody string) (Message, error) {
	body, err := ValidateMessage(rawBody)
	if err != nil {
		return Message{}, err
	}
	if !validUUID(conversationID) {
		return Message{}, ErrNotFound
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return Message{}, err
	}
	defer tx.Rollback(ctx)

	// Lock the conversation so last_message_at always follows insert order and
	// a concurrent block either deletes the thread before this send or after it.
	var locked string
	err = tx.QueryRow(ctx, `
SELECT c.id
FROM conversations c
JOIN users vu ON vu.id = $2::uuid AND vu.status = 'active'
JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
WHERE c.id = $1::uuid AND (c.user_low = $2::uuid OR c.user_high = $2::uuid)
  AND `+conversationUnblocked+`
FOR UPDATE OF c`, conversationID, userID).Scan(&locked)
	if errors.Is(err, pgx.ErrNoRows) {
		return Message{}, ErrNotFound
	}
	if err != nil {
		return Message{}, err
	}
	var message Message
	err = tx.QueryRow(ctx, `
INSERT INTO messages(conversation_id, sender_id, body)
VALUES ($1::uuid, $2::uuid, $3)
RETURNING id, conversation_id, sender_id, body, created_at, read_at IS NOT NULL`,
		conversationID, userID, body).Scan(&message.ID, &message.ConversationID, &message.SenderID,
		&message.Body, &message.CreatedAt, &message.Read)
	if err != nil {
		return Message{}, err
	}
	message.IsMine = true
	if _, err = tx.Exec(ctx, `
UPDATE conversations
SET last_message_at = GREATEST(COALESCE(last_message_at, $2::timestamptz), $2::timestamptz)
WHERE id = $1::uuid`, conversationID, message.CreatedAt); err != nil {
		return Message{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		return Message{}, err
	}
	return message, nil
}

func (s *Service) MarkConversationRead(ctx context.Context, viewerID, conversationID string) error {
	if err := s.requireConversation(ctx, viewerID, conversationID); err != nil {
		return err
	}
	_, err := s.DB.Exec(ctx, `
UPDATE messages
SET read_at = COALESCE(read_at, now())
WHERE conversation_id = $1::uuid AND sender_id <> $2::uuid AND read_at IS NULL`, conversationID, viewerID)
	return err
}

func (s *Service) UnreadMessageCount(ctx context.Context, viewerID string) (int64, error) {
	var count int64
	err := s.DB.QueryRow(ctx, `
SELECT count(*)
FROM messages m
JOIN conversations c ON c.id = m.conversation_id
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
WHERE m.read_at IS NULL AND m.sender_id <> $1::uuid
  AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked, viewerID).Scan(&count)
	return count, err
}
