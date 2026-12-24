ALTER TABLE messages DROP CONSTRAINT IF EXISTS messages_body_len;

ALTER TABLE messages
  ADD COLUMN IF NOT EXISTS message_type TEXT NOT NULL DEFAULT 'text'
    CHECK (message_type IN ('text', 'image', 'post_share')),
  ADD COLUMN IF NOT EXISTS reply_to_id UUID REFERENCES messages(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS media_key TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS media_width INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS media_height INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shared_post_id UUID REFERENCES posts(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS edited_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

ALTER TABLE messages
  ADD CONSTRAINT messages_body_len_v2 CHECK (
    (deleted_at IS NOT NULL AND body = '')
    OR (message_type IN ('image', 'post_share') AND char_length(body) <= 2000)
    OR (message_type = 'text' AND char_length(body) BETWEEN 1 AND 2000)
  );

CREATE TABLE IF NOT EXISTS message_reactions (
  message_id UUID NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  emoji TEXT NOT NULL CHECK (char_length(emoji) BETWEEN 1 AND 16),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id)
);

CREATE INDEX IF NOT EXISTS message_reactions_message_idx
  ON message_reactions(message_id);
CREATE INDEX IF NOT EXISTS messages_reply_to_idx
  ON messages(reply_to_id) WHERE reply_to_id IS NOT NULL;
