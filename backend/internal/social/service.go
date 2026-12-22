package social

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	DefaultPageSize = 20
	MaxPageSize     = 50
)

type Media interface {
	Put(ctx context.Context, key, contentType string, data []byte) error
	Delete(ctx context.Context, key string) error
	URL(key string) (string, error)
}

type Service struct {
	DB    *pgxpool.Pool
	Media Media
	Log   *slog.Logger
}

type Profile struct {
	UserID         string    `json:"user_id"`
	Username       string    `json:"username"`
	DisplayName    string    `json:"display_name"`
	Bio            string    `json:"bio"`
	FollowerCount  int64     `json:"follower_count"`
	FollowingCount int64     `json:"following_count"`
	PostCount      int64     `json:"post_count"`
	IsFollowing    bool      `json:"is_following"`
	IsMe           bool      `json:"is_me"`
	CreatedAt      time.Time `json:"created_at"`
}

type ProfileUpdate struct {
	Username    *string
	DisplayName *string
	Bio         *string
}

type Author struct {
	UserID      string `json:"user_id"`
	Username    string `json:"username"`
	DisplayName string `json:"display_name"`
}

type Post struct {
	ID           string    `json:"id"`
	Caption      string    `json:"caption"`
	ImageURL     string    `json:"image_url"`
	CreatedAt    time.Time `json:"created_at"`
	Author       Author    `json:"author"`
	LikeCount    int64     `json:"like_count"`
	CommentCount int64     `json:"comment_count"`
	Liked        bool      `json:"liked"`
}

type PostPage struct {
	Posts      []Post `json:"posts"`
	NextCursor string `json:"next_cursor,omitempty"`
}

type Comment struct {
	ID        string    `json:"id"`
	PostID    string    `json:"post_id"`
	Body      string    `json:"body"`
	CreatedAt time.Time `json:"created_at"`
	Author    Author    `json:"author"`
	IsMine    bool      `json:"is_mine"`
}

type CommentPage struct {
	Comments   []Comment `json:"comments"`
	NextCursor string    `json:"next_cursor,omitempty"`
}

type UserPage struct {
	Users      []Profile `json:"users"`
	NextCursor string    `json:"next_cursor,omitempty"`
}

type NotificationPost struct {
	ID       string `json:"id"`
	ImageURL string `json:"image_url"`
	Caption  string `json:"caption"`
}

type Notification struct {
	ID             string            `json:"id"`
	Type           string            `json:"type"`
	Actor          Author            `json:"actor"`
	Post           *NotificationPost `json:"post,omitempty"`
	CommentPreview string            `json:"comment_preview,omitempty"`
	Read           bool              `json:"read"`
	CreatedAt      time.Time         `json:"created_at"`
}

type NotificationPage struct {
	Notifications []Notification `json:"notifications"`
	NextCursor    string         `json:"next_cursor,omitempty"`
}

type pageCursor struct {
	CreatedAt time.Time
	ID        string
}

type searchCursor struct {
	Rank     int
	Username string
}

func encodeSearchCursor(rank int, username string) string {
	raw := fmt.Sprintf("search|%d|%s", rank, username)
	return base64.RawURLEncoding.EncodeToString([]byte(raw))
}

func decodeSearchCursor(raw string) (*searchCursor, error) {
	if raw == "" {
		return nil, nil
	}
	decoded, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		return nil, ErrInvalidCursor
	}
	parts := strings.SplitN(string(decoded), "|", 3)
	if len(parts) != 3 || parts[0] != "search" || !usernamePattern.MatchString(parts[2]) {
		return nil, ErrInvalidCursor
	}
	var rank int
	if _, err := fmt.Sscanf(parts[1], "%d", &rank); err != nil || rank < 0 || rank > 3 {
		return nil, ErrInvalidCursor
	}
	// Sscanf accepts trailing junk such as "1abc"; require an exact integer token.
	if fmt.Sprintf("%d", rank) != parts[1] {
		return nil, ErrInvalidCursor
	}
	return &searchCursor{Rank: rank, Username: parts[2]}, nil
}

func encodeCursor(createdAt time.Time, id string) string {
	raw := createdAt.UTC().Format(time.RFC3339Nano) + "|" + id
	return base64.RawURLEncoding.EncodeToString([]byte(raw))
}

func decodeCursor(raw string) (*pageCursor, error) {
	if raw == "" {
		return nil, nil
	}
	decoded, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		return nil, ErrInvalidCursor
	}
	parts := strings.SplitN(string(decoded), "|", 2)
	if len(parts) != 2 || !validUUID(parts[1]) {
		return nil, ErrInvalidCursor
	}
	createdAt, err := time.Parse(time.RFC3339Nano, parts[0])
	if err != nil {
		return nil, ErrInvalidCursor
	}
	return &pageCursor{CreatedAt: createdAt, ID: parts[1]}, nil
}

func validUUID(value string) bool {
	if len(value) != 36 {
		return false
	}
	for i, c := range value {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if c != '-' {
				return false
			}
			continue
		}
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
			return false
		}
	}
	return true
}

func newObjectKey(extension string) (string, error) {
	raw := make([]byte, 16)
	if _, err := rand.Read(raw); err != nil {
		return "", err
	}
	return "posts/" + hex.EncodeToString(raw) + "." + extension, nil
}

func (s *Service) Profile(ctx context.Context, viewerID, username string) (Profile, error) {
	username = strings.ToLower(strings.TrimSpace(username))
	var profile Profile
	err := s.DB.QueryRow(ctx, `
SELECT p.user_id, p.username, p.display_name, p.bio, p.created_at,
  (SELECT count(*) FROM follows f WHERE f.following_id = p.user_id),
  (SELECT count(*) FROM follows f WHERE f.follower_id = p.user_id),
  (SELECT count(*) FROM posts po WHERE po.user_id = p.user_id),
  EXISTS(SELECT 1 FROM follows f WHERE f.follower_id = $1 AND f.following_id = p.user_id)
FROM profiles p
JOIN users u ON u.id = p.user_id AND u.status = 'active'
WHERE p.username = $2`, viewerID, username).Scan(
		&profile.UserID, &profile.Username, &profile.DisplayName, &profile.Bio, &profile.CreatedAt,
		&profile.FollowerCount, &profile.FollowingCount, &profile.PostCount, &profile.IsFollowing,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return Profile{}, ErrNotFound
	}
	if err != nil {
		return Profile{}, err
	}
	profile.IsMe = profile.UserID == viewerID
	return profile, nil
}

func (s *Service) Me(ctx context.Context, userID string) (Profile, error) {
	var profile Profile
	err := s.DB.QueryRow(ctx, `
SELECT p.user_id, p.username, p.display_name, p.bio, p.created_at,
  (SELECT count(*) FROM follows f WHERE f.following_id = p.user_id),
  (SELECT count(*) FROM follows f WHERE f.follower_id = p.user_id),
  (SELECT count(*) FROM posts po WHERE po.user_id = p.user_id),
  EXISTS(SELECT 1 FROM follows f WHERE f.follower_id = $1 AND f.following_id = p.user_id)
FROM profiles p
JOIN users u ON u.id = p.user_id AND u.status = 'active'
WHERE p.user_id = $1`, userID).Scan(
		&profile.UserID, &profile.Username, &profile.DisplayName, &profile.Bio, &profile.CreatedAt,
		&profile.FollowerCount, &profile.FollowingCount, &profile.PostCount, &profile.IsFollowing,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return Profile{}, ErrNotFound
	}
	if err != nil {
		return Profile{}, err
	}
	profile.IsMe = true
	return profile, nil
}

func (s *Service) UpdateProfile(ctx context.Context, userID string, update ProfileUpdate) (Profile, error) {
	var username, displayName, bio string
	err := s.DB.QueryRow(ctx, `SELECT username, display_name, bio FROM profiles WHERE user_id = $1`, userID).
		Scan(&username, &displayName, &bio)
	if errors.Is(err, pgx.ErrNoRows) {
		return Profile{}, ErrNotFound
	}
	if err != nil {
		return Profile{}, err
	}
	if update.Username != nil {
		username, err = NormalizeUsername(*update.Username)
		if err != nil {
			return Profile{}, err
		}
	}
	if update.DisplayName != nil {
		displayName, err = ValidateDisplayName(*update.DisplayName)
		if err != nil {
			return Profile{}, err
		}
	}
	if update.Bio != nil {
		bio, err = ValidateBio(*update.Bio)
		if err != nil {
			return Profile{}, err
		}
	}
	_, err = s.DB.Exec(ctx, `UPDATE profiles SET username = $1, display_name = $2, bio = $3, updated_at = now() WHERE user_id = $4`,
		username, displayName, bio, userID)
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			return Profile{}, ErrUsernameTaken
		}
		return Profile{}, err
	}
	return s.Me(ctx, userID)
}

func (s *Service) targetUserID(ctx context.Context, username string) (string, error) {
	username = strings.ToLower(strings.TrimSpace(username))
	var userID string
	err := s.DB.QueryRow(ctx, `
SELECT p.user_id
FROM profiles p
JOIN users u ON u.id = p.user_id AND u.status = 'active'
WHERE p.username = $1`, username).Scan(&userID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrNotFound
	}
	if err != nil {
		return "", err
	}
	return userID, nil
}

func (s *Service) Follow(ctx context.Context, viewerID, username string) error {
	target, err := s.targetUserID(ctx, username)
	if err != nil {
		return err
	}
	if target == viewerID {
		return ErrCannotFollowSelf
	}
	_, err = s.DB.Exec(ctx, `
WITH followed AS (
  INSERT INTO follows(follower_id, following_id) VALUES($1, $2)
  ON CONFLICT (follower_id, following_id) DO NOTHING
  RETURNING follower_id, following_id
), notified AS (
  INSERT INTO notifications(recipient_id, actor_id, type)
  SELECT following_id, follower_id, 'follow' FROM followed
  WHERE following_id <> follower_id
  ON CONFLICT DO NOTHING
)
SELECT count(*) FROM followed`, viewerID, target)
	return err
}

func (s *Service) Unfollow(ctx context.Context, viewerID, username string) error {
	target, err := s.targetUserID(ctx, username)
	if err != nil {
		return err
	}
	_, err = s.DB.Exec(ctx, `
WITH unfollowed AS (
  DELETE FROM follows WHERE follower_id = $1 AND following_id = $2
  RETURNING follower_id, following_id
), cleaned AS (
  DELETE FROM notifications
  WHERE type = 'follow' AND actor_id = $1 AND recipient_id = $2
)
SELECT count(*) FROM unfollowed`, viewerID, target)
	return err
}

func (s *Service) mediaURL(key string) (string, error) {
	if s.Media == nil {
		return "", nil
	}
	return s.Media.URL(key)
}

func (s *Service) CreatePost(ctx context.Context, userID, caption string, image []byte) (Post, error) {
	if s.Media == nil {
		return Post{}, ErrMediaNotConfigured
	}
	caption, err := ValidateCaption(caption)
	if err != nil {
		return Post{}, err
	}
	extension, contentType, err := ValidateImage(image)
	if err != nil {
		return Post{}, err
	}
	key, err := newObjectKey(extension)
	if err != nil {
		return Post{}, err
	}
	if err = s.Media.Put(ctx, key, contentType, image); err != nil {
		return Post{}, err
	}
	var post Post
	var imageKey string
	err = s.DB.QueryRow(ctx, `
WITH inserted AS (
  INSERT INTO posts(user_id, caption, image_key)
  VALUES($1, $2, $3)
  RETURNING id, user_id, caption, image_key, created_at
)
SELECT i.id, i.caption, i.image_key, i.created_at, p.user_id, p.username, p.display_name
FROM inserted i
JOIN profiles p ON p.user_id = i.user_id`, userID, caption, key).Scan(
		&post.ID, &post.Caption, &imageKey, &post.CreatedAt,
		&post.Author.UserID, &post.Author.Username, &post.Author.DisplayName,
	)
	if err != nil {
		cleanupCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if deleteErr := s.Media.Delete(cleanupCtx, key); deleteErr != nil && s.Log != nil {
			s.Log.Error("post media cleanup failed", "error", deleteErr)
		}
		return Post{}, fmt.Errorf("insert post: %w", err)
	}
	post.ImageURL, err = s.mediaURL(imageKey)
	if err != nil {
		return Post{}, err
	}
	return post, nil
}

func (s *Service) Feed(ctx context.Context, viewerID, rawCursor string, limit int) (PostPage, error) {
	return s.listPosts(ctx, viewerID, rawCursor, limit, `
WHERE (p.user_id = $1 OR EXISTS (SELECT 1 FROM follows f WHERE f.follower_id = $1 AND f.following_id = p.user_id))
  AND ($2::timestamptz IS NULL OR (p.created_at, p.id) < ($2::timestamptz, $3::uuid))`)
}

// Explore returns recent posts from all active users, newest first.
func (s *Service) Explore(ctx context.Context, viewerID, rawCursor string, limit int) (PostPage, error) {
	return s.listPosts(ctx, viewerID, rawCursor, limit, `
WHERE ($2::timestamptz IS NULL OR (p.created_at, p.id) < ($2::timestamptz, $3::uuid))`)
}

func (s *Service) listPosts(ctx context.Context, viewerID, rawCursor string, limit int, whereClause string) (PostPage, error) {
	if limit < 1 || limit > MaxPageSize {
		return PostPage{}, ErrInvalidLimit
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return PostPage{}, err
	}
	var cursorTime, cursorID any
	if cursor != nil {
		cursorTime, cursorID = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `
SELECT p.id, p.caption, p.image_key, p.created_at, p.user_id, pr.username, pr.display_name,
  (SELECT count(*) FROM post_likes pl WHERE pl.post_id = p.id),
  (SELECT count(*) FROM comments c WHERE c.post_id = p.id),
  EXISTS (SELECT 1 FROM post_likes pl WHERE pl.post_id = p.id AND pl.user_id = $1)
FROM posts p
JOIN profiles pr ON pr.user_id = p.user_id
JOIN users u ON u.id = p.user_id AND u.status = 'active'`+whereClause+`
ORDER BY p.created_at DESC, p.id DESC
LIMIT $4`, viewerID, cursorTime, cursorID, limit+1)
	if err != nil {
		return PostPage{}, err
	}
	defer rows.Close()
	posts := make([]Post, 0, limit)
	var lastCreated time.Time
	var lastID string
	hasMore := false
	for rows.Next() {
		if len(posts) == limit {
			hasMore = true
			break
		}
		post, imageKey, err := scanPost(rows)
		if err != nil {
			return PostPage{}, err
		}
		post.ImageURL, err = s.mediaURL(imageKey)
		if err != nil {
			return PostPage{}, err
		}
		posts = append(posts, post)
		lastCreated, lastID = post.CreatedAt, post.ID
	}
	if err := rows.Err(); err != nil {
		return PostPage{}, err
	}
	page := PostPage{Posts: posts}
	if hasMore {
		page.NextCursor = encodeCursor(lastCreated, lastID)
	}
	return page, nil
}

func scanPost(rows pgx.Rows) (Post, string, error) {
	var post Post
	var imageKey string
	err := rows.Scan(&post.ID, &post.Caption, &imageKey, &post.CreatedAt,
		&post.Author.UserID, &post.Author.Username, &post.Author.DisplayName,
		&post.LikeCount, &post.CommentCount, &post.Liked)
	return post, imageKey, err
}

func (s *Service) UserPosts(ctx context.Context, viewerID, username, rawCursor string, limit int) (PostPage, error) {
	if limit < 1 || limit > MaxPageSize {
		return PostPage{}, ErrInvalidLimit
	}
	target, err := s.targetUserID(ctx, username)
	if err != nil {
		return PostPage{}, err
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return PostPage{}, err
	}
	var cursorTime, cursorID any
	if cursor != nil {
		cursorTime, cursorID = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `
SELECT p.id, p.caption, p.image_key, p.created_at, p.user_id, pr.username, pr.display_name,
  (SELECT count(*) FROM post_likes pl WHERE pl.post_id = p.id),
  (SELECT count(*) FROM comments c WHERE c.post_id = p.id),
  EXISTS (SELECT 1 FROM post_likes pl WHERE pl.post_id = p.id AND pl.user_id = $5)
FROM posts p
JOIN profiles pr ON pr.user_id = p.user_id
WHERE p.user_id = $1
  AND ($2::timestamptz IS NULL OR (p.created_at, p.id) < ($2::timestamptz, $3::uuid))
ORDER BY p.created_at DESC, p.id DESC
LIMIT $4`, target, cursorTime, cursorID, limit+1, viewerID)
	if err != nil {
		return PostPage{}, err
	}
	defer rows.Close()
	posts := make([]Post, 0, limit)
	var lastCreated time.Time
	var lastID string
	hasMore := false
	for rows.Next() {
		if len(posts) == limit {
			hasMore = true
			break
		}
		post, imageKey, err := scanPost(rows)
		if err != nil {
			return PostPage{}, err
		}
		post.ImageURL, err = s.mediaURL(imageKey)
		if err != nil {
			return PostPage{}, err
		}
		posts = append(posts, post)
		lastCreated, lastID = post.CreatedAt, post.ID
	}
	if err := rows.Err(); err != nil {
		return PostPage{}, err
	}
	page := PostPage{Posts: posts}
	if hasMore {
		page.NextCursor = encodeCursor(lastCreated, lastID)
	}
	return page, nil
}

func (s *Service) DeletePost(ctx context.Context, userID, postID string) error {
	if !validUUID(postID) {
		return ErrNotFound
	}
	var imageKey string
	err := s.DB.QueryRow(ctx, `DELETE FROM posts WHERE id = $1 AND user_id = $2 RETURNING image_key`, postID, userID).Scan(&imageKey)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if s.Media != nil {
		cleanupCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if deleteErr := s.Media.Delete(cleanupCtx, imageKey); deleteErr != nil && s.Log != nil {
			s.Log.Error("deleted post media cleanup failed", "error", deleteErr)
		}
	}
	return nil
}

func (s *Service) postExists(ctx context.Context, postID string) error {
	var exists bool
	err := s.DB.QueryRow(ctx, `
SELECT EXISTS (
  SELECT 1 FROM posts p
  JOIN users u ON u.id = p.user_id AND u.status = 'active'
  WHERE p.id = $1
)`, postID).Scan(&exists)
	if err != nil {
		return err
	}
	if !exists {
		return ErrNotFound
	}
	return nil
}

func (s *Service) LikePost(ctx context.Context, userID, postID string) error {
	if !validUUID(postID) {
		return ErrNotFound
	}
	var inserted int64
	err := s.DB.QueryRow(ctx, `
WITH liked AS (
  INSERT INTO post_likes(post_id, user_id)
  SELECT p.id, $2 FROM posts p
  JOIN users u ON u.id = p.user_id AND u.status = 'active'
  WHERE p.id = $1
  ON CONFLICT (post_id, user_id) DO NOTHING
  RETURNING post_id, user_id
), notified AS (
  INSERT INTO notifications(recipient_id, actor_id, type, post_id)
  SELECT p.user_id, liked.user_id, 'like', liked.post_id
  FROM liked
  JOIN posts p ON p.id = liked.post_id
  WHERE p.user_id <> liked.user_id
  ON CONFLICT DO NOTHING
)
SELECT count(*) FROM liked`, postID, userID).Scan(&inserted)
	if err != nil {
		return err
	}
	if inserted == 0 {
		return s.postExists(ctx, postID)
	}
	return nil
}

func (s *Service) UnlikePost(ctx context.Context, userID, postID string) error {
	if !validUUID(postID) {
		return ErrNotFound
	}
	var removed int64
	err := s.DB.QueryRow(ctx, `
WITH unliked AS (
  DELETE FROM post_likes WHERE post_id = $1 AND user_id = $2
  RETURNING post_id, user_id
), cleaned AS (
  DELETE FROM notifications n
  USING unliked
  WHERE n.type = 'like' AND n.post_id = unliked.post_id AND n.actor_id = unliked.user_id
)
SELECT count(*) FROM unliked`, postID, userID).Scan(&removed)
	if err != nil {
		return err
	}
	if removed == 0 {
		return s.postExists(ctx, postID)
	}
	return nil
}

func (s *Service) CreateComment(ctx context.Context, userID, postID, body string) (Comment, error) {
	if !validUUID(postID) {
		return Comment{}, ErrNotFound
	}
	body, err := ValidateComment(body)
	if err != nil {
		return Comment{}, err
	}
	var comment Comment
	err = s.DB.QueryRow(ctx, `
WITH inserted AS (
  INSERT INTO comments(post_id, user_id, body)
  SELECT p.id, $2, $3 FROM posts p
  JOIN users u ON u.id = p.user_id AND u.status = 'active'
  WHERE p.id = $1
  RETURNING id, post_id, user_id, body, created_at
), notified AS (
  INSERT INTO notifications(recipient_id, actor_id, type, post_id, comment_id)
  SELECT p.user_id, inserted.user_id, 'comment', inserted.post_id, inserted.id
  FROM inserted
  JOIN posts p ON p.id = inserted.post_id
  WHERE p.user_id <> inserted.user_id
  ON CONFLICT DO NOTHING
)
SELECT i.id, i.post_id, i.body, i.created_at, pr.user_id, pr.username, pr.display_name
FROM inserted i
JOIN profiles pr ON pr.user_id = i.user_id`, postID, userID, body).Scan(
		&comment.ID, &comment.PostID, &comment.Body, &comment.CreatedAt,
		&comment.Author.UserID, &comment.Author.Username, &comment.Author.DisplayName,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return Comment{}, ErrNotFound
	}
	if err != nil {
		return Comment{}, err
	}
	comment.IsMine = true
	return comment, nil
}

func (s *Service) Comments(ctx context.Context, viewerID, postID, rawCursor string, limit int) (CommentPage, error) {
	if !validUUID(postID) {
		return CommentPage{}, ErrNotFound
	}
	if limit < 1 || limit > MaxPageSize {
		return CommentPage{}, ErrInvalidLimit
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return CommentPage{}, err
	}
	if err = s.postExists(ctx, postID); err != nil {
		return CommentPage{}, err
	}
	var cursorTime, cursorID any
	if cursor != nil {
		cursorTime, cursorID = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `
SELECT c.id, c.post_id, c.body, c.created_at, c.user_id, pr.username, pr.display_name
FROM comments c
JOIN profiles pr ON pr.user_id = c.user_id
JOIN users u ON u.id = c.user_id AND u.status = 'active'
WHERE c.post_id = $1
  AND ($2::timestamptz IS NULL OR (c.created_at, c.id) > ($2::timestamptz, $3::uuid))
ORDER BY c.created_at ASC, c.id ASC
LIMIT $4`, postID, cursorTime, cursorID, limit+1)
	if err != nil {
		return CommentPage{}, err
	}
	defer rows.Close()
	comments := make([]Comment, 0, limit)
	var lastCreated time.Time
	var lastID string
	hasMore := false
	for rows.Next() {
		if len(comments) == limit {
			hasMore = true
			break
		}
		var comment Comment
		if err := rows.Scan(&comment.ID, &comment.PostID, &comment.Body, &comment.CreatedAt,
			&comment.Author.UserID, &comment.Author.Username, &comment.Author.DisplayName); err != nil {
			return CommentPage{}, err
		}
		comment.IsMine = comment.Author.UserID == viewerID
		comments = append(comments, comment)
		lastCreated, lastID = comment.CreatedAt, comment.ID
	}
	if err := rows.Err(); err != nil {
		return CommentPage{}, err
	}
	page := CommentPage{Comments: comments}
	if hasMore {
		page.NextCursor = encodeCursor(lastCreated, lastID)
	}
	return page, nil
}

func (s *Service) DeleteComment(ctx context.Context, userID, commentID string) error {
	if !validUUID(commentID) {
		return ErrNotFound
	}
	tag, err := s.DB.Exec(ctx, `DELETE FROM comments WHERE id = $1 AND user_id = $2`, commentID, userID)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}

// SearchUsers matches active profiles by username or display name, ranked
// exact username, username prefix, display-name prefix, then substring.
func (s *Service) SearchUsers(ctx context.Context, viewerID, rawQuery, rawCursor string, limit int) (UserPage, error) {
	if limit < 1 || limit > MaxPageSize {
		return UserPage{}, ErrInvalidLimit
	}
	query, err := ValidateSearchQuery(rawQuery)
	if err != nil {
		return UserPage{}, err
	}
	cursor, err := decodeSearchCursor(rawCursor)
	if err != nil {
		return UserPage{}, err
	}
	var cursorRank, cursorUsername any
	if cursor != nil {
		cursorRank, cursorUsername = cursor.Rank, cursor.Username
	}
	// position() keeps % and _ literal so search input cannot act as a wildcard.
	rows, err := s.DB.Query(ctx, `
WITH matched AS (
  SELECT p.user_id, p.username, p.display_name, p.bio, p.created_at,
    (SELECT count(*) FROM follows f WHERE f.following_id = p.user_id) AS follower_count,
    (SELECT count(*) FROM follows f WHERE f.follower_id = p.user_id) AS following_count,
    (SELECT count(*) FROM posts po WHERE po.user_id = p.user_id) AS post_count,
    EXISTS(SELECT 1 FROM follows f WHERE f.follower_id = $4 AND f.following_id = p.user_id) AS is_following,
    CASE
      WHEN lower(p.username) = lower($1) THEN 0
      WHEN position(lower($1) in lower(p.username)) = 1 THEN 1
      WHEN position(lower($1) in lower(p.display_name)) = 1 THEN 2
      ELSE 3
    END AS rank
  FROM profiles p
  JOIN users u ON u.id = p.user_id AND u.status = 'active'
  WHERE position(lower($1) in lower(p.username)) > 0
     OR position(lower($1) in lower(p.display_name)) > 0
)
SELECT user_id, username, display_name, bio, created_at,
  follower_count, following_count, post_count, is_following, rank
FROM matched
WHERE ($2::int IS NULL OR (rank, lower(username)) > ($2::int, lower($3::text)))
ORDER BY rank ASC, lower(username) ASC
LIMIT $5`, query, cursorRank, cursorUsername, viewerID, limit+1)
	if err != nil {
		return UserPage{}, err
	}
	defer rows.Close()
	users := make([]Profile, 0, limit)
	var lastRank int
	var lastUsername string
	hasMore := false
	for rows.Next() {
		if len(users) == limit {
			hasMore = true
			break
		}
		var profile Profile
		var rank int
		if err := rows.Scan(&profile.UserID, &profile.Username, &profile.DisplayName, &profile.Bio, &profile.CreatedAt,
			&profile.FollowerCount, &profile.FollowingCount, &profile.PostCount, &profile.IsFollowing, &rank); err != nil {
			return UserPage{}, err
		}
		profile.IsMe = profile.UserID == viewerID
		users = append(users, profile)
		lastRank, lastUsername = rank, profile.Username
	}
	if err := rows.Err(); err != nil {
		return UserPage{}, err
	}
	page := UserPage{Users: users}
	if hasMore {
		page.NextCursor = encodeSearchCursor(lastRank, lastUsername)
	}
	return page, nil
}

// Notifications returns the viewer's activity feed newest first, with keyset
// pagination over (created_at, id).
func (s *Service) Notifications(ctx context.Context, userID, rawCursor string, limit int) (NotificationPage, error) {
	if limit < 1 || limit > MaxPageSize {
		return NotificationPage{}, ErrInvalidLimit
	}
	cursor, err := decodeCursor(rawCursor)
	if err != nil {
		return NotificationPage{}, err
	}
	var cursorTime, cursorID any
	if cursor != nil {
		cursorTime, cursorID = cursor.CreatedAt, cursor.ID
	}
	rows, err := s.DB.Query(ctx, `
SELECT n.id, n.type, n.read_at IS NOT NULL, n.created_at,
  n.actor_id, ap.username, ap.display_name,
  COALESCE(p.id::text, ''), COALESCE(p.image_key, ''), COALESCE(p.caption, ''),
  COALESCE(left(c.body, 160), '')
FROM notifications n
JOIN profiles ap ON ap.user_id = n.actor_id
LEFT JOIN posts p ON p.id = n.post_id
LEFT JOIN comments c ON c.id = n.comment_id
WHERE n.recipient_id = $1
  AND ($2::timestamptz IS NULL OR (n.created_at, n.id) < ($2::timestamptz, $3::uuid))
ORDER BY n.created_at DESC, n.id DESC
LIMIT $4`, userID, cursorTime, cursorID, limit+1)
	if err != nil {
		return NotificationPage{}, err
	}
	defer rows.Close()
	notifications := make([]Notification, 0, limit)
	var lastCreated time.Time
	var lastID string
	hasMore := false
	for rows.Next() {
		if len(notifications) == limit {
			hasMore = true
			break
		}
		var item Notification
		var postID, imageKey, caption string
		if err := rows.Scan(&item.ID, &item.Type, &item.Read, &item.CreatedAt,
			&item.Actor.UserID, &item.Actor.Username, &item.Actor.DisplayName,
			&postID, &imageKey, &caption, &item.CommentPreview); err != nil {
			return NotificationPage{}, err
		}
		if postID != "" {
			post := &NotificationPost{ID: postID, Caption: caption}
			if imageKey != "" {
				post.ImageURL, err = s.mediaURL(imageKey)
				if err != nil {
					return NotificationPage{}, err
				}
			}
			item.Post = post
		}
		notifications = append(notifications, item)
		lastCreated, lastID = item.CreatedAt, item.ID
	}
	if err := rows.Err(); err != nil {
		return NotificationPage{}, err
	}
	page := NotificationPage{Notifications: notifications}
	if hasMore {
		page.NextCursor = encodeCursor(lastCreated, lastID)
	}
	return page, nil
}

func (s *Service) UnreadNotificationCount(ctx context.Context, userID string) (int64, error) {
	var count int64
	err := s.DB.QueryRow(ctx, `SELECT count(*) FROM notifications WHERE recipient_id = $1 AND read_at IS NULL`, userID).Scan(&count)
	return count, err
}

// MarkNotificationsRead marks one notification, or every notification for the
// user when notificationID is empty.
func (s *Service) MarkNotificationsRead(ctx context.Context, userID, notificationID string) error {
	notificationID = strings.TrimSpace(notificationID)
	if notificationID == "" {
		_, err := s.DB.Exec(ctx, `UPDATE notifications SET read_at = now() WHERE recipient_id = $1 AND read_at IS NULL`, userID)
		return err
	}
	if !validUUID(notificationID) {
		return ErrNotFound
	}
	tag, err := s.DB.Exec(ctx, `
UPDATE notifications
SET read_at = COALESCE(read_at, now())
WHERE id = $1 AND recipient_id = $2`, notificationID, userID)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}
