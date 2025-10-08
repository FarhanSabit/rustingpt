-- MSSQL Migration

CREATE TABLE users (
  id uniqueidentifier PRIMARY KEY DEFAULT NEWID(),
  email nvarchar(max) UNIQUE NOT NULL,
  password_hash nvarchar(max) NOT NULL,
  created_at datetime2 NOT NULL DEFAULT GETDATE()
);

CREATE TABLE sessions (
  id uniqueidentifier PRIMARY KEY DEFAULT NEWID(),
  user_id uniqueidentifier REFERENCES users(id) ON DELETE CASCADE,
  device_id nvarchar(max),
  refresh_token_id nvarchar(max) NOT NULL,
  refresh_token_hash nvarchar(max) NOT NULL,
  created_at datetime2 DEFAULT GETDATE(),
  expires_at datetime2 NOT NULL,
  revoked bit DEFAULT 0
);

CREATE TABLE user_totp (
  user_id uniqueidentifier PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  secret_base32 nvarchar(max) NOT NULL,
  enabled bit NOT NULL DEFAULT 0,
  verified_at datetime2
);

-- Original PostgreSQL code (commented out):
-- --!postgres
--
-- CREATE EXTENSION IF NOT EXISTS "pgcrypto";
--
-- CREATE TABLE IF NOT EXISTS users (
--   id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
--   email text UNIQUE NOT NULL,
--   password_hash text NOT NULL,
--   created_at timestamptz NOT NULL DEFAULT now()
-- );
--
-- CREATE TABLE IF NOT EXISTS sessions (
--   id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
--   user_id uuid REFERENCES users(id) ON DELETE CASCADE,
--   device_id text,
--   refresh_token_id text NOT NULL,
--   refresh_token_hash text NOT NULL,
--   created_at timestamptz DEFAULT now(),
--   expires_at timestamptz NOT NULL,
--   revoked boolean DEFAULT false
-- );
--
-- CREATE TABLE IF NOT EXISTS user_totp (
--   user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
--   secret_base32 text NOT NULL,
--   enabled boolean NOT NULL DEFAULT false,
--   verified_at timestamptz
-- );
