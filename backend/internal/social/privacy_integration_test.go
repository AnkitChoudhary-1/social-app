package social

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	database "social-app/backend/internal/db"
)

func TestPrivacyAndPostDetailsPostgres(t *testing.T) {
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
	lock, err := pool.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Release()
	if _, err = lock.Exec(ctx, `SELECT pg_advisory_lock(812345678)`); err != nil {
		t.Fatal(err)
	}
	defer lock.Exec(context.Background(), `SELECT pg_advisory_unlock(812345678)`)
	if err = database.Migrate(ctx, pool, filepath.Join("..", "..", "migrations")); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `TRUNCATE users CASCADE`); err != nil {
		t.Fatal(err)
	}
	svc := &Service{DB: pool, Media: newMemoryMedia()}
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	user := func(name string) string {
		t.Helper()
		var id string
		must(pool.QueryRow(ctx, `INSERT INTO users(email,password_hash,email_verified_at) VALUES($1,'test-fixture',now()) RETURNING id`, name+"@example.test").Scan(&id))
		_, err := svc.UpdateProfile(ctx, id, ProfileUpdate{Username: &name})
		must(err)
		return id
	}
	owner, bob, carol, outsider := user("owner"), user("bob"), user("carol"), user("outsider")
	var postID string
	must(pool.QueryRow(ctx, `INSERT INTO posts(user_id,caption,image_key) VALUES($1,'original','posts/test.png') RETURNING id`, owner).Scan(&postID))
	post, err := svc.Post(ctx, bob, postID)
	must(err)
	if post.ImageURL != postImagePath(postID) {
		t.Fatalf("storage URL disclosed: %s", post.ImageURL)
	}
	if _, err = svc.UpdateCaption(ctx, bob, postID, "not mine"); err != ErrNotFound {
		t.Fatalf("non-owner edit: %v", err)
	}
	if _, err = svc.UpdateCaption(ctx, owner, postID, strings.Repeat("a", MaxCaptionRunes+1)); err != ErrInvalidCaption {
		t.Fatalf("long caption: %v", err)
	}
	post, err = svc.UpdateCaption(ctx, owner, postID, "  edited 🌅  ")
	must(err)
	if post.Caption != "edited 🌅" {
		t.Fatalf("caption: %q", post.Caption)
	}
	_, err = svc.UpdateCaption(ctx, owner, postID, "")
	must(err)
	must(svc.LikePost(ctx, bob, postID))
	must(svc.LikePost(ctx, carol, postID))
	likes, err := svc.PostLikes(ctx, owner, postID, "", 1)
	must(err)
	if len(likes.Users) != 1 || likes.NextCursor == "" {
		t.Fatalf("first likes page: %+v", likes)
	}
	next, err := svc.PostLikes(ctx, owner, postID, likes.NextCursor, 1)
	must(err)
	if len(next.Users) != 1 || next.NextCursor != "" || next.Users[0].UserID == likes.Users[0].UserID {
		t.Fatalf("second likes page: %+v", next)
	}
	must(svc.BookmarkPost(ctx, bob, postID))
	_, err = svc.CreateComment(ctx, bob, postID, "hello")
	must(err)
	// Existing followers retain access when switching to private.
	must(svc.Follow(ctx, carol, "owner"))
	private := true
	_, err = svc.UpdateProfile(ctx, owner, ProfileUpdate{IsPrivate: &private})
	must(err)
	assertDenied := func(viewer string) {
		t.Helper()
		if _, err := svc.Post(ctx, viewer, postID); err != ErrNotFound {
			t.Fatalf("direct post: %v", err)
		}
		if _, err := svc.ImageKey(ctx, viewer, postID); err != ErrNotFound {
			t.Fatalf("image: %v", err)
		}
		if _, err := svc.UserPosts(ctx, viewer, "owner", "", 20); err != ErrNotFound {
			t.Fatalf("profile posts: %v", err)
		}
		if _, err := svc.PostLikes(ctx, viewer, postID, "", 20); err != ErrNotFound {
			t.Fatalf("likers: %v", err)
		}
		if _, err := svc.Comments(ctx, viewer, postID, "", 20); err != ErrNotFound {
			t.Fatalf("comments: %v", err)
		}
		if err := svc.LikePost(ctx, viewer, postID); err != ErrNotFound {
			t.Fatalf("like: %v", err)
		}
		if err := svc.BookmarkPost(ctx, viewer, postID); err != ErrNotFound {
			t.Fatalf("bookmark: %v", err)
		}
		if _, err := svc.CreateComment(ctx, viewer, postID, "secret?"); err != ErrNotFound {
			t.Fatalf("add comment: %v", err)
		}
		if _, err := svc.Followers(ctx, viewer, "owner", "", 20); err != ErrNotFound {
			t.Fatalf("followers: %v", err)
		}
		if _, err := svc.Following(ctx, viewer, "owner", "", 20); err != ErrNotFound {
			t.Fatalf("following: %v", err)
		}
		for _, list := range []func(context.Context, string, string, int) (PostPage, error){svc.Feed, svc.Explore, svc.Bookmarks} {
			page, err := list(ctx, viewer, "", 20)
			must(err)
			for _, p := range page.Posts {
				if p.ID == postID {
					t.Fatal("inaccessible post in list")
				}
			}
		}
	}
	assertDenied(bob)
	_, err = svc.Post(ctx, carol, postID)
	must(err)
	if _, err = svc.Followers(ctx, carol, "owner", "", 20); err != nil {
		t.Fatalf("existing follower lost list access: %v", err)
	}
	_, err = svc.Post(ctx, owner, postID)
	must(err)
	profile, err := svc.Profile(ctx, bob, "owner")
	must(err)
	if !profile.IsPrivate || profile.CanViewContent || profile.FollowRequested {
		t.Fatalf("private profile: %+v", profile)
	}
	must(svc.Follow(ctx, bob, "owner"))
	must(svc.Follow(ctx, bob, "owner"))
	profile, err = svc.Profile(ctx, bob, "owner")
	must(err)
	if !profile.FollowRequested || profile.IsFollowing || profile.CanViewContent {
		t.Fatalf("request state: %+v", profile)
	}
	assertDenied(bob)
	requests, err := svc.FollowRequests(ctx, owner, "", 20)
	must(err)
	if len(requests.Users) != 1 || requests.Users[0].UserID != bob {
		t.Fatalf("requests: %+v", requests)
	}
	notifications, err := svc.Notifications(ctx, owner, "", 50)
	must(err)
	for _, notification := range notifications.Notifications {
		if notification.Type == "follow" && notification.Actor.UserID == bob {
			t.Fatalf("pending request created follow activity: %+v", notification)
		}
	}
	if err = svc.RespondFollowRequest(ctx, outsider, bob, true); err != ErrNotFound {
		t.Fatalf("foreign approval: %v", err)
	}
	must(svc.Unfollow(ctx, bob, "owner"))
	if err = svc.RespondFollowRequest(ctx, owner, bob, true); err != ErrNotFound {
		t.Fatalf("cancelled request approved: %v", err)
	}
	must(svc.Follow(ctx, bob, "owner"))
	must(svc.RespondFollowRequest(ctx, owner, bob, false))
	assertDenied(bob)
	must(svc.Follow(ctx, bob, "owner"))
	must(svc.RespondFollowRequest(ctx, owner, bob, true))
	profile, err = svc.Profile(ctx, bob, "owner")
	must(err)
	if !profile.IsFollowing || !profile.CanViewContent || profile.FollowRequested {
		t.Fatalf("accepted state: %+v", profile)
	}
	_, err = svc.Post(ctx, bob, postID)
	must(err)
	_, err = svc.ImageKey(ctx, bob, postID)
	must(err)
	page, err := svc.Bookmarks(ctx, bob, "", 20)
	must(err)
	if len(page.Posts) != 1 {
		t.Fatalf("saved posts after acceptance: %+v", page)
	}
	// Revocation takes effect on fresh API and media reads, not only in the UI.
	must(svc.Unfollow(ctx, bob, "owner"))
	assertDenied(bob)
	must(svc.Follow(ctx, bob, "owner"))
	must(svc.Follow(ctx, outsider, "owner"))
	requests, err = svc.FollowRequests(ctx, owner, "", 1)
	must(err)
	if len(requests.Users) != 1 || requests.NextCursor == "" {
		t.Fatalf("requests pagination: %+v", requests)
	}
	rest, err := svc.FollowRequests(ctx, owner, requests.NextCursor, 1)
	must(err)
	if len(rest.Users) != 1 || rest.NextCursor != "" || rest.Users[0].UserID == requests.Users[0].UserID {
		t.Fatalf("second requests page: %+v", rest)
	}
	private = false
	_, err = svc.UpdateProfile(ctx, owner, ProfileUpdate{IsPrivate: &private})
	must(err)
	requests, err = svc.FollowRequests(ctx, owner, "", 20)
	must(err)
	if len(requests.Users) != 0 {
		t.Fatal("public switch left pending requests")
	}
	profile, err = svc.Profile(ctx, bob, "owner")
	must(err)
	if !profile.IsFollowing || profile.FollowRequested {
		t.Fatalf("public acceptance: %+v", profile)
	}
	outsiderProfile, err := svc.Profile(ctx, outsider, "owner")
	must(err)
	if !outsiderProfile.IsFollowing || outsiderProfile.FollowRequested {
		t.Fatalf("all pending requests should be accepted on public switch: %+v", outsiderProfile)
	}
	notifications, err = svc.Notifications(ctx, owner, "", 50)
	must(err)
	var bobFollows int
	for _, notification := range notifications.Notifications {
		if notification.Type == "follow" && notification.Actor.UserID == bob {
			bobFollows++
		}
	}
	if bobFollows != 1 {
		t.Fatalf("accepted follow notifications for bob = %d, want 1", bobFollows)
	}
	must(svc.Block(ctx, owner, "bob"))
	assertDenied(bob)
	if err = svc.Follow(ctx, bob, "owner"); err != ErrNotFound {
		t.Fatalf("blocked follow: %v", err)
	}
	likes, err = svc.PostLikes(ctx, owner, postID, "", 20)
	must(err)
	for _, p := range likes.Users {
		if p.UserID == bob {
			t.Fatal("blocked liker visible")
		}
	}
	comments, err := svc.Comments(ctx, owner, postID, "", 20)
	must(err)
	if len(comments.Comments) != 0 {
		t.Fatal("blocked comment visible")
	}
	notifications, err = svc.Notifications(ctx, owner, "", 50)
	must(err)
	var visibleUnread int64
	for _, n := range notifications.Notifications {
		if n.Actor.UserID == bob {
			t.Fatal("blocked notification visible")
		}
		if !n.Read {
			visibleUnread++
		}
	}
	unread, err := svc.UnreadNotificationCount(ctx, owner)
	must(err)
	if unread != visibleUnread {
		t.Fatalf("unread count = %d, want %d visible unread notifications", unread, visibleUnread)
	}
	must(svc.Unblock(ctx, owner, "bob"))
	private = true
	_, err = svc.UpdateProfile(ctx, owner, ProfileUpdate{IsPrivate: &private})
	must(err)
	// Approval and blocking are serialized; neither ordering may leave a follow.
	must(svc.Follow(ctx, bob, "owner"))
	var wg sync.WaitGroup
	errs := make(chan error, 2)
	wg.Add(2)
	go func() { defer wg.Done(); errs <- svc.RespondFollowRequest(ctx, owner, bob, true) }()
	go func() { defer wg.Done(); errs <- svc.Block(ctx, owner, "bob") }()
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil && err != ErrNotFound {
			t.Fatal(err)
		}
	}
	var relationships int
	must(pool.QueryRow(ctx, `SELECT (SELECT count(*) FROM follows WHERE follower_id=$1 AND following_id=$2)+(SELECT count(*) FROM follow_requests WHERE requester_id=$1 AND recipient_id=$2)`, bob, owner).Scan(&relationships))
	if relationships != 0 {
		t.Fatal("block/approval race retained relationship")
	}
	assertDenied(bob)
	for _, limit := range []int{0, 51} {
		if _, err = svc.PostLikes(ctx, owner, postID, "", limit); err != ErrInvalidLimit {
			t.Fatalf("likes limit: %v", err)
		}
		if _, err = svc.FollowRequests(ctx, owner, "", limit); err != ErrInvalidLimit {
			t.Fatalf("requests limit: %v", err)
		}
	}
	if _, err = svc.PostLikes(ctx, owner, postID, "bad", 20); err != ErrInvalidCursor {
		t.Fatalf("likes cursor: %v", err)
	}
	if _, err = svc.FollowRequests(ctx, owner, "bad", 20); err != ErrInvalidCursor {
		t.Fatalf("requests cursor: %v", err)
	}
}
