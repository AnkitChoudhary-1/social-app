package social

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
)

// Relationship changes are short and infrequent. Serialize them across API
// instances so approval, privacy changes, cancellation and blocking cannot race.
func (s *Service) relationshipTx(ctx context.Context) (pgx.Tx, error) {
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return nil, err
	}
	if _, err = tx.Exec(ctx, `SELECT pg_advisory_xact_lock(812345679)`); err != nil {
		_ = tx.Rollback(ctx)
		return nil, err
	}
	return tx, nil
}

func postImagePath(id string) string { return "/v1/posts/" + id + "/image" }

func (s *Service) requireContent(ctx context.Context, viewerID, ownerID string) error {
	var allowed bool
	if err := s.DB.QueryRow(ctx, `SELECT can_view_content($1,$2)`, viewerID, ownerID).Scan(&allowed); err != nil {
		return err
	}
	if !allowed {
		return ErrNotFound
	}
	return nil
}

func (s *Service) Post(ctx context.Context, viewerID, postID string) (Post, error) {
	if !validUUID(postID) {
		return Post{}, ErrNotFound
	}
	rows, err := s.DB.Query(ctx, `
 SELECT p.id,p.caption,p.image_key,p.image_width,p.image_height,p.created_at,p.user_id,pr.username,pr.display_name,pr.avatar_key,
 EXISTS(SELECT 1 FROM follows f WHERE f.follower_id=$1 AND f.following_id=p.user_id),
 EXISTS(SELECT 1 FROM follow_requests fr WHERE fr.requester_id=$1 AND fr.recipient_id=p.user_id),
 (p.user_id=$1),
 (SELECT count(*) FROM post_likes l WHERE l.post_id=p.id),
 (SELECT count(*) FROM comments c WHERE c.post_id=p.id),
 (SELECT count(*) FROM post_shares ps WHERE ps.post_id=p.id),
 EXISTS(SELECT 1 FROM post_likes l WHERE l.post_id=p.id AND l.user_id=$1),
 EXISTS(SELECT 1 FROM post_bookmarks b WHERE b.post_id=p.id AND b.user_id=$1)
 FROM posts p JOIN profiles pr ON pr.user_id=p.user_id
 WHERE p.id=$2 AND can_view_content($1,p.user_id)`, viewerID, postID)
	if err != nil {
		return Post{}, err
	}
	defer rows.Close()
	if !rows.Next() {
		if rows.Err() != nil {
			return Post{}, rows.Err()
		}
		return Post{}, ErrNotFound
	}
	post, _, avatarKey, err := scanPost(rows)
	if err != nil {
		return Post{}, err
	}
	post.ImageURL = postImagePath(post.ID)
	post.Author.AvatarURL, err = s.avatarURL(avatarKey)
	return post, err
}

func (s *Service) UpdateCaption(ctx context.Context, userID, postID, caption string) (Post, error) {
	if !validUUID(postID) {
		return Post{}, ErrNotFound
	}
	caption, err := ValidateCaption(caption)
	if err != nil {
		return Post{}, err
	}
	tag, err := s.DB.Exec(ctx, `UPDATE posts SET caption=$3 WHERE id=$1 AND user_id=$2`, postID, userID, caption)
	if err != nil {
		return Post{}, err
	}
	if tag.RowsAffected() == 0 {
		return Post{}, ErrNotFound
	}
	return s.Post(ctx, userID, postID)
}

// ImageKey is resolved only after rechecking the caller's current visibility.
func (s *Service) ImageKey(ctx context.Context, viewerID, postID string) (string, error) {
	if !validUUID(postID) {
		return "", ErrNotFound
	}
	var key string
	err := s.DB.QueryRow(ctx, `SELECT image_key FROM posts WHERE id=$1 AND can_view_content($2,user_id)`, postID, viewerID).Scan(&key)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrNotFound
	}
	return key, err
}

func (s *Service) PostLikes(ctx context.Context, viewerID, postID, rawCursor string, limit int) (UserPage, error) {
	if !validUUID(postID) {
		return UserPage{}, ErrNotFound
	}
	if limit < 1 || limit > MaxPageSize {
		return UserPage{}, ErrInvalidLimit
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return UserPage{}, err
	}
	if err = s.postExists(ctx, viewerID, postID); err != nil {
		return UserPage{}, err
	}
	var at, id any
	if cursor != nil {
		at, id = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `SELECT p.user_id,p.username,p.display_name,p.avatar_key,l.created_at,
 p.is_private,
 EXISTS(SELECT 1 FROM follow_requests fr WHERE fr.requester_id=$4 AND fr.recipient_id=p.user_id),
 can_view_content($4,p.user_id)
 FROM post_likes l JOIN profiles p ON p.user_id=l.user_id JOIN users u ON u.id=p.user_id AND u.status='active'
  WHERE l.post_id=$1 AND ($2::timestamptz IS NULL OR (l.created_at,l.user_id)<($2,$3::uuid))
  AND EXISTS(SELECT 1 FROM posts po WHERE po.id=l.post_id AND can_view_content($4,po.user_id))
 AND NOT EXISTS(SELECT 1 FROM user_blocks b WHERE (b.blocker_id=$4 AND b.blocked_id=p.user_id) OR (b.blocker_id=p.user_id AND b.blocked_id=$4))
 ORDER BY l.created_at DESC,l.user_id DESC LIMIT $5`, postID, at, id, viewerID, limit+1)
	if err != nil {
		return UserPage{}, err
	}
	defer rows.Close()
	page := UserPage{Users: make([]Profile, 0, limit)}
	for rows.Next() {
		if len(page.Users) == limit {
			last := page.Users[len(page.Users)-1]
			page.NextCursor = encodeCursor(last.CreatedAt, last.UserID)
			break
		}
		var p Profile
		var key string
		if err = rows.Scan(&p.UserID, &p.Username, &p.DisplayName, &key, &p.CreatedAt,
			&p.IsPrivate, &p.FollowRequested, &p.CanViewContent); err != nil {
			return UserPage{}, err
		}
		p.IsMe = p.UserID == viewerID
		p.AvatarURL, err = s.avatarURL(key)
		if err != nil {
			return UserPage{}, err
		}
		page.Users = append(page.Users, p)
	}
	return page, rows.Err()
}

func (s *Service) FollowRequests(ctx context.Context, userID, rawCursor string, limit int) (UserPage, error) {
	if limit < 1 || limit > MaxPageSize {
		return UserPage{}, ErrInvalidLimit
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return UserPage{}, err
	}
	var at, id any
	if cursor != nil {
		at, id = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `SELECT p.user_id,p.username,p.display_name,p.avatar_key,fr.created_at,
 p.is_private,
 EXISTS(SELECT 1 FROM follow_requests mine WHERE mine.requester_id=$1 AND mine.recipient_id=p.user_id),
 can_view_content($1,p.user_id)
 FROM follow_requests fr JOIN profiles p ON p.user_id=fr.requester_id JOIN users u ON u.id=p.user_id AND u.status='active'
 WHERE fr.recipient_id=$1 AND ($2::timestamptz IS NULL OR (fr.created_at,fr.requester_id)<($2,$3::uuid))
 AND NOT EXISTS(SELECT 1 FROM user_blocks b WHERE (b.blocker_id=$1 AND b.blocked_id=p.user_id) OR (b.blocker_id=p.user_id AND b.blocked_id=$1))
 ORDER BY fr.created_at DESC,fr.requester_id DESC LIMIT $4`, userID, at, id, limit+1)
	if err != nil {
		return UserPage{}, err
	}
	defer rows.Close()
	page := UserPage{Users: make([]Profile, 0, limit)}
	for rows.Next() {
		if len(page.Users) == limit {
			last := page.Users[len(page.Users)-1]
			page.NextCursor = encodeCursor(last.CreatedAt, last.UserID)
			break
		}
		var p Profile
		var key string
		if err = rows.Scan(&p.UserID, &p.Username, &p.DisplayName, &key, &p.CreatedAt,
			&p.IsPrivate, &p.FollowRequested, &p.CanViewContent); err != nil {
			return UserPage{}, err
		}
		p.AvatarURL, err = s.avatarURL(key)
		if err != nil {
			return UserPage{}, err
		}
		page.Users = append(page.Users, p)
	}
	return page, rows.Err()
}

func (s *Service) RespondFollowRequest(ctx context.Context, userID, requesterID string, accept bool) error {
	if !validUUID(requesterID) {
		return ErrNotFound
	}
	tx, err := s.relationshipTx(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	var found string
	err = tx.QueryRow(ctx, `DELETE FROM follow_requests WHERE requester_id=$1 AND recipient_id=$2 RETURNING requester_id`, requesterID, userID).Scan(&found)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if accept {
		_, err = tx.Exec(ctx, `WITH accepted AS (
   INSERT INTO follows(follower_id,following_id)
   SELECT $1::uuid,$2::uuid WHERE NOT EXISTS(SELECT 1 FROM user_blocks WHERE (blocker_id=$1 AND blocked_id=$2) OR (blocker_id=$2 AND blocked_id=$1))
   AND EXISTS(SELECT 1 FROM users WHERE id=$1 AND status='active')
   ON CONFLICT DO NOTHING RETURNING follower_id,following_id)
   INSERT INTO notifications(recipient_id,actor_id,type) SELECT following_id,follower_id,'follow' FROM accepted ON CONFLICT DO NOTHING`, requesterID, userID)
		if err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}
