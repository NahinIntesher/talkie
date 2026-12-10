ALTER TABLE notification_preferences
  ADD COLUMN muted_group_mentions ENUM('personal','everyone','off') NOT NULL DEFAULT 'personal';
