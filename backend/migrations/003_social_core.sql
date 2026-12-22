CREATE TABLE profiles (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  username CITEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL DEFAULT '',
  bio TEXT NOT NULL DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT profiles_username_format CHECK (username ~ '^[a-z0-9_]{3,30}$'),
  CONSTRAINT profiles_display_name_len CHECK (char_length(display_name) <= 60),
  CONSTRAINT profiles_bio_len CHECK (char_length(bio) <= 300)
);

CREATE OR REPLACE FUNCTION default_username(user_id UUID) RETURNS TEXT
LANGUAGE SQL IMMUTABLE AS $$
  SELECT 'user_' || substr(md5(user_id::text), 1, 16)
$$;

INSERT INTO profiles(user_id, username)
SELECT id, default_username(id)
FROM users
ON CONFLICT (user_id) DO NOTHING;

CREATE OR REPLACE FUNCTION create_profile_for_user() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO profiles(user_id, username)
  VALUES (NEW.id, default_username(NEW.id))
  ON CONFLICT (user_id) DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE TRIGGER users_create_profile
AFTER INSERT ON users
FOR EACH ROW EXECUTE FUNCTION create_profile_for_user();

CREATE TABLE follows (
  follower_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  following_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (follower_id, following_id),
  CHECK (follower_id <> following_id)
);
CREATE INDEX follows_following_idx ON follows(following_id, follower_id);

CREATE TABLE posts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  caption TEXT NOT NULL DEFAULT '',
  image_key TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT posts_caption_len CHECK (char_length(caption) <= 2200)
);
CREATE INDEX posts_user_created_idx ON posts(user_id, created_at DESC, id DESC);
CREATE INDEX posts_created_idx ON posts(created_at DESC, id DESC);
