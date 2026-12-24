CREATE TABLE IF NOT EXISTS post_media (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id UUID NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  position INT NOT NULL,
  image_key TEXT NOT NULL,
  image_width INT NOT NULL DEFAULT 0,
  image_height INT NOT NULL DEFAULT 0,
  content_type TEXT NOT NULL DEFAULT 'image/jpeg',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (post_id, position)
);
CREATE INDEX IF NOT EXISTS post_media_post_idx ON post_media(post_id, position);
