CREATE TABLE users (
  id uuid PRIMARY KEY,
  email text UNIQUE NOT NULL,
  name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_users_email ON users(email);
CREATE INDEX idx_users_created_at ON users(created_at);
-- Add more tables and indexes as needed for your application
-- For example, you might want to add a table for user roles, permissions, etc.
-- Remember to adjust the SQL syntax based on your specific database system (e.g., PostgreSQL, MySQL, etc.)
-- This is a basic example and can be expanded based on application requirements.
-- You can also add foreign key constraints if you have related tables
-- Example: ALTER TABLE user_roles ADD CONSTRAINT fk_user FOREIGN KEY (user_id) REFERENCES users(id);
-- Ensure to test the migration script in a safe environment before applying it to production
-- You might also want to include rollback scripts or use a migration tool that supports versioning
-- End of migration script

-- RUN: cargo sqlx migrate run
