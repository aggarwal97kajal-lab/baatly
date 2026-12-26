-- So "delete for everyone" can also drop the key of a capsule (older ones have no owner).
ALTER TABLE capsules ADD COLUMN owner_id TEXT;
