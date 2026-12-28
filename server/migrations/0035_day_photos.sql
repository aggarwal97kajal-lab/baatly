-- Dynamic profile: the photo changes by the time of day. Minutes count from midnight where the person is.
CREATE TABLE day_photos (
  user_id  TEXT NOT NULL,
  slot     INTEGER NOT NULL,
  from_min INTEGER NOT NULL,
  to_min   INTEGER NOT NULL,
  photo    TEXT,
  PRIMARY KEY (user_id, slot)
);
-- `usual`: their own photo, kept while another one is shown. `shown`: the slot shown now, -1 = the usual one.
CREATE TABLE day_profiles (
  user_id TEXT PRIMARY KEY,
  on_     INTEGER NOT NULL DEFAULT 0,
  utc_off INTEGER NOT NULL DEFAULT 330,
  usual   TEXT,
  shown   INTEGER NOT NULL DEFAULT -1
);
