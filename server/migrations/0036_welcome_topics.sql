-- What only a new member of a group sees. welcome_on 0: kept, not shown.
ALTER TABLE groups ADD COLUMN welcome TEXT;
ALTER TABLE groups ADD COLUMN welcome_on INTEGER NOT NULL DEFAULT 0;
ALTER TABLE groups ADD COLUMN welcome_about INTEGER NOT NULL DEFAULT 1;
-- 1: joined, and their phone hasn't had it yet.
ALTER TABLE group_members ADD COLUMN welcome_due INTEGER NOT NULL DEFAULT 0;
-- What a channel is about ('' = not known), for "Similar channels".
ALTER TABLE channels ADD COLUMN topic TEXT NOT NULL DEFAULT '';
CREATE INDEX idx_channels_topic ON channels(topic, followers DESC);
