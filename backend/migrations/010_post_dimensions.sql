ALTER TABLE posts
  ADD COLUMN image_width INTEGER NOT NULL DEFAULT 0 CHECK (image_width >= 0),
  ADD COLUMN image_height INTEGER NOT NULL DEFAULT 0 CHECK (image_height >= 0);
