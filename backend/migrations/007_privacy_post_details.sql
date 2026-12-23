ALTER TABLE profiles ADD COLUMN is_private BOOLEAN NOT NULL DEFAULT false;

CREATE TABLE follow_requests (
  requester_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  recipient_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (requester_id, recipient_id),
  CHECK (requester_id <> recipient_id)
);
CREATE INDEX follow_requests_inbox_idx ON follow_requests(recipient_id, created_at DESC, requester_id DESC);

-- One visibility rule for lists, individual posts, media and interactions.
CREATE FUNCTION can_view_content(viewer UUID, owner_id UUID) RETURNS BOOLEAN
LANGUAGE SQL STABLE AS $$
  SELECT EXISTS (
    SELECT 1 FROM profiles pr JOIN users u ON u.id = pr.user_id
    WHERE pr.user_id = owner_id AND u.status = 'active'
      AND NOT EXISTS (SELECT 1 FROM user_blocks b
        WHERE (b.blocker_id = viewer AND b.blocked_id = owner_id)
           OR (b.blocker_id = owner_id AND b.blocked_id = viewer))
      AND (viewer = owner_id OR NOT pr.is_private OR EXISTS (
        SELECT 1 FROM follows f WHERE f.follower_id = viewer AND f.following_id = owner_id))
  )
$$;
