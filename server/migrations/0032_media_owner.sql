-- "How much did this person send today", asked with every upload.
CREATE INDEX idx_media_owner ON media(owner_id, created_at);
