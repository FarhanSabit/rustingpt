CREATE EXTENSION IF NOT EXISTS "pgcrypto";

CREATE TABLE IF NOT EXISTS users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text UNIQUE NOT NULL,
  password_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  device_id text,
  refresh_token_id text NOT NULL,
  refresh_token_hash text NOT NULL,
  previous_refresh_token_hash text,
  rotated_at timestamptz,
  created_at timestamptz DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked boolean DEFAULT false
);

CREATE INDEX IF NOT EXISTS idx_sessions_refresh_token_id ON sessions (refresh_token_id);

CREATE TABLE IF NOT EXISTS user_totp (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  secret_base32 text NOT NULL,
  enabled boolean NOT NULL DEFAULT false,
  verified_at timestamptz
);
