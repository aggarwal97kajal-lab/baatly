-- Previous preview links only covered selected contacts. Require a new
-- approval for broader access. New links use expires=0 for manual logout.
DELETE FROM web_links WHERE expires <> 0;
CREATE TABLE web_chats (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  link TEXT NOT NULL REFERENCES web_links(token_hash) ON DELETE CASCADE,
  peer TEXT NOT NULL,
  proof TEXT,
  box TEXT NOT NULL,
  UNIQUE(link,peer)
);
CREATE INDEX web_chat_pages ON web_chats(link,seq);
