-- Which of someone's own devices is in the call: 'phone' or 'web'. Both ring, one takes it.
ALTER TABLE calls ADD COLUMN caller_dev TEXT;
ALTER TABLE calls ADD COLUMN callee_dev TEXT;
