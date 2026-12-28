-- Why someone is calling, sealed by the caller's phone: the server can't read it.
ALTER TABLE calls ADD COLUMN note TEXT;
