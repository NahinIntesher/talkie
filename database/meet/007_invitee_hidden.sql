-- Someone can take a meeting off their own list without giving up the invitation.
ALTER TABLE meeting_invitees ADD COLUMN hidden_at DATETIME(3) NULL;
