-- Which of someone's own devices is in the group call: 'phone', or the login of a computer.
ALTER TABLE group_call_members ADD COLUMN dev TEXT;
