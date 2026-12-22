CREATE TABLE notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  actor_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type TEXT NOT NULL,
  post_id UUID REFERENCES posts(id) ON DELETE CASCADE,
  comment_id UUID REFERENCES comments(id) ON DELETE CASCADE,
  read_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT notifications_type_check CHECK (type IN ('like', 'comment', 'follow')),
  CONSTRAINT notifications_subject_check CHECK (
    (type = 'like' AND post_id IS NOT NULL AND comment_id IS NULL) OR
    (type = 'comment' AND post_id IS NOT NULL AND comment_id IS NOT NULL) OR
    (type = 'follow' AND post_id IS NULL AND comment_id IS NULL)
  ),
  CONSTRAINT notifications_no_self CHECK (recipient_id <> actor_id)
);

CREATE INDEX notifications_recipient_created_idx
  ON notifications(recipient_id, created_at DESC, id DESC);
CREATE INDEX notifications_unread_idx
  ON notifications(recipient_id) WHERE read_at IS NULL;
CREATE UNIQUE INDEX notifications_like_unique
  ON notifications(recipient_id, actor_id, post_id) WHERE type = 'like';
CREATE UNIQUE INDEX notifications_follow_unique
  ON notifications(recipient_id, actor_id) WHERE type = 'follow';
CREATE UNIQUE INDEX notifications_comment_unique
  ON notifications(comment_id) WHERE type = 'comment';
