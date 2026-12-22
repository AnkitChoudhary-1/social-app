package social

import (
	"context"
	"os"
	"path/filepath"
	"regexp"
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

	// Bob follows nobody, so Alice's posts are not in Bob's feed.
	emptyFeed, err := svc.Feed(ctx, bobID, "", 20)
	if err != nil {
		t.Fatal(err)
	}
	if emptyFeed.Posts == nil || len(emptyFeed.Posts) != 0 {
		t.Fatalf("bob feed = %+v", emptyFeed)
	}
	if err = svc.Follow(ctx, bobID, "alice_1"); err != nil {
		t.Fatal(err)
	}
	emptyFeed, err = svc.Feed(ctx, bobID, "", 20)
	if err != nil || len(emptyFeed.Posts) != 3 {
		t.Fatalf("bob followed feed = %+v, %v", emptyFeed, err)
	}
	userPosts, err := svc.UserPosts(ctx, "alice_1", "", 20)
	if err != nil || len(userPosts.Posts) != 3 {
		t.Fatalf("alice posts = %+v, %v", userPosts, err)
	}
	if _, err = svc.UserPosts(ctx, "missing", "", 20); err != ErrNotFound {
		t.Fatalf("missing user posts error = %v", err)
	}

	if err = svc.DeletePost(ctx, bobID, first.ID); err != ErrNotFound {
		t.Fatalf("non-owner delete error = %v", err)
	}
	if err = svc.DeletePost(ctx, aliceID, first.ID); err != nil {
		t.Fatal(err)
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
