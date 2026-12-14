-- "Start an instant meeting" makes a one-off room. Like Google Meet, it leaves the list once it ends;
-- links made for later and scheduled meetings stay.
ALTER TABLE meetings ADD COLUMN instant TINYINT(1) NOT NULL DEFAULT 0;
