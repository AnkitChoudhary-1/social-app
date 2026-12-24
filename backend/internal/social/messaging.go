package social

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
)

type MessageReaction struct {
	Emoji  string `json:"emoji"`
	Count  int    `json:"count"`
	IsMine bool   `json:"is_mine"`
}

type ReplyPreview struct {
	ID          string `json:"id"`
	SenderID    string `json:"sender_id"`
	Body        string `json:"body"`
	MessageType string `json:"message_type"`
	Unsent      bool   `json:"unsent"`
}

type MessageSharedPost struct {
	ID                string `json:"id"`
	AuthorUsername    string `json:"author_username"`
	AuthorDisplayName string `json:"author_display_name"`
	Caption           string `json:"caption"`
	ImageURL          string `json:"image_url"`
}

type MessagePreview struct {
	ID          string    `json:"id"`
	Body        string    `json:"body"`
	MessageType string    `json:"message_type"`
	Unsent      bool      `json:"unsent"`
	SenderID    string    `json:"sender_id"`
	IsMine      bool      `json:"is_mine"`
	Read        bool      `json:"read"`
	CreatedAt   time.Time `json:"created_at"`
}

type Conversation struct {
	ID           string          `json:"id"`
	User         Author          `json:"user"`
	LastMessage  *MessagePreview `json:"last_message,omitempty"`
	UnreadCount  int64           `json:"unread_count"`
	IsActive     bool            `json:"is_active"`
	LastActiveAt *time.Time      `json:"last_active_at,omitempty"`
	CreatedAt    time.Time       `json:"created_at"`
	UpdatedAt    time.Time       `json:"updated_at"`
}

type ConversationPage struct {
	Conversations []Conversation `json:"conversations"`
	NextCursor    string         `json:"next_cursor,omitempty"`
}

type Message struct {
	ID             string             `json:"id"`
	ConversationID string             `json:"conversation_id"`
	SenderID       string             `json:"sender_id"`
	MessageType    string             `json:"message_type"`
	Body           string             `json:"body"`
	MediaURL       string             `json:"media_url,omitempty"`
	MediaWidth     int                `json:"media_width,omitempty"`
	MediaHeight    int                `json:"media_height,omitempty"`
	ReplyTo        *ReplyPreview      `json:"reply_to,omitempty"`
	SharedPost     *MessageSharedPost `json:"shared_post,omitempty"`
	Reactions      []MessageReaction  `json:"reactions,omitempty"`
	EditedAt       *time.Time         `json:"edited_at,omitempty"`
	Unsent         bool               `json:"unsent"`
	Read           bool               `json:"read"`
	IsMine         bool               `json:"is_mine"`
	CreatedAt      time.Time          `json:"created_at"`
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
  COALESCE(lm.id::text, ''), COALESCE(left(lm.body, 160), ''), COALESCE(lm.message_type, 'text'),
  lm.deleted_at IS NOT NULL, COALESCE(lm.sender_id::text, ''),
  lm.read_at IS NOT NULL, COALESCE(lm.created_at, c.created_at),
  (SELECT count(*) FROM messages m
    WHERE m.conversation_id = c.id AND m.sender_id <> $1::uuid AND m.read_at IS NULL AND m.deleted_at IS NULL)`

const conversationLastMessageJoin = `
LEFT JOIN LATERAL (
  SELECT id, body, message_type, deleted_at, sender_id, created_at, read_at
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

const messageSelect = `
  m.id, m.conversation_id, m.sender_id, m.message_type, m.body,
  m.media_key, m.media_width, m.media_height, m.edited_at, m.deleted_at IS NOT NULL,
  m.created_at, m.read_at IS NOT NULL,
  COALESCE(rp.id::text, ''), COALESCE(rp.sender_id::text, ''),
  COALESCE(left(rp.body, 120), ''), COALESCE(rp.message_type, ''), rp.deleted_at IS NOT NULL,
  COALESCE(sp.id::text, ''), COALESCE(spa.username, ''), COALESCE(spa.display_name, ''),
  COALESCE(left(sp.caption, 140), '')`

const messageJoins = `
  LEFT JOIN messages rp ON rp.id = m.reply_to_id AND rp.conversation_id = m.conversation_id
  LEFT JOIN posts sp ON sp.id = m.shared_post_id
  LEFT JOIN profiles spa ON spa.user_id = sp.user_id`

func messageMediaURL(id string) string {
	return "/v1/messages/" + id + "/media"
}

func scanMessageRow(row rowScanner, viewerID string) (Message, error) {
	var m Message
	var mediaKey string
	var replyID, replySender, replyBody, replyType string
	var replyUnsent bool
	var spID, spUser, spDisplay, spCaption string
	if err := row.Scan(
		&m.ID, &m.ConversationID, &m.SenderID, &m.MessageType, &m.Body,
		&mediaKey, &m.MediaWidth, &m.MediaHeight, &m.EditedAt, &m.Unsent,
		&m.CreatedAt, &m.Read,
		&replyID, &replySender, &replyBody, &replyType, &replyUnsent,
		&spID, &spUser, &spDisplay, &spCaption,
	); err != nil {
		return Message{}, err
	}
	m.IsMine = m.SenderID == viewerID
	if !m.Unsent && mediaKey != "" {
		m.MediaURL = messageMediaURL(m.ID)
	} else {
		m.MediaWidth = 0
		m.MediaHeight = 0
	}
	if m.Unsent {
		m.Body = ""
		m.SharedPost = nil
	}
	if replyID != "" {
		if replyUnsent {
			replyBody = ""
		}
		m.ReplyTo = &ReplyPreview{
			ID:          replyID,
			SenderID:    replySender,
			Body:        replyBody,
			MessageType: replyType,
			Unsent:      replyUnsent,
		}
	}
	if !m.Unsent && spID != "" {
		m.SharedPost = &MessageSharedPost{
			ID:                spID,
			AuthorUsername:    spUser,
			AuthorDisplayName: spDisplay,
			Caption:           spCaption,
			ImageURL:          "/v1/posts/" + spID + "/image",
		}
	}
	return m, nil
}

func (s *Service) attachReactions(ctx context.Context, viewerID string, msgs []Message) error {
	if len(msgs) == 0 {
		return nil
	}
	ids := make([]string, len(msgs))
	idx := make(map[string]int, len(msgs))
	for i, m := range msgs {
		ids[i] = m.ID
		idx[m.ID] = i
	}
	rows, err := s.DB.Query(ctx, `
SELECT message_id, emoji, count(*)::int, bool_or(user_id = $2::uuid)
FROM message_reactions
WHERE message_id = ANY($1::uuid[])
GROUP BY message_id, emoji
ORDER BY min(created_at) ASC`, ids, viewerID)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var messageID string
		var r MessageReaction
		if err := rows.Scan(&messageID, &r.Emoji, &r.Count, &r.IsMine); err != nil {
			return err
		}
		if pos, ok := idx[messageID]; ok {
			msgs[pos].Reactions = append(msgs[pos].Reactions, r)
		}
	}
	return rows.Err()
}

func (s *Service) getMessageForViewer(ctx context.Context, viewerID, messageID string) (Message, error) {
	if !validUUID(messageID) {
		return Message{}, ErrNotFound
	}
	row := s.DB.QueryRow(ctx, `
SELECT `+messageSelect+`
FROM messages m
JOIN conversations c ON c.id = m.conversation_id
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
`+messageJoins+`
WHERE m.id = $2::uuid
  AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked, viewerID, messageID)
	m, err := scanMessageRow(row, viewerID)
	if errors.Is(err, pgx.ErrNoRows) {
		return Message{}, ErrNotFound
	}
	if err != nil {
		return Message{}, err
	}
	list := []Message{m}
	if err := s.attachReactions(ctx, viewerID, list); err != nil {
		return Message{}, err
	}
	return list[0], nil
}

func (s *Service) ConversationParticipants(ctx context.Context, conversationID string) (string, string, error) {
	if !validUUID(conversationID) {
		return "", "", ErrNotFound
	}
	var low, high string
	err := s.DB.QueryRow(ctx, `SELECT user_low, user_high FROM conversations WHERE id = $1::uuid`, conversationID).Scan(&low, &high)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", "", ErrNotFound
	}
	return low, high, err
}

func (s *Service) scanConversation(row rowScanner, viewerID string) (Conversation, error) {
	var conversation Conversation
	var avatarKey, lastID, lastBody, lastType, lastSender string
	var lastUnsent, lastRead bool
	var lastCreated time.Time
	if err := row.Scan(
		&conversation.ID, &conversation.CreatedAt, &conversation.UpdatedAt,
		&conversation.User.UserID, &conversation.User.Username, &conversation.User.DisplayName, &avatarKey,
		&lastID, &lastBody, &lastType, &lastUnsent, &lastSender, &lastRead, &lastCreated, &conversation.UnreadCount,
	); err != nil {
		return Conversation{}, err
	}
	var err error
	conversation.User.AvatarURL, err = s.avatarURL(avatarKey)
	if err != nil {
		return Conversation{}, err
	}
	if lastID != "" {
		if lastUnsent {
			lastBody = ""
		}
		conversation.LastMessage = &MessagePreview{
			ID:          lastID,
			Body:        lastBody,
			MessageType: lastType,
			Unsent:      lastUnsent,
			SenderID:    lastSender,
			IsMine:      lastSender == viewerID,
			Read:        lastRead,
			CreatedAt:   lastCreated,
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
  JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
  JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
  WHERE c.id = $2::uuid AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
    AND `+conversationUnblocked+`
)`, viewerID, conversationID).Scan(&allowed)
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
SELECT `+messageSelect+`
FROM messages m
`+messageJoins+`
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
		message, err := scanMessageRow(rows, viewerID)
		if err != nil {
			return MessagePage{}, err
		}
		page.Messages = append(page.Messages, message)
		lastCreated, lastID = message.CreatedAt, message.ID
	}
	if err := rows.Err(); err != nil {
		return MessagePage{}, err
	}
	if err := s.attachReactions(ctx, viewerID, page.Messages); err != nil {
		return MessagePage{}, err
	}
	if hasMore {
		page.NextCursor = encodeCursor(lastCreated, lastID)
	}
	return page, nil
}

func (s *Service) validateReplyTo(ctx context.Context, tx pgx.Tx, conversationID, replyToID string) (any, error) {
	trimmed := strings.TrimSpace(replyToID)
	if trimmed == "" {
		return nil, nil
	}
	if !validUUID(trimmed) {
		return nil, ErrNotFound
	}
	var exists bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM messages WHERE id = $1::uuid AND conversation_id = $2::uuid)`,
		trimmed, conversationID).Scan(&exists); err != nil {
		return nil, err
	}
	if !exists {
		return nil, ErrNotFound
	}
	return trimmed, nil
}

func (s *Service) SendMessage(ctx context.Context, userID, conversationID, rawBody string, replyToID ...string) (Message, error) {
	body, err := ValidateMessage(rawBody)
	if err != nil {
		return Message{}, err
	}
	if !validUUID(conversationID) {
		return Message{}, ErrNotFound
	}
	var rawReply string
	if len(replyToID) > 0 {
		rawReply = replyToID[0]
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return Message{}, err
	}
	defer tx.Rollback(ctx)

	var locked string
	err = tx.QueryRow(ctx, `
SELECT c.id
FROM conversations c
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
WHERE c.id = $2::uuid AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked+`
FOR UPDATE OF c`, userID, conversationID).Scan(&locked)
	if errors.Is(err, pgx.ErrNoRows) {
		return Message{}, ErrNotFound
	}
	if err != nil {
		return Message{}, err
	}
	replyArg, err := s.validateReplyTo(ctx, tx, conversationID, rawReply)
	if err != nil {
		return Message{}, err
	}
	var messageID string
	var createdAt time.Time
	err = tx.QueryRow(ctx, `
INSERT INTO messages(conversation_id, sender_id, message_type, body, reply_to_id)
VALUES ($1::uuid, $2::uuid, 'text', $3, $4::uuid)
RETURNING id, created_at`,
		conversationID, userID, body, replyArg).Scan(&messageID, &createdAt)
	if err != nil {
		return Message{}, err
	}
	if _, err = tx.Exec(ctx, `
UPDATE conversations
SET last_message_at = GREATEST(COALESCE(last_message_at, $2::timestamptz), $2::timestamptz)
WHERE id = $1::uuid`, conversationID, createdAt); err != nil {
		return Message{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		return Message{}, err
	}
	return s.getMessageForViewer(ctx, userID, messageID)
}

func (s *Service) SendMediaMessage(ctx context.Context, userID, conversationID, rawCaption, rawReply string, image []byte) (Message, error) {
	if s.Media == nil {
		return Message{}, ErrMediaNotConfigured
	}
	if !validUUID(conversationID) {
		return Message{}, ErrNotFound
	}
	caption := strings.TrimSpace(rawCaption)
	if utf8.RuneCountInString(caption) > 2000 {
		return Message{}, ErrInvalidMessage
	}
	if err := s.requireConversation(ctx, userID, conversationID); err != nil {
		return Message{}, err
	}
	var key, contentType, messageType string
	var mediaData []byte
	var width, height int
	var err error
	if ext, ct, verr := ValidateVideo(image); verr == nil {
		messageType = "video"
		contentType = ct
		mediaData = image
		key, err = newObjectKey(ext)
		if err != nil {
			return Message{}, err
		}
	} else {
		img, ierr := ValidateAndSanitizeImageWithSize(image)
		if ierr != nil {
			return Message{}, ierr
		}
		messageType = "image"
		contentType = img.ContentType
		mediaData = img.Data
		width = img.Width
		height = img.Height
		key, err = newObjectKey(img.Extension)
		if err != nil {
			return Message{}, err
		}
	}
	if err = s.Media.Put(ctx, key, contentType, mediaData); err != nil {
		return Message{}, err
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		_ = s.Media.Delete(ctx, key)
		return Message{}, err
	}
	defer tx.Rollback(ctx)

	var locked string
	err = tx.QueryRow(ctx, `
SELECT c.id
FROM conversations c
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
WHERE c.id = $2::uuid AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked+`
FOR UPDATE OF c`, userID, conversationID).Scan(&locked)
	if err != nil {
		_ = s.Media.Delete(ctx, key)
		if errors.Is(err, pgx.ErrNoRows) {
			return Message{}, ErrNotFound
		}
		return Message{}, err
	}
	replyArg, err := s.validateReplyTo(ctx, tx, conversationID, rawReply)
	if err != nil {
		_ = s.Media.Delete(ctx, key)
		return Message{}, err
	}
	var messageID string
	var createdAt time.Time
	err = tx.QueryRow(ctx, `
INSERT INTO messages(conversation_id, sender_id, message_type, body, media_key, media_width, media_height, reply_to_id)
VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8::uuid)
RETURNING id, created_at`,
		conversationID, userID, messageType, caption, key, width, height, replyArg).Scan(&messageID, &createdAt)
	if err != nil {
		_ = s.Media.Delete(ctx, key)
		return Message{}, err
	}
	if _, err = tx.Exec(ctx, `
UPDATE conversations
SET last_message_at = GREATEST(COALESCE(last_message_at, $2::timestamptz), $2::timestamptz)
WHERE id = $1::uuid`, conversationID, createdAt); err != nil {
		_ = s.Media.Delete(ctx, key)
		return Message{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		_ = s.Media.Delete(ctx, key)
		return Message{}, err
	}
	return s.getMessageForViewer(ctx, userID, messageID)
}

func (s *Service) MessageMedia(ctx context.Context, viewerID, messageID string) ([]byte, string, error) {
	if s.Media == nil {
		return nil, "", ErrMediaNotConfigured
	}
	if !validUUID(messageID) {
		return nil, "", ErrNotFound
	}
	var key string
	err := s.DB.QueryRow(ctx, `
SELECT m.media_key
FROM messages m
JOIN conversations c ON c.id = m.conversation_id
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
WHERE m.id = $2::uuid AND m.deleted_at IS NULL AND m.media_key <> ''
  AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked, viewerID, messageID).Scan(&key)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", ErrNotFound
	}
	if err != nil {
		return nil, "", err
	}
	reader, ok := s.Media.(interface {
		Open(context.Context, string) (io.ReadCloser, error)
	})
	if !ok {
		return nil, "", ErrMediaNotConfigured
	}
	rc, err := reader.Open(ctx, key)
	if err != nil {
		return nil, "", fmt.Errorf("fetch message media: %w", err)
	}
	defer rc.Close()
	data, err := io.ReadAll(io.LimitReader(rc, MaxVideoBytes+1))
	if err != nil {
		return nil, "", fmt.Errorf("read message media: %w", err)
	}
	if len(data) > MaxVideoBytes {
		return nil, "", ErrImageTooLarge
	}
	contentType := http.DetectContentType(data)
	switch {
	case strings.HasSuffix(key, ".mp4"):
		contentType = "video/mp4"
	case strings.HasSuffix(key, ".webm"):
		contentType = "video/webm"
	case strings.HasSuffix(key, ".mov"):
		contentType = "video/quicktime"
	case strings.HasSuffix(key, ".gif"):
		contentType = "image/gif"
	}
	return data, contentType, nil
}

// ForwardMessage copies an existing message into targetConversationID without re-uploading media.
func (s *Service) ForwardMessage(ctx context.Context, userID, sourceMessageID, targetConversationID string) (Message, error) {
	if !validUUID(sourceMessageID) || !validUUID(targetConversationID) {
		return Message{}, ErrNotFound
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return Message{}, err
	}
	defer tx.Rollback(ctx)

	var msgType, body, mediaKey string
	var mediaW, mediaH int
	var sharedPostID *string
	err = tx.QueryRow(ctx, `
SELECT m.message_type, m.body, m.media_key, m.media_width, m.media_height, m.shared_post_id::text
FROM messages m
JOIN conversations c ON c.id = m.conversation_id
WHERE m.id = $1::uuid AND m.deleted_at IS NULL
  AND (c.user_low = $2::uuid OR c.user_high = $2::uuid)
  AND `+conversationUnblocked, sourceMessageID, userID).Scan(
		&msgType, &body, &mediaKey, &mediaW, &mediaH, &sharedPostID,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return Message{}, ErrNotFound
	}
	if err != nil {
		return Message{}, err
	}

	var locked string
	err = tx.QueryRow(ctx, `
SELECT c.id
FROM conversations c
JOIN users vu ON vu.id = $1::uuid AND vu.status = 'active'
JOIN users pu ON pu.id = `+conversationPeer+` AND pu.status = 'active'
WHERE c.id = $2::uuid AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked+`
FOR UPDATE OF c`, userID, targetConversationID).Scan(&locked)
	if errors.Is(err, pgx.ErrNoRows) {
		return Message{}, ErrNotFound
	}
	if err != nil {
		return Message{}, err
	}

	var newID string
	var createdAt time.Time
	err = tx.QueryRow(ctx, `
INSERT INTO messages(conversation_id, sender_id, message_type, body, media_key, media_width, media_height, shared_post_id)
VALUES ($1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8::uuid)
RETURNING id, created_at`,
		targetConversationID, userID, msgType, body, mediaKey, mediaW, mediaH, sharedPostID).Scan(&newID, &createdAt)
	if err != nil {
		return Message{}, err
	}
	if _, err = tx.Exec(ctx, `
UPDATE conversations
SET last_message_at = GREATEST(COALESCE(last_message_at, $2::timestamptz), $2::timestamptz)
WHERE id = $1::uuid`, targetConversationID, createdAt); err != nil {
		return Message{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		return Message{}, err
	}
	return s.getMessageForViewer(ctx, userID, newID)
}

func (s *Service) EditMessage(ctx context.Context, userID, messageID, rawBody string) (Message, error) {
	body, err := ValidateMessage(rawBody)
	if err != nil {
		return Message{}, err
	}
	if !validUUID(messageID) {
		return Message{}, ErrNotFound
	}
	tag, err := s.DB.Exec(ctx, `
UPDATE messages m
SET body = $3, edited_at = now()
FROM conversations c
WHERE m.id = $2::uuid AND m.conversation_id = c.id
  AND m.sender_id = $1::uuid AND m.deleted_at IS NULL AND m.message_type = 'text'
  AND m.created_at > now() - interval '15 minutes'
  AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked, userID, messageID, body)
	if err != nil {
		return Message{}, err
	}
	if tag.RowsAffected() == 0 {
		return Message{}, ErrNotFound
	}
	return s.getMessageForViewer(ctx, userID, messageID)
}

func (s *Service) UnsendMessage(ctx context.Context, userID, messageID string) (Message, error) {
	if !validUUID(messageID) {
		return Message{}, ErrNotFound
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return Message{}, err
	}
	defer tx.Rollback(ctx)

	var oldKey string
	err = tx.QueryRow(ctx, `
SELECT m.media_key
FROM messages m
JOIN conversations c ON c.id = m.conversation_id
WHERE m.id = $2::uuid AND m.sender_id = $1::uuid
  AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked+`
FOR UPDATE OF m`, userID, messageID).Scan(&oldKey)
	if errors.Is(err, pgx.ErrNoRows) {
		return Message{}, ErrNotFound
	}
	if err != nil {
		return Message{}, err
	}
	if _, err = tx.Exec(ctx, `
UPDATE messages
SET body = '', media_key = '', media_width = 0, media_height = 0, shared_post_id = NULL, deleted_at = COALESCE(deleted_at, now())
WHERE id = $1::uuid`, messageID); err != nil {
		return Message{}, err
	}
	if _, err = tx.Exec(ctx, `DELETE FROM message_reactions WHERE message_id = $1::uuid`, messageID); err != nil {
		return Message{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		return Message{}, err
	}
	if oldKey != "" && s.Media != nil {
		_ = s.Media.Delete(ctx, oldKey)
	}
	return s.getMessageForViewer(ctx, userID, messageID)
}

func (s *Service) SetMessageReaction(ctx context.Context, userID, messageID, rawEmoji string) (Message, error) {
	emoji := strings.TrimSpace(rawEmoji)
	n := utf8.RuneCountInString(emoji)
	if n < 1 || n > 8 {
		return Message{}, ErrInvalidMessage
	}
	msg, err := s.getMessageForViewer(ctx, userID, messageID)
	if err != nil {
		return Message{}, err
	}
	if msg.Unsent {
		return Message{}, ErrNotFound
	}
	_, err = s.DB.Exec(ctx, `
INSERT INTO message_reactions(message_id, user_id, emoji)
VALUES ($1::uuid, $2::uuid, $3)
ON CONFLICT (message_id, user_id) DO UPDATE SET emoji = EXCLUDED.emoji, created_at = now()`,
		messageID, userID, emoji)
	if err != nil {
		return Message{}, err
	}
	return s.getMessageForViewer(ctx, userID, messageID)
}

func (s *Service) RemoveMessageReaction(ctx context.Context, userID, messageID string) (Message, error) {
	if _, err := s.getMessageForViewer(ctx, userID, messageID); err != nil {
		return Message{}, err
	}
	if _, err := s.DB.Exec(ctx, `DELETE FROM message_reactions WHERE message_id = $1::uuid AND user_id = $2::uuid`,
		messageID, userID); err != nil {
		return Message{}, err
	}
	return s.getMessageForViewer(ctx, userID, messageID)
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
WHERE m.read_at IS NULL AND m.sender_id <> $1::uuid AND m.deleted_at IS NULL
  AND (c.user_low = $1::uuid OR c.user_high = $1::uuid)
  AND `+conversationUnblocked, viewerID).Scan(&count)
	return count, err
}
