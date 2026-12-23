package social

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
	"unicode/utf8"

	database "social-app/backend/internal/db"
)

func TestMessagingPostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	t.Setenv("DATABASE_URL", url)
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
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
	svc := &Service{DB: pool}
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	user := func(name string) string {
		t.Helper()
		var id string
		must(pool.QueryRow(ctx, `INSERT INTO users(email,password_hash,email_verified_at)
			VALUES($1,'test-fixture',now()) RETURNING id`, name+"@example.test").Scan(&id))
		_, err := svc.UpdateProfile(ctx, id, ProfileUpdate{Username: &name})
		must(err)
		return id
	}
	alice, bob, carol := user("alice"), user("bob"), user("carol")

	// Pairwise idempotency and validation.
	conv, err := svc.CreateConversation(ctx, alice, "bob")
	must(err)
	if conv.ID == "" || conv.User.Username != "bob" || conv.LastMessage != nil || conv.UnreadCount != 0 {
		t.Fatalf("new conversation: %+v", conv)
	}
	again, err := svc.CreateConversation(ctx, bob, "alice")
	must(err)
	if again.ID != conv.ID {
		t.Fatalf("conversation pair not idempotent: %s vs %s", conv.ID, again.ID)
	}
	if _, err = svc.CreateConversation(ctx, alice, "alice"); err != ErrCannotMessageSelf {
		t.Fatalf("self conversation: %v", err)
	}
	if _, err = svc.CreateConversation(ctx, alice, "not valid"); err != ErrInvalidUsername {
		t.Fatalf("invalid username: %v", err)
	}
	if _, err = svc.CreateConversation(ctx, alice, "nobody"); err != ErrNotFound {
		t.Fatalf("unknown username: %v", err)
	}
	empty, err := svc.Conversations(ctx, alice, "", 20)
	must(err)
	if len(empty.Conversations) != 0 {
		t.Fatalf("empty conversations should be hidden: %+v", empty)
	}

	// Message validation and participant checks.
	for _, body := range []string{"", " \n\t ", strings.Repeat("m", MaxMessageRunes+1), "hello\x00world", "hello\x07world"} {
		if _, err = svc.SendMessage(ctx, alice, conv.ID, body); err != ErrInvalidMessage {
			t.Fatalf("invalid body %q: %v", body, err)
		}
	}
	if _, err = svc.SendMessage(ctx, alice, "not-a-uuid", "hello"); err != ErrNotFound {
		t.Fatalf("invalid conversation id: %v", err)
	}
	if _, err = svc.SendMessage(ctx, carol, conv.ID, "intruder"); err != ErrNotFound {
		t.Fatalf("non-participant send: %v", err)
	}
	if _, err = svc.Messages(ctx, carol, conv.ID, "", 20); err != ErrNotFound {
		t.Fatalf("non-participant messages: %v", err)
	}
	if _, err = svc.Conversation(ctx, carol, conv.ID); err != ErrNotFound {
		t.Fatalf("non-participant conversation: %v", err)
	}
	if err = svc.MarkConversationRead(ctx, carol, conv.ID); err != ErrNotFound {
		t.Fatalf("non-participant read: %v", err)
	}

	first, err := svc.SendMessage(ctx, alice, conv.ID, "  hello bob  ")
	must(err)
	if first.ID == "" || first.ConversationID != conv.ID || first.SenderID != alice ||
		first.Body != "hello bob" || !first.IsMine || first.Read || first.CreatedAt.IsZero() {
		t.Fatalf("first message: %+v", first)
	}
	if unread, err := svc.UnreadMessageCount(ctx, bob); err != nil || unread != 1 {
		t.Fatalf("bob unread after first message = %d, %v", unread, err)
	}
	if unread, err := svc.UnreadMessageCount(ctx, alice); err != nil || unread != 0 {
		t.Fatalf("alice unread after own message = %d, %v", unread, err)
	}
	inbox, err := svc.Conversations(ctx, bob, "", 20)
	must(err)
	if len(inbox.Conversations) != 1 {
		t.Fatalf("bob inbox: %+v", inbox)
	}
	bobInbox := inbox.Conversations[0]
	if bobInbox.ID != conv.ID || bobInbox.User.UserID != alice || bobInbox.UnreadCount != 1 ||
		bobInbox.LastMessage == nil || bobInbox.LastMessage.Body != "hello bob" || bobInbox.LastMessage.IsMine {
		t.Fatalf("bob inbox item: %+v", bobInbox)
	}
	aliceInbox, err := svc.Conversations(ctx, alice, "", 20)
	must(err)
	if len(aliceInbox.Conversations) != 1 || aliceInbox.Conversations[0].UnreadCount != 0 ||
		aliceInbox.Conversations[0].LastMessage == nil || !aliceInbox.Conversations[0].LastMessage.IsMine {
		t.Fatalf("alice inbox item: %+v", aliceInbox)
	}

	// Reading only affects incoming messages for the reading participant.
	must(svc.MarkConversationRead(ctx, bob, conv.ID))
	if unread, err := svc.UnreadMessageCount(ctx, bob); err != nil || unread != 0 {
		t.Fatalf("bob unread after read = %d, %v", unread, err)
	}
	readMessages, err := svc.Messages(ctx, bob, conv.ID, "", 20)
	must(err)
	if len(readMessages.Messages) != 1 || !readMessages.Messages[0].Read || readMessages.Messages[0].IsMine {
		t.Fatalf("read message state: %+v", readMessages)
	}
	must(svc.MarkConversationRead(ctx, bob, conv.ID))

	conversation, err := svc.Conversation(ctx, bob, conv.ID)
	must(err)
	if conversation.UnreadCount != 0 {
		t.Fatalf("conversation unread after read: %+v", conversation)
	}

	// Pagination is newest-first, while pages walk older messages.
	second, err := svc.SendMessage(ctx, bob, conv.ID, "two")
	must(err)
	third, err := svc.SendMessage(ctx, alice, conv.ID, "three")
	must(err)
	if unread, err := svc.UnreadMessageCount(ctx, alice); err != nil || unread != 1 {
		t.Fatalf("alice unread after reply = %d, %v", unread, err)
	}
	page, err := svc.Messages(ctx, alice, conv.ID, "", 2)
	must(err)
	if len(page.Messages) != 2 || page.Messages[0].ID != third.ID || page.Messages[1].ID != second.ID ||
		page.Messages[0].IsMine != true || page.Messages[1].IsMine != false || page.NextCursor == "" {
		t.Fatalf("first messages page: %+v", page)
	}
	older, err := svc.Messages(ctx, alice, conv.ID, page.NextCursor, 2)
	must(err)
	if len(older.Messages) != 1 || older.Messages[0].ID != first.ID || !older.Messages[0].Read ||
		older.NextCursor != "" {
		t.Fatalf("older messages page: %+v", older)
	}
	must(svc.MarkConversationRead(ctx, alice, conv.ID))

	// Long messages are complete in chat and previewed in the inbox.
	longBody := strings.Repeat("x", 200)
	sentLong, err := svc.SendMessage(ctx, bob, conv.ID, longBody)
	must(err)
	if sentLong.Body != longBody {
		t.Fatalf("long message truncated in send response")
	}
	conversation, err = svc.Conversation(ctx, alice, conv.ID)
	must(err)
	if conversation.LastMessage == nil || utf8.RuneCountInString(conversation.LastMessage.Body) != 160 {
		t.Fatalf("inbox preview was not bounded: %+v", conversation.LastMessage)
	}
	must(svc.MarkConversationRead(ctx, alice, conv.ID))

	// Latest message ordering and inbox keyset pagination.
	time.Sleep(2 * time.Millisecond)
	convAC, err := svc.CreateConversation(ctx, alice, "carol")
	must(err)
	if convAC.ID == conv.ID {
		t.Fatal("different peers shared a conversation id")
	}
	_, err = svc.SendMessage(ctx, carol, convAC.ID, "hey alice")
	must(err)
	firstInbox, err := svc.Conversations(ctx, alice, "", 1)
	must(err)
	if len(firstInbox.Conversations) != 1 || firstInbox.Conversations[0].ID != convAC.ID ||
		firstInbox.Conversations[0].User.Username != "carol" || firstInbox.NextCursor == "" {
		t.Fatalf("first inbox page: %+v", firstInbox)
	}
	secondInbox, err := svc.Conversations(ctx, alice, firstInbox.NextCursor, 1)
	must(err)
	if len(secondInbox.Conversations) != 1 || secondInbox.Conversations[0].ID != conv.ID ||
		secondInbox.NextCursor != "" {
		t.Fatalf("second inbox page: %+v", secondInbox)
	}
	time.Sleep(2 * time.Millisecond)
	_, err = svc.SendMessage(ctx, bob, conv.ID, "newest")
	must(err)
	reordered, err := svc.Conversations(ctx, alice, "", 1)
	must(err)
	if len(reordered.Conversations) != 1 || reordered.Conversations[0].ID != conv.ID {
		t.Fatalf("inbox did not reorder by latest message: %+v", reordered)
	}
	must(svc.MarkConversationRead(ctx, alice, conv.ID))
	must(svc.MarkConversationRead(ctx, alice, convAC.ID))

	// Limit and cursor validation.
	for _, limit := range []int{0, MaxPageSize + 1} {
		if _, err = svc.Conversations(ctx, alice, "", limit); err != ErrInvalidLimit {
			t.Fatalf("conversation limit %d: %v", limit, err)
		}
		if _, err = svc.Messages(ctx, alice, conv.ID, "", limit); err != ErrInvalidLimit {
			t.Fatalf("message limit %d: %v", limit, err)
		}
	}
	if _, err = svc.Conversations(ctx, alice, "bad", 20); err != ErrInvalidCursor {
		t.Fatalf("conversation cursor: %v", err)
	}
	if _, err = svc.Messages(ctx, alice, conv.ID, "bad", 20); err != ErrInvalidCursor {
		t.Fatalf("message cursor: %v", err)
	}

	// Inactive peers disappear from inboxes, reads, and new-message access.
	if _, err = pool.Exec(ctx, `UPDATE users SET status = 'suspended' WHERE id = $1`, carol); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.Conversation(ctx, alice, convAC.ID); err != ErrNotFound {
		t.Fatalf("suspended peer conversation: %v", err)
	}
	if _, err = svc.Messages(ctx, alice, convAC.ID, "", 20); err != ErrNotFound {
		t.Fatalf("suspended peer messages: %v", err)
	}
	if _, err = svc.SendMessage(ctx, alice, convAC.ID, "still there?"); err != ErrNotFound {
		t.Fatalf("suspended peer send: %v", err)
	}
	if _, err = svc.CreateConversation(ctx, alice, "carol"); err != ErrNotFound {
		t.Fatalf("suspended peer start: %v", err)
	}
	inbox, err = svc.Conversations(ctx, alice, "", 20)
	must(err)
	if len(inbox.Conversations) != 1 || inbox.Conversations[0].ID != conv.ID {
		t.Fatalf("suspended conversation still in inbox: %+v", inbox)
	}
	if _, err = pool.Exec(ctx, `UPDATE users SET status = 'active' WHERE id = $1`, carol); err != nil {
		t.Fatal(err)
	}

	// Blocking deletes the thread and its messages and hides the user.
	must(svc.Block(ctx, alice, "bob"))
	if _, err = svc.Conversation(ctx, alice, conv.ID); err != ErrNotFound {
		t.Fatalf("blocked conversation lookup: %v", err)
	}
	if _, err = svc.Messages(ctx, bob, conv.ID, "", 20); err != ErrNotFound {
		t.Fatalf("blocked messages lookup: %v", err)
	}
	if _, err = svc.SendMessage(ctx, bob, conv.ID, "after block"); err != ErrNotFound {
		t.Fatalf("blocked send: %v", err)
	}
	if _, err = svc.CreateConversation(ctx, alice, "bob"); err != ErrNotFound {
		t.Fatalf("blocked conversation start: %v", err)
	}
	inbox, err = svc.Conversations(ctx, alice, "", 20)
	must(err)
	for _, item := range inbox.Conversations {
		if item.ID == conv.ID || item.User.UserID == bob {
			t.Fatalf("blocked conversation still visible: %+v", item)
		}
	}
	if unread, err := svc.UnreadMessageCount(ctx, bob); err != nil || unread != 0 {
		t.Fatalf("blocked unread count = %d, %v", unread, err)
	}
	var remaining int
	must(pool.QueryRow(ctx, `
SELECT (SELECT count(*) FROM conversations WHERE (user_low=$1 AND user_high=$2) OR (user_low=$2 AND user_high=$1)) +
       (SELECT count(*) FROM messages WHERE conversation_id=$3)`, alice, bob, conv.ID).Scan(&remaining))
	if remaining != 0 {
		t.Fatalf("block left %d conversation/message rows", remaining)
	}

	// Unblocking starts a fresh empty thread; old messages do not return.
	must(svc.Unblock(ctx, alice, "bob"))
	fresh, err := svc.CreateConversation(ctx, bob, "alice")
	must(err)
	if fresh.ID == conv.ID || fresh.LastMessage != nil {
		t.Fatalf("fresh conversation after unblock: %+v", fresh)
	}
	freshMessages, err := svc.Messages(ctx, bob, fresh.ID, "", 20)
	must(err)
	if len(freshMessages.Messages) != 0 {
		t.Fatalf("messages leaked across block: %+v", freshMessages)
	}

	// Sending and blocking are serialized by the conversation row lock.
	var wg sync.WaitGroup
	start := make(chan struct{})
	errs := make(chan error, 2)
	wg.Add(2)
	go func() {
		defer wg.Done()
		<-start
		_, err := svc.SendMessage(ctx, bob, fresh.ID, "race")
		errs <- err
	}()
	go func() {
		defer wg.Done()
		<-start
		errs <- svc.Block(ctx, alice, "bob")
	}()
	close(start)
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil && err != ErrNotFound {
			t.Fatalf("send/block race: %v", err)
		}
	}
	must(pool.QueryRow(ctx, `
SELECT (SELECT count(*) FROM conversations WHERE (user_low=$1 AND user_high=$2) OR (user_low=$2 AND user_high=$1)) +
       (SELECT count(*) FROM messages WHERE conversation_id=$3)`, alice, bob, fresh.ID).Scan(&remaining))
	if remaining != 0 {
		t.Fatalf("send/block race left %d conversation/message rows", remaining)
	}

	// Starting a conversation and blocking are also serialized.
	must(svc.Unblock(ctx, alice, "bob"))
	errs = make(chan error, 2)
	wg.Add(2)
	start = make(chan struct{})
	go func() {
		defer wg.Done()
		<-start
		_, err := svc.CreateConversation(ctx, bob, "alice")
		errs <- err
	}()
	go func() {
		defer wg.Done()
		<-start
		errs <- svc.Block(ctx, alice, "bob")
	}()
	close(start)
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil && err != ErrNotFound {
			t.Fatalf("create/block race: %v", err)
		}
	}
	must(pool.QueryRow(ctx, `
SELECT count(*) FROM conversations
WHERE (user_low=$1 AND user_high=$2) OR (user_low=$2 AND user_high=$1)`, alice, bob).Scan(&remaining))
	if remaining != 0 {
		t.Fatalf("create/block race left %d conversations", remaining)
	}

	// Regression: peer status must be resolved relative to the viewer, not
	// to the conversation ID, regardless of UUID ordering in the pair.
	const lowID, highID = "00000000-0000-0000-0000-000000000001", "ffffffff-ffff-ffff-ffff-ffffffffffff"
	_, err = pool.Exec(ctx, `INSERT INTO users(id,email,password_hash,email_verified_at,status) VALUES
		($1,'low@example.test','test-fixture',now(),'active'),
		($2,'high@example.test','test-fixture',now(),'suspended')`, lowID, highID)
	must(err)
	_, err = pool.Exec(ctx, `UPDATE profiles SET username = CASE user_id WHEN $1 THEN 'low_user' ELSE 'high_user' END
		WHERE user_id IN ($1,$2)`, lowID, highID)
	must(err)
	var orderingConversation string
	must(pool.QueryRow(ctx, `INSERT INTO conversations(user_low,user_high,last_message_at) VALUES($1,$2,now()) RETURNING id`, lowID, highID).Scan(&orderingConversation))
	_, err = pool.Exec(ctx, `INSERT INTO messages(conversation_id,sender_id,body) VALUES($1,$2,'hidden')`, orderingConversation, highID)
	must(err)
	if _, err = svc.Messages(ctx, lowID, orderingConversation, "", 20); err != ErrNotFound {
		t.Fatalf("suspended peer messages with low viewer: %v", err)
	}
	if _, err = svc.SendMessage(ctx, lowID, orderingConversation, "should not send"); err != ErrNotFound {
		t.Fatalf("suspended peer send with low viewer: %v", err)
	}
	if err = svc.MarkConversationRead(ctx, lowID, orderingConversation); err != ErrNotFound {
		t.Fatalf("suspended peer read with low viewer: %v", err)
	}
}
