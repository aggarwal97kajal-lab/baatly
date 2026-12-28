-- Set when a code is asked for to change this person's number: it can't be used to log in.
ALTER TABLE otp_requests ADD COLUMN for_user TEXT;
