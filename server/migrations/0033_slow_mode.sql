-- Group slow mode: how many seconds a member waits between two messages (0 = off), and their last one.
ALTER TABLE groups ADD COLUMN slow INTEGER NOT NULL DEFAULT 0;
ALTER TABLE group_members ADD COLUMN last_msg_at INTEGER;
ALTER TABLE group_members ADD COLUMN last_msg_id TEXT;
