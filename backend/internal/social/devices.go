package social

import (
	"context"
	"strings"
	"time"
)

func (s *Service) RegisterDevice(ctx context.Context, userID, token, platform string) error {
	token = strings.TrimSpace(token)
	if len(token) < 10 || len(token) > 4096 {
		return ErrInvalidMessage
	}
	platform = strings.ToLower(strings.TrimSpace(platform))
	if platform != "android" && platform != "ios" && platform != "web" {
		platform = "android"
	}
	_, err := s.DB.Exec(ctx, `
INSERT INTO device_tokens(user_id, token, platform, updated_at)
VALUES ($1::uuid, $2, $3, now())
ON CONFLICT (token) DO UPDATE
  SET user_id = EXCLUDED.user_id,
      platform = EXCLUDED.platform,
      updated_at = now()`, userID, token, platform)
	return err
}

func (s *Service) UnregisterDevice(ctx context.Context, userID, token string) error {
	token = strings.TrimSpace(token)
	if token == "" {
		return nil
	}
	_, err := s.DB.Exec(ctx, `
DELETE FROM device_tokens WHERE user_id = $1::uuid AND token = $2`, userID, token)
	return err
}

func (s *Service) DeleteDeviceToken(ctx context.Context, token string) error {
	token = strings.TrimSpace(token)
	if token == "" {
		return nil
	}
	_, err := s.DB.Exec(ctx, `DELETE FROM device_tokens WHERE token = $1`, token)
	return err
}

func (s *Service) DeviceTokensForUser(ctx context.Context, userID string) ([]string, error) {
	if !validUUID(userID) {
		return nil, nil
	}
	rows, err := s.DB.Query(ctx, `SELECT token FROM device_tokens WHERE user_id = $1::uuid`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var tokens []string
	for rows.Next() {
		var tok string
		if err := rows.Scan(&tok); err != nil {
			return nil, err
		}
		tokens = append(tokens, tok)
	}
	return tokens, rows.Err()
}

func (s *Service) UsernameByID(ctx context.Context, userID string) string {
	if !validUUID(userID) {
		return ""
	}
	var username string
	_ = s.DB.QueryRow(ctx, `SELECT username FROM profiles WHERE user_id = $1::uuid`, userID).Scan(&username)
	return username
}

func (s *Service) UserIDByUsername(ctx context.Context, username string) string {
	norm, err := NormalizeUsername(username)
	if err != nil {
		return ""
	}
	var id string
	_ = s.DB.QueryRow(ctx, `SELECT user_id FROM profiles WHERE username = $1`, norm).Scan(&id)
	return id
}

func (s *Service) PostOwnerID(ctx context.Context, postID string) string {
	if !validUUID(postID) {
		return ""
	}
	var id string
	_ = s.DB.QueryRow(ctx, `SELECT user_id FROM posts WHERE id = $1::uuid`, postID).Scan(&id)
	return id
}

// ConversationPeerIDs returns all distinct user IDs sharing a conversation with userID.
func (s *Service) ConversationPeerIDs(ctx context.Context, userID string) []string {
	if !validUUID(userID) {
		return nil
	}
	rows, err := s.DB.Query(ctx, `
		SELECT CASE WHEN user_low = $1::uuid THEN user_high::text ELSE user_low::text END
		FROM conversations
		WHERE user_low = $1::uuid OR user_high = $1::uuid
	`, userID)
	if err != nil {
		return nil
	}
	defer rows.Close()
	var peers []string
	for rows.Next() {
		var id string
		if rows.Scan(&id) == nil && id != "" {
			peers = append(peers, id)
		}
	}
	return peers
}

func (s *Service) SetLastActive(ctx context.Context, userID string, seenAt time.Time) {
	if !validUUID(userID) {
		return
	}
	_, _ = s.DB.Exec(ctx, `UPDATE profiles SET last_active_at = $2 WHERE user_id = $1::uuid`, userID, seenAt)
}

func (s *Service) LastActiveAt(ctx context.Context, userID string) *time.Time {
	if !validUUID(userID) {
		return nil
	}
	var seen *time.Time
	if err := s.DB.QueryRow(ctx, `SELECT last_active_at FROM profiles WHERE user_id = $1::uuid`, userID).Scan(&seen); err != nil {
		return nil
	}
	return seen
}

func (s *Service) ShowActiveStatus(ctx context.Context, userID string) bool {
	if !validUUID(userID) {
		return false
	}
	var show bool
	if err := s.DB.QueryRow(ctx, `SELECT show_active_status FROM profiles WHERE user_id = $1::uuid`, userID).Scan(&show); err != nil {
		return true
	}
	return show
}

func (s *Service) LikeComment(ctx context.Context, viewerID, commentID string) (int64, error) {
	if !validUUID(commentID) {
		return 0, ErrNotFound
	}
	var exists bool
	if err := s.DB.QueryRow(ctx, `
SELECT EXISTS(
  SELECT 1 FROM comments c
  JOIN posts p ON p.id = c.post_id
  WHERE c.id = $1::uuid
    AND can_view_content($2::uuid, p.user_id)
    AND NOT EXISTS(SELECT 1 FROM user_blocks b WHERE (b.blocker_id=$2::uuid AND b.blocked_id=c.user_id) OR (b.blocker_id=c.user_id AND b.blocked_id=$2::uuid))
)`, commentID, viewerID).Scan(&exists); err != nil {
		return 0, err
	}
	if !exists {
		return 0, ErrNotFound
	}
	if _, err := s.DB.Exec(ctx, `INSERT INTO comment_likes(comment_id, user_id) VALUES ($1::uuid, $2::uuid) ON CONFLICT DO NOTHING`, commentID, viewerID); err != nil {
		return 0, err
	}
	var count int64
	_ = s.DB.QueryRow(ctx, `SELECT count(*) FROM comment_likes WHERE comment_id = $1::uuid`, commentID).Scan(&count)
	return count, nil
}

func (s *Service) UnlikeComment(ctx context.Context, viewerID, commentID string) (int64, error) {
	if !validUUID(commentID) {
		return 0, ErrNotFound
	}
	if _, err := s.DB.Exec(ctx, `DELETE FROM comment_likes WHERE comment_id = $1::uuid AND user_id = $2::uuid`, commentID, viewerID); err != nil {
		return 0, err
	}
	var count int64
	_ = s.DB.QueryRow(ctx, `SELECT count(*) FROM comment_likes WHERE comment_id = $1::uuid`, commentID).Scan(&count)
	return count, nil
}
