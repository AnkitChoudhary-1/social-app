ALTER TABLE auth_access_tokens ADD COLUMN session_id UUID REFERENCES auth_sessions(id) ON DELETE CASCADE;
CREATE INDEX auth_access_tokens_session_idx ON auth_access_tokens(session_id) WHERE revoked_at IS NULL;
