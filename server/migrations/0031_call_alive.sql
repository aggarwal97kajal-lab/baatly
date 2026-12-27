-- Phones in a group call say every 25 seconds that they are still there.
-- NULL: an older app, which doesn't.
ALTER TABLE group_call_members ADD COLUMN seen_at INTEGER;
