CREATE TABLE conversations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_low UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  user_high UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  last_message_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT conversations_order_check CHECK (user_low < user_high),
  CONSTRAINT conversations_pair_unique UNIQUE (user_low, user_high)
);

CREATE INDEX conversations_low_recent_idx
  ON conversations(user_low, last_message_at DESC, id DESC)
  WHERE last_message_at IS NOT NULL;
CREATE INDEX conversations_high_recent_idx
  ON conversations(user_high, last_message_at DESC, id DESC)
  WHERE last_message_at IS NOT NULL;

CREATE TABLE messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  sender_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  read_at TIMESTAMPTZ,
  CONSTRAINT messages_body_len CHECK (char_length(body) BETWEEN 1 AND 2000)
);

CREATE INDEX messages_conversation_created_idx
  ON messages(conversation_id, created_at DESC, id DESC);
CREATE INDEX messages_unread_idx
  ON messages(conversation_id) WHERE read_at IS NULL;
