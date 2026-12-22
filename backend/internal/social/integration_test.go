package social

import (
	"context"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"

	"social-app/backend/internal/auth"
	database "social-app/backend/internal/db"
)

type memoryMedia struct {
	mu      sync.Mutex
	objects map[string][]byte
}

func newMemoryMedia() *memoryMedia {
	return &memoryMedia{objects: map[string][]byte{}}
}

func (m *memoryMedia) Put(_ context.Context, key, _ string, data []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.objects[key] = append([]byte(nil), data...)
	return nil
}

func (m *memoryMedia) Delete(_ context.Context, key string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.objects, key)
	return nil
}

func (m *memoryMedia) URL(key string) (string, error) {
	return "https://media.test/" + key, nil
}

func (m *memoryMedia) count() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return len(m.objects)
}

func TestSocialCorePostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	t.Setenv("DATABASE_URL", url)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	pool, err := database.Open(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	lockConn, err := pool.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer lockConn.Release()
	if _, err = lockConn.Exec(ctx, `SELECT pg_advisory_lock(812345678)`); err != nil {
		t.Fatal(err)
	}
	defer lockConn.Exec(context.Background(), `SELECT pg_advisory_unlock(812345678)`)
	if err = database.Migrate(ctx, pool, filepath.Join("..", "..", "migrations")); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `TRUNCATE auth_rate_limits, auth_access_tokens, auth_sessions, auth_challenges, posts, follows, profiles, users CASCADE`); err != nil {
		t.Fatal(err)
	}
	authSvc := &auth.Service{DB: pool}
	signupUser := func(email string) string {
		signup, err := authSvc.Signup(ctx, email, "correct horse battery staple")
		if err != nil {
			t.Fatal(err)
		}
		if err = authSvc.VerifyEmail(ctx, signup.VerificationToken); err != nil {
			t.Fatal(err)
		}
		return signup.UserID
	}
	aliceID := signupUser("alice@example.com")
	bobID := signupUser("bob@example.com")
	media := newMemoryMedia()
	svc := &Service{DB: pool, Media: media}

	alice, err := svc.Me(ctx, aliceID)
	if err != nil {
		t.Fatal(err)
	}
	if !alice.IsMe || !regexp.MustCompile(`^user_[0-9a-f]{16}$`).MatchString(alice.Username) {
		t.Fatalf("default profile = %+v", alice)
	}

	username := "alice_1"
	displayName := "Alice"
	bio := "Hello there"
	alice, err = svc.UpdateProfile(ctx, aliceID, ProfileUpdate{Username: &username, DisplayName: &displayName, Bio: &bio})
	if err != nil {
		t.Fatal(err)
	}
	if alice.Username != username || alice.DisplayName != displayName || alice.Bio != bio {
		t.Fatalf("updated profile = %+v", alice)
	}
	bobUsername := "bob_1"
	if _, err = svc.UpdateProfile(ctx, bobID, ProfileUpdate{Username: &bobUsername}); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.UpdateProfile(ctx, bobID, ProfileUpdate{Username: &username}); err != ErrUsernameTaken {
		t.Fatalf("duplicate username error = %v", err)
	}
	badUsername := "Bad Name"
	if _, err = svc.UpdateProfile(ctx, bobID, ProfileUpdate{Username: &badUsername}); err != ErrInvalidUsername {
		t.Fatalf("invalid username error = %v", err)
	}
	longBio := string(make([]rune, MaxBioRunes+1))
	if _, err = svc.UpdateProfile(ctx, bobID, ProfileUpdate{Bio: &longBio}); err != ErrInvalidBio {
		t.Fatalf("long bio error = %v", err)
	}

	if err = svc.Follow(ctx, aliceID, username); err != ErrCannotFollowSelf {
		t.Fatalf("self follow error = %v", err)
	}
	if err = svc.Follow(ctx, aliceID, "bob_1"); err != nil {
		t.Fatal(err)
	}
	// Following twice is idempotent.
	if err = svc.Follow(ctx, aliceID, "bob_1"); err != nil {
		t.Fatal(err)
	}
	bobProfile, err := svc.Profile(ctx, aliceID, "bob_1")
	if err != nil {
		t.Fatal(err)
	}
	if !bobProfile.IsFollowing || bobProfile.FollowerCount != 1 || bobProfile.FollowingCount != 0 || bobProfile.IsMe {
		t.Fatalf("bob profile for alice = %+v", bobProfile)
	}
	aliceProfile, err := svc.Profile(ctx, bobID, "alice_1")
	if err != nil {
		t.Fatal(err)
	}
	if aliceProfile.IsFollowing || aliceProfile.FollowingCount != 1 || aliceProfile.FollowerCount != 0 {
		t.Fatalf("alice profile for bob = %+v", aliceProfile)
	}
	if _, err = svc.Profile(ctx, aliceID, "missing"); err != ErrNotFound {
		t.Fatalf("missing profile error = %v", err)
	}

	// User search: ranking, case-insensitive matching, keyset pagination, literal wildcards.
	carolID := signupUser("carol@example.com")
	carolUsername := "alicia"
	if _, err = svc.UpdateProfile(ctx, carolID, ProfileUpdate{Username: &carolUsername}); err != nil {
		t.Fatal(err)
	}
	daveID := signupUser("dave@example.com")
	daveUsername := "dave_1"
	daveDisplayName := "Alice Fan"
	if _, err = svc.UpdateProfile(ctx, daveID, ProfileUpdate{Username: &daveUsername, DisplayName: &daveDisplayName}); err != nil {
		t.Fatal(err)
	}
	searchFirst, err := svc.SearchUsers(ctx, bobID, "  ALI  ", "", 1)
	if err != nil {
		t.Fatal(err)
	}
	if len(searchFirst.Users) != 1 || searchFirst.Users[0].Username != "alice_1" || searchFirst.Users[0].IsFollowing || searchFirst.Users[0].IsMe || searchFirst.Users[0].FollowerCount != 0 || searchFirst.NextCursor == "" {
		t.Fatalf("first search page = %+v", searchFirst)
	}
	aliceSearch, err := svc.SearchUsers(ctx, aliceID, "bob", "", 20)
	if err != nil || len(aliceSearch.Users) != 1 || aliceSearch.Users[0].Username != "bob_1" || !aliceSearch.Users[0].IsFollowing || aliceSearch.Users[0].FollowerCount != 1 {
		t.Fatalf("alice search for bob = %+v, %v", aliceSearch, err)
	}
	searchSecond, err := svc.SearchUsers(ctx, bobID, "ali", searchFirst.NextCursor, 1)
	if err != nil || len(searchSecond.Users) != 1 || searchSecond.Users[0].Username != "alicia" || searchSecond.Users[0].IsFollowing || searchSecond.NextCursor == "" {
		t.Fatalf("second search page = %+v, %v", searchSecond, err)
	}
	searchThird, err := svc.SearchUsers(ctx, bobID, "ali", searchSecond.NextCursor, 1)
	if err != nil || len(searchThird.Users) != 1 || searchThird.Users[0].Username != "dave_1" || searchThird.Users[0].DisplayName != daveDisplayName || searchThird.NextCursor != "" {
		t.Fatalf("third search page = %+v, %v", searchThird, err)
	}
	selfSearch, err := svc.SearchUsers(ctx, carolID, "ali", "", 20)
	if err != nil {
		t.Fatal(err)
	}
	var sawCarol bool
	for _, user := range selfSearch.Users {
		if user.Username == "alicia" && !user.IsMe {
			t.Fatalf("carol search self = %+v", user)
		}
		if user.Username == "alicia" && user.IsMe {
			sawCarol = true
		}
	}
	if !sawCarol {
		t.Fatalf("carol search results = %+v", selfSearch.Users)
	}
	wildcard, err := svc.SearchUsers(ctx, bobID, "%", "", 20)
	if err != nil || len(wildcard.Users) != 0 || wildcard.Users == nil {
		t.Fatalf("wildcard search = %+v, %v", wildcard, err)
	}
	noMatch, err := svc.SearchUsers(ctx, bobID, "nobody_here", "", 20)
	if err != nil || len(noMatch.Users) != 0 || noMatch.NextCursor != "" {
		t.Fatalf("no-match search = %+v, %v", noMatch, err)
	}
	for _, query := range []string{"", "   ", strings.Repeat("q", MaxQueryRunes+1)} {
		if _, err = svc.SearchUsers(ctx, bobID, query, "", 20); err != ErrInvalidQuery {
			t.Fatalf("invalid query %q error = %v", query[:min(len(query), 8)], err)
		}
	}
	if _, err = svc.SearchUsers(ctx, bobID, "ali", "bad-cursor", 20); err != ErrInvalidCursor {
		t.Fatalf("bad search cursor error = %v", err)
	}
	if _, err = svc.SearchUsers(ctx, bobID, "ali", "", 51); err != ErrInvalidLimit {
		t.Fatalf("bad search limit error = %v", err)
	}

	pngData := samplePNG(t)
	first, err := svc.CreatePost(ctx, aliceID, "  first post  ", pngData)
	if err != nil {
		t.Fatal(err)
	}
	if first.Caption != "first post" || first.Author.Username != "alice_1" || first.Author.DisplayName != "Alice" || first.ImageURL == "" {
		t.Fatalf("created post = %+v", first)
	}
	if media.count() != 1 {
		t.Fatalf("media count = %d", media.count())
	}
	if _, err = svc.CreatePost(ctx, aliceID, "", []byte("not an image")); err != ErrInvalidImage {
		t.Fatalf("invalid image error = %v", err)
	}
	if _, err = svc.CreatePost(ctx, aliceID, string(make([]rune, MaxCaptionRunes+1)), pngData); err != ErrInvalidCaption {
		t.Fatalf("long caption error = %v", err)
	}
	second, err := svc.CreatePost(ctx, aliceID, "second post", pngData)
	if err != nil {
		t.Fatal(err)
	}
	third, err := svc.CreatePost(ctx, aliceID, "third post", pngData)
	if err != nil {
		t.Fatal(err)
	}

	feed, err := svc.Feed(ctx, aliceID, "", 2)
	if err != nil {
		t.Fatal(err)
	}
	if len(feed.Posts) != 2 || feed.Posts[0].ID != third.ID || feed.Posts[1].ID != second.ID || feed.NextCursor == "" {
		t.Fatalf("first feed page = %+v", feed)
	}
	nextPage, err := svc.Feed(ctx, aliceID, feed.NextCursor, 2)
	if err != nil {
		t.Fatal(err)
	}
	if len(nextPage.Posts) != 1 || nextPage.Posts[0].ID != first.ID || nextPage.NextCursor != "" {
		t.Fatalf("second feed page = %+v", nextPage)
	}
	if _, err = svc.Feed(ctx, aliceID, "bad-cursor", 2); err != ErrInvalidCursor {
		t.Fatalf("bad cursor error = %v", err)
	}
	if _, err = svc.Feed(ctx, aliceID, "", 51); err != ErrInvalidLimit {
		t.Fatalf("bad limit error = %v", err)
	}

	// Bob follows nobody, so Alice's posts are not in Bob's Following feed,
	// but they do appear in Explore.
	emptyFeed, err := svc.Feed(ctx, bobID, "", 20)
	if err != nil {
		t.Fatal(err)
	}
	if emptyFeed.Posts == nil || len(emptyFeed.Posts) != 0 {
		t.Fatalf("bob feed = %+v", emptyFeed)
	}
	exploreFirst, err := svc.Explore(ctx, bobID, "", 2)
	if err != nil {
		t.Fatal(err)
	}
	if len(exploreFirst.Posts) != 2 || exploreFirst.Posts[0].ID != third.ID || exploreFirst.Posts[1].ID != second.ID || exploreFirst.NextCursor == "" {
		t.Fatalf("first explore page = %+v", exploreFirst)
	}
	exploreSecond, err := svc.Explore(ctx, bobID, exploreFirst.NextCursor, 2)
	if err != nil {
		t.Fatal(err)
	}
	if len(exploreSecond.Posts) != 1 || exploreSecond.Posts[0].ID != first.ID || exploreSecond.NextCursor != "" {
		t.Fatalf("second explore page = %+v", exploreSecond)
	}
	if _, err = svc.Explore(ctx, bobID, "bad-cursor", 2); err != ErrInvalidCursor {
		t.Fatalf("bad explore cursor error = %v", err)
	}
	if _, err = svc.Explore(ctx, bobID, "", 51); err != ErrInvalidLimit {
		t.Fatalf("bad explore limit error = %v", err)
	}
	if err = svc.Follow(ctx, bobID, "alice_1"); err != nil {
		t.Fatal(err)
	}
	emptyFeed, err = svc.Feed(ctx, bobID, "", 20)
	if err != nil || len(emptyFeed.Posts) != 3 {
		t.Fatalf("bob followed feed = %+v, %v", emptyFeed, err)
	}
	userPosts, err := svc.UserPosts(ctx, bobID, "alice_1", "", 20)
	if err != nil || len(userPosts.Posts) != 3 {
		t.Fatalf("alice posts = %+v, %v", userPosts, err)
	}
	if _, err = svc.UserPosts(ctx, bobID, "missing", "", 20); err != ErrNotFound {
		t.Fatalf("missing user posts error = %v", err)
	}

	// Likes are idempotent and reflected in both feed and profile post lists.
	if err = svc.LikePost(ctx, bobID, second.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.LikePost(ctx, bobID, second.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.LikePost(ctx, bobID, "not-a-uuid"); err != ErrNotFound {
		t.Fatalf("invalid post id like error = %v", err)
	}
	if err = svc.LikePost(ctx, bobID, "00000000-0000-0000-0000-000000000000"); err != ErrNotFound {
		t.Fatalf("missing post like error = %v", err)
	}
	bobFeed, err := svc.Feed(ctx, bobID, "", 20)
	if err != nil {
		t.Fatal(err)
	}
	var likedPost *Post
	for i := range bobFeed.Posts {
		if bobFeed.Posts[i].ID == second.ID {
			likedPost = &bobFeed.Posts[i]
		}
	}
	if likedPost == nil || likedPost.LikeCount != 1 || !likedPost.Liked || likedPost.CommentCount != 0 {
		t.Fatalf("liked post in bob feed = %+v", likedPost)
	}
	aliceView, err := svc.UserPosts(ctx, aliceID, "alice_1", "", 20)
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range aliceView.Posts {
		if p.ID == second.ID && (p.LikeCount != 1 || p.Liked) {
			t.Fatalf("liked post in alice view = %+v", p)
		}
	}

	// Comments: validation, creation, keyset pagination, ownership, deletion.
	for _, body := range []string{"   ", strings.Repeat("c", MaxCommentRunes+1)} {
		if _, err = svc.CreateComment(ctx, bobID, second.ID, body); err != ErrInvalidComment {
			t.Fatalf("invalid comment %q error = %v", body[:min(len(body), 8)], err)
		}
	}
	firstComment, err := svc.CreateComment(ctx, bobID, second.ID, "  nice shot  ")
	if err != nil {
		t.Fatal(err)
	}
	if firstComment.Body != "nice shot" || firstComment.Author.Username != "bob_1" || !firstComment.IsMine || firstComment.PostID != second.ID {
		t.Fatalf("created comment = %+v", firstComment)
	}
	secondComment, err := svc.CreateComment(ctx, aliceID, second.ID, "thanks")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CreateComment(ctx, bobID, "00000000-0000-0000-0000-000000000000", "hello"); err != ErrNotFound {
		t.Fatalf("missing post comment error = %v", err)
	}
	commentPage, err := svc.Comments(ctx, bobID, second.ID, "", 1)
	if err != nil || len(commentPage.Comments) != 1 || commentPage.NextCursor == "" {
		t.Fatalf("first comments page = %+v, %v", commentPage, err)
	}
	nextComments, err := svc.Comments(ctx, bobID, second.ID, commentPage.NextCursor, 1)
	if err != nil || len(nextComments.Comments) != 1 || nextComments.NextCursor != "" {
		t.Fatalf("second comments page = %+v, %v", nextComments, err)
	}
	seen := map[string]bool{
		commentPage.Comments[0].ID:  true,
		nextComments.Comments[0].ID: true,
	}
	if !seen[firstComment.ID] || !seen[secondComment.ID] {
		t.Fatalf("comment pages missing comments: %+v / %+v", commentPage.Comments, nextComments.Comments)
	}
	if _, err = svc.Comments(ctx, bobID, "not-a-uuid", "", 20); err != ErrNotFound {
		t.Fatalf("invalid post comments error = %v", err)
	}
	if _, err = svc.Comments(ctx, bobID, second.ID, "bad-cursor", 20); err != ErrInvalidCursor {
		t.Fatalf("bad comments cursor error = %v", err)
	}
	bobFeed, err = svc.Feed(ctx, bobID, "", 20)
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range bobFeed.Posts {
		if p.ID == second.ID && p.CommentCount != 2 {
			t.Fatalf("post comment count = %+v", p)
		}
	}
	if err = svc.DeleteComment(ctx, bobID, secondComment.ID); err != ErrNotFound {
		t.Fatalf("non-owner comment delete error = %v", err)
	}
	if err = svc.DeleteComment(ctx, aliceID, secondComment.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.DeleteComment(ctx, bobID, firstComment.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.DeleteComment(ctx, bobID, firstComment.ID); err != ErrNotFound {
		t.Fatalf("deleted comment error = %v", err)
	}
	if err = svc.UnlikePost(ctx, bobID, second.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.UnlikePost(ctx, bobID, second.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.UnlikePost(ctx, bobID, "00000000-0000-0000-0000-000000000000"); err != ErrNotFound {
		t.Fatalf("missing post unlike error = %v", err)
	}
	bobFeed, err = svc.Feed(ctx, bobID, "", 20)
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range bobFeed.Posts {
		if p.ID == second.ID && (p.LikeCount != 0 || p.Liked || p.CommentCount != 0) {
			t.Fatalf("post after unlike = %+v", p)
		}
	}

	// Deleting a post cascades its likes and comments.
	if err = svc.LikePost(ctx, bobID, first.ID); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CreateComment(ctx, bobID, first.ID, "cascade me"); err != nil {
		t.Fatal(err)
	}

	if err = svc.DeletePost(ctx, bobID, first.ID); err != ErrNotFound {
		t.Fatalf("non-owner delete error = %v", err)
	}
	if err = svc.DeletePost(ctx, aliceID, first.ID); err != nil {
		t.Fatal(err)
	}
	var leftoverLikes, leftoverComments int64
	if err = pool.QueryRow(ctx, `SELECT (SELECT count(*) FROM post_likes WHERE post_id=$1), (SELECT count(*) FROM comments WHERE post_id=$1)`, first.ID).Scan(&leftoverLikes, &leftoverComments); err != nil {
		t.Fatal(err)
	}
	if leftoverLikes != 0 || leftoverComments != 0 {
		t.Fatalf("cascade leftovers = %d likes, %d comments", leftoverLikes, leftoverComments)
	}
	if media.count() != 2 {
		t.Fatalf("media count after delete = %d", media.count())
	}
	if err = svc.Unfollow(ctx, bobID, "alice_1"); err != nil {
		t.Fatal(err)
	}
	aliceProfile, err = svc.Profile(ctx, bobID, "alice_1")
	if err != nil || aliceProfile.FollowerCount != 0 || aliceProfile.IsFollowing {
		t.Fatalf("profile after unfollow = %+v, %v", aliceProfile, err)
	}
	emptyFeed, err = svc.Feed(ctx, bobID, "", 20)
	if err != nil || len(emptyFeed.Posts) != 0 {
		t.Fatalf("feed after unfollow = %+v, %v", emptyFeed, err)
	}
}

func TestNotificationsPostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	t.Setenv("DATABASE_URL", url)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	pool, err := database.Open(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	lockConn, err := pool.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer lockConn.Release()
	if _, err = lockConn.Exec(ctx, `SELECT pg_advisory_lock(812345678)`); err != nil {
		t.Fatal(err)
	}
	defer lockConn.Exec(context.Background(), `SELECT pg_advisory_unlock(812345678)`)
	if err = database.Migrate(ctx, pool, filepath.Join("..", "..", "migrations")); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `TRUNCATE auth_rate_limits, auth_access_tokens, auth_sessions, auth_challenges, notifications, posts, follows, profiles, users CASCADE`); err != nil {
		t.Fatal(err)
	}
	authSvc := &auth.Service{DB: pool}
	signupUser := func(email string) string {
		signup, err := authSvc.Signup(ctx, email, "correct horse battery staple")
		if err != nil {
			t.Fatal(err)
		}
		if err = authSvc.VerifyEmail(ctx, signup.VerificationToken); err != nil {
			t.Fatal(err)
		}
		return signup.UserID
	}
	aliceID := signupUser("alice@example.com")
	bobID := signupUser("bob@example.com")
	svc := &Service{DB: pool, Media: newMemoryMedia()}
	aliceUsername, aliceDisplayName := "alice_1", "Alice"
	if _, err = svc.UpdateProfile(ctx, aliceID, ProfileUpdate{Username: &aliceUsername, DisplayName: &aliceDisplayName}); err != nil {
		t.Fatal(err)
	}
	bobUsername := "bob_1"
	if _, err = svc.UpdateProfile(ctx, bobID, ProfileUpdate{Username: &bobUsername}); err != nil {
		t.Fatal(err)
	}

	// Follow notifications are created once and skip self actions.
	if err = svc.Follow(ctx, aliceID, "bob_1"); err != nil {
		t.Fatal(err)
	}
	if err = svc.Follow(ctx, aliceID, "bob_1"); err != nil {
		t.Fatal(err)
	}
	post, err := svc.CreatePost(ctx, bobID, "bob post", samplePNG(t))
	if err != nil {
		t.Fatal(err)
	}
	if err = svc.LikePost(ctx, aliceID, post.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.LikePost(ctx, aliceID, post.ID); err != nil {
		t.Fatal(err)
	}
	comment, err := svc.CreateComment(ctx, aliceID, post.ID, "  nice shot  ")
	if err != nil {
		t.Fatal(err)
	}
	// Bob's own like and comment must not notify him.
	if err = svc.LikePost(ctx, bobID, post.ID); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CreateComment(ctx, bobID, post.ID, "my own comment"); err != nil {
		t.Fatal(err)
	}
	count, err := svc.UnreadNotificationCount(ctx, bobID)
	if err != nil || count != 3 {
		t.Fatalf("bob unread count = %d, %v", count, err)
	}
	count, err = svc.UnreadNotificationCount(ctx, aliceID)
	if err != nil || count != 0 {
		t.Fatalf("alice unread count = %d, %v", count, err)
	}

	// Newest first, keyset paginated, with actor, post thumbnail, and comment preview.
	firstPage, err := svc.Notifications(ctx, bobID, "", 2)
	if err != nil {
		t.Fatal(err)
	}
	if len(firstPage.Notifications) != 2 || firstPage.NextCursor == "" {
		t.Fatalf("first notifications page = %+v", firstPage)
	}
	commentNotice, likeNotice := firstPage.Notifications[0], firstPage.Notifications[1]
	if commentNotice.Type != "comment" || commentNotice.Actor.Username != "alice_1" || commentNotice.Actor.DisplayName != "Alice" ||
		commentNotice.Post == nil || commentNotice.Post.ID != post.ID || commentNotice.Post.ImageURL == "" || commentNotice.Post.Caption != "bob post" ||
		commentNotice.CommentPreview != "nice shot" || commentNotice.Read {
		t.Fatalf("comment notification = %+v", commentNotice)
	}
	if likeNotice.Type != "like" || likeNotice.Post == nil || likeNotice.Post.ID != post.ID || likeNotice.CommentPreview != "" || likeNotice.Read {
		t.Fatalf("like notification = %+v", likeNotice)
	}
	secondPage, err := svc.Notifications(ctx, bobID, firstPage.NextCursor, 2)
	if err != nil || len(secondPage.Notifications) != 1 || secondPage.NextCursor != "" {
		t.Fatalf("second notifications page = %+v, %v", secondPage, err)
	}
	followNotice := secondPage.Notifications[0]
	if followNotice.Type != "follow" || followNotice.Actor.Username != "alice_1" || followNotice.Post != nil || followNotice.Read {
		t.Fatalf("follow notification = %+v", followNotice)
	}
	if _, err = svc.Notifications(ctx, bobID, "bad-cursor", 20); err != ErrInvalidCursor {
		t.Fatalf("bad notifications cursor error = %v", err)
	}
	if _, err = svc.Notifications(ctx, bobID, "", 51); err != ErrInvalidLimit {
		t.Fatalf("bad notifications limit error = %v", err)
	}

	// Mark one read, enforce ownership, then mark all read.
	if err = svc.MarkNotificationsRead(ctx, bobID, commentNotice.ID); err != nil {
		t.Fatal(err)
	}
	if err = svc.MarkNotificationsRead(ctx, bobID, commentNotice.ID); err != nil {
		t.Fatalf("idempotent mark read error = %v", err)
	}
	if count, err = svc.UnreadNotificationCount(ctx, bobID); err != nil || count != 2 {
		t.Fatalf("unread after one read = %d, %v", count, err)
	}
	if err = svc.MarkNotificationsRead(ctx, aliceID, likeNotice.ID); err != ErrNotFound {
		t.Fatalf("non-recipient mark read error = %v", err)
	}
	if err = svc.MarkNotificationsRead(ctx, bobID, "not-a-uuid"); err != ErrNotFound {
		t.Fatalf("invalid notification id error = %v", err)
	}
	reloaded, err := svc.Notifications(ctx, bobID, "", 20)
	if err != nil {
		t.Fatal(err)
	}
	for _, item := range reloaded.Notifications {
		if item.ID == commentNotice.ID && !item.Read {
			t.Fatalf("comment notification not marked read: %+v", item)
		}
		if item.ID == likeNotice.ID && item.Read {
			t.Fatalf("like notification unexpectedly read: %+v", item)
		}
	}
	if err = svc.MarkNotificationsRead(ctx, bobID, ""); err != nil {
		t.Fatal(err)
	}
	if err = svc.MarkNotificationsRead(ctx, bobID, ""); err != nil {
		t.Fatalf("idempotent mark all error = %v", err)
	}
	if count, err = svc.UnreadNotificationCount(ctx, bobID); err != nil || count != 0 {
		t.Fatalf("unread after mark all = %d, %v", count, err)
	}

	// Deleting a comment, unliking, and unfollowing remove their notifications.
	if err = svc.DeleteComment(ctx, aliceID, comment.ID); err != nil {
		t.Fatal(err)
	}
	remaining, err := svc.Notifications(ctx, bobID, "", 20)
	if err != nil || len(remaining.Notifications) != 2 {
		t.Fatalf("notifications after comment delete = %+v, %v", remaining, err)
	}
	if err = svc.UnlikePost(ctx, aliceID, post.ID); err != nil {
		t.Fatal(err)
	}
	remaining, err = svc.Notifications(ctx, bobID, "", 20)
	if err != nil || len(remaining.Notifications) != 1 || remaining.Notifications[0].Type != "follow" {
		t.Fatalf("notifications after unlike = %+v, %v", remaining, err)
	}
	if err = svc.Unfollow(ctx, aliceID, "bob_1"); err != nil {
		t.Fatal(err)
	}
	remaining, err = svc.Notifications(ctx, bobID, "", 20)
	if err != nil || len(remaining.Notifications) != 0 || remaining.Notifications == nil {
		t.Fatalf("notifications after unfollow = %+v, %v", remaining, err)
	}

	// Deleting a post cascades its like and comment notifications.
	if err = svc.LikePost(ctx, aliceID, post.ID); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CreateComment(ctx, aliceID, post.ID, "cascade notice"); err != nil {
		t.Fatal(err)
	}
	if count, err = svc.UnreadNotificationCount(ctx, bobID); err != nil || count != 2 {
		t.Fatalf("unread before post delete = %d, %v", count, err)
	}
	if err = svc.DeletePost(ctx, bobID, post.ID); err != nil {
		t.Fatal(err)
	}
	remaining, err = svc.Notifications(ctx, bobID, "", 20)
	if err != nil || len(remaining.Notifications) != 0 {
		t.Fatalf("notifications after post delete = %+v, %v", remaining, err)
	}
}
