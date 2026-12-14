-- Each person can take a call off their own call history.
ALTER TABLE call_participants ADD COLUMN hidden_at DATETIME(3) NULL;
