-- Voice chats: a group call nobody's phone rings for. They stay open until the last person leaves.
-- group_id is the group, or 'dm:<one>|<other>' for two people (both also in adhoc_call_members).
ALTER TABLE group_calls ADD COLUMN voice INTEGER NOT NULL DEFAULT 0;
CREATE INDEX idx_gcalls_voice ON group_calls(group_id) WHERE voice = 1 AND ended_at IS NULL;
CREATE INDEX idx_adhoc_user ON adhoc_call_members(user_id, call_id);
