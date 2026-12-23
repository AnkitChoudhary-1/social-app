package social

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

const shareLinkLifetime = 7 * 24 * time.Hour

var (
	ErrInvalidShareChannel = errors.New("invalid share channel")
	ErrPrivatePostShare    = errors.New("cannot share private post externally")
)

type ShareResult struct {
	ShareURL       string     `json:"share_url,omitempty"`
	ShareCount     int64      `json:"share_count"`
	ExpiresAt      *time.Time `json:"expires_at,omitempty"`
	Private        bool       `json:"private"`
	ConversationID string     `json:"conversation_id,omitempty"`
	MessageID      string     `json:"message_id,omitempty"`
}

type SharedPostPreview struct {
	PostID            string    `json:"post_id"`
	Caption           string    `json:"caption"`
	ImageKey          string    `json:"-"`
	CreatedAt         time.Time `json:"created_at"`
	AuthorUsername    string    `json:"author_username"`
	AuthorDisplayName string    `json:"author_display_name"`
}

func newShareToken() (raw string, hash []byte, err error) {
	buf := make([]byte, 32)
	if _, err = rand.Read(buf); err != nil {
		return "", nil, err
	}
	raw = base64.RawURLEncoding.EncodeToString(buf)
	sum := sha256.Sum256([]byte(raw))
	return raw, sum[:], nil
}

func hashShareToken(raw string) []byte {
	sum := sha256.Sum256([]byte(raw))
	return sum[:]
}

func (s *Service) shareCount(ctx context.Context, postID string) (int64, error) {
	var count int64
	err := s.DB.QueryRow(ctx, `SELECT count(*) FROM post_shares WHERE post_id = $1`, postID).Scan(&count)
	return count, err
}

// SharePost records a share event for a visible post. External shares mint a
// 7-day opaque link only when the post owner's profile is public, so private
// accounts never leak content outside approved followers. Message shares send
// the post inside a 1-to-1 conversation only if the recipient can view it.
func (s *Service) SharePost(ctx context.Context, userID, postID, channel, recipientUsername, publicBaseURL string) (ShareResult, error) {
	if !validUUID(postID) {
		return ShareResult{}, ErrNotFound
	}
	channel = strings.ToLower(strings.TrimSpace(channel))
	if channel == "" {
		channel = "external"
	}
	if channel != "external" && channel != "message" {
		return ShareResult{}, ErrInvalidShareChannel
	}

	var ownerID, authorUsername, authorDisplayName, caption string
	var isPrivate bool
	err := s.DB.QueryRow(ctx, `
SELECT p.user_id, pr.username, pr.display_name, p.caption, pr.is_private
FROM posts p
JOIN profiles pr ON pr.user_id = p.user_id
WHERE p.id = $1 AND can_view_content($2, p.user_id)`, postID, userID).Scan(
		&ownerID, &authorUsername, &authorDisplayName, &caption, &isPrivate,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return ShareResult{}, ErrNotFound
	}
	if err != nil {
		return ShareResult{}, err
	}

	if channel == "external" {
		tx, err := s.DB.Begin(ctx)
		if err != nil {
			return ShareResult{}, err
		}
		defer tx.Rollback(ctx)
		var result ShareResult
		result.Private = isPrivate
		if _, err = tx.Exec(ctx, `INSERT INTO post_shares(post_id, user_id, channel) VALUES($1, $2, 'external')`, postID, userID); err != nil {
			return ShareResult{}, err
		}
		if !isPrivate {
			token, tokenHash, err := newShareToken()
			if err != nil {
				return ShareResult{}, err
			}
			expiresAt := time.Now().UTC().Add(shareLinkLifetime)
			if _, err = tx.Exec(ctx, `
INSERT INTO post_share_links(token_hash, post_id, created_by, expires_at)
VALUES($1, $2, $3, $4)`, tokenHash, postID, userID, expiresAt); err != nil {
				return ShareResult{}, err
			}
			result.ExpiresAt = &expiresAt
			base := strings.TrimRight(publicBaseURL, "/")
			if base != "" {
				result.ShareURL = base + "/p/" + token
			} else {
				result.ShareURL = "/p/" + token
			}
		}
		if err = tx.QueryRow(ctx, `SELECT count(*) FROM post_shares WHERE post_id = $1`, postID).Scan(&result.ShareCount); err != nil {
			return ShareResult{}, err
		}
		if err = tx.Commit(ctx); err != nil {
			return ShareResult{}, err
		}
		return result, nil
	}

	// channel == "message"
	recipientID, err := s.targetUserID(ctx, recipientUsername)
	if err != nil {
		return ShareResult{}, err
	}
	if recipientID == userID {
		return ShareResult{}, ErrCannotMessageSelf
	}
	var allowed bool
	if err = s.DB.QueryRow(ctx, `
SELECT can_view_content($1, $2)
  AND NOT EXISTS (
    SELECT 1 FROM user_blocks
    WHERE (blocker_id = $3 AND blocked_id = $1)
       OR (blocker_id = $1 AND blocked_id = $3)
  )`, recipientID, ownerID, userID).Scan(&allowed); err != nil {
		return ShareResult{}, err
	}
	if !allowed {
		return ShareResult{}, ErrNotFound
	}
	convo, err := s.CreateConversation(ctx, userID, recipientUsername)
	if err != nil {
		return ShareResult{}, err
	}
	label := "@" + authorUsername
	if authorDisplayName != "" {
		label = authorDisplayName + " (@" + authorUsername + ")"
	}
	body := "Shared a post by " + label
	if caption != "" {
		trimmed := caption
		if len(trimmed) > 200 {
			trimmed = trimmed[:200] + "…"
		}
		body += ": " + trimmed
	}
	var shareURL string
	var expiresAt time.Time
	if !isPrivate {
		token, tokenHash, err := newShareToken()
		if err != nil {
			return ShareResult{}, err
		}
		expiresAt = time.Now().UTC().Add(shareLinkLifetime)
		if _, err = s.DB.Exec(ctx, `
INSERT INTO post_share_links(token_hash, post_id, created_by, expires_at)
VALUES($1, $2, $3, $4)`, tokenHash, postID, userID, expiresAt); err != nil {
			return ShareResult{}, err
		}
		base := strings.TrimRight(publicBaseURL, "/")
		if base != "" {
			shareURL = base + "/p/" + token
		} else {
			shareURL = "/p/" + token
		}
		body += "\n" + shareURL
	}
	msg, err := s.SendMessage(ctx, userID, convo.ID, body)
	if err != nil {
		return ShareResult{}, err
	}
	if _, err = s.DB.Exec(ctx, `
INSERT INTO post_shares(post_id, user_id, recipient_id, channel)
VALUES($1, $2, $3, 'message')`, postID, userID, recipientID); err != nil {
		return ShareResult{}, err
	}
	count, err := s.shareCount(ctx, postID)
	if err != nil {
		return ShareResult{}, err
	}
	result := ShareResult{
		ShareURL:       shareURL,
		ShareCount:     count,
		Private:        isPrivate,
		ConversationID: convo.ID,
		MessageID:      msg.ID,
	}
	if !isPrivate {
		result.ExpiresAt = &expiresAt
	}
	return result, nil
}

// SharedPostByToken resolves an active, unexpired share link only when the
// post owner is still active and public.
func (s *Service) SharedPostByToken(ctx context.Context, rawToken string) (SharedPostPreview, error) {
	if len(rawToken) < 40 || len(rawToken) > 128 {
		return SharedPostPreview{}, ErrNotFound
	}
	var preview SharedPostPreview
	err := s.DB.QueryRow(ctx, `
SELECT p.id, p.caption, p.image_key, p.created_at, pr.username, pr.display_name
FROM post_share_links sl
JOIN posts p ON p.id = sl.post_id
JOIN profiles pr ON pr.user_id = p.user_id
JOIN users u ON u.id = p.user_id
WHERE sl.token_hash = $1
  AND sl.revoked_at IS NULL
  AND sl.expires_at > now()
  AND u.status = 'active'
  AND pr.is_private = false`, hashShareToken(rawToken)).Scan(
		&preview.PostID, &preview.Caption, &preview.ImageKey,
		&preview.CreatedAt, &preview.AuthorUsername, &preview.AuthorDisplayName,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return SharedPostPreview{}, ErrNotFound
	}
	return preview, err
}

// RevokePostShareLinks lets a post owner immediately invalidate every external
// share link created for their post.
func (s *Service) RevokePostShareLinks(ctx context.Context, userID, postID string) error {
	if !validUUID(postID) {
		return ErrNotFound
	}
	var ownerID string
	err := s.DB.QueryRow(ctx, `SELECT user_id FROM posts WHERE id = $1`, postID).Scan(&ownerID)
	if errors.Is(err, pgx.ErrNoRows) || ownerID != userID {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	_, err = s.DB.Exec(ctx, `
UPDATE post_share_links
SET revoked_at = COALESCE(revoked_at, now())
WHERE post_id = $1 AND revoked_at IS NULL`, postID)
	return err
}
