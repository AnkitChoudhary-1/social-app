ALTER TABLE messages DROP CONSTRAINT IF EXISTS messages_message_type_check;
ALTER TABLE messages DROP CONSTRAINT IF EXISTS messages_body_len_v2;

ALTER TABLE messages
  ADD CONSTRAINT messages_message_type_check
    CHECK (message_type IN ('text', 'image', 'video', 'post_share'));

ALTER TABLE messages
  ADD CONSTRAINT messages_body_len_v2 CHECK (
    (deleted_at IS NOT NULL AND body = '')
    OR (message_type IN ('image', 'video', 'post_share') AND char_length(body) <= 2000)
    OR (message_type = 'text' AND char_length(body) BETWEEN 1 AND 2000)
  );
