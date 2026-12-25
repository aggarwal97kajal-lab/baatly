CREATE TABLE web_links (
  token_hash TEXT PRIMARY KEY,
  owner TEXT UNIQUE NOT NULL,
  parent TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  device TEXT NOT NULL,
  snapshot TEXT NOT NULL,
  proofs TEXT NOT NULL,
  expires INTEGER NOT NULL
);
CREATE TABLE web_events (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  link TEXT NOT NULL REFERENCES web_links(token_hash) ON DELETE CASCADE,
  author TEXT NOT NULL,
  box TEXT NOT NULL
);
CREATE INDEX web_events_order ON web_events(link,seq);
