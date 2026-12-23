CREATE TABLE post_shares (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id UUID NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  recipient_id UUID REFERENCES users(id) ON DELETE CASCADE,
  channel TEXT NOT NULL CHECK (channel IN ('external', 'message')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX post_shares_post_idx ON post_shares(post_id, created_at DESC);
CREATE INDEX post_shares_user_idx ON post_shares(user_id, created_at DESC);

CREATE TABLE post_share_links (
  token_hash BYTEA PRIMARY KEY,
  post_id UUID NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  created_by UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at TIMESTAMPTZ NOT NULL,
  revoked_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX post_share_links_post_idx ON post_share_links(post_id) WHERE revoked_at IS NULL;
