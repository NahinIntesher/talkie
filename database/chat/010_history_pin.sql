-- Chat backup PIN (like Messenger's PIN-protected backup). The server never sees the PIN: it keeps a peppered
-- verifier of a key derived from it, and releases the PIN-wrapped recovery key only after a correct PIN.
-- Ten wrong PINs in a row erase the escrow (the person can still restore from an older device).
CREATE TABLE IF NOT EXISTS history_pins (
  user_id    BIGINT UNSIGNED NOT NULL PRIMARY KEY,
  salt       CHAR(22) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  verifier   BINARY(32) NOT NULL,
  wrapped    VARCHAR(255) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
  attempts   TINYINT UNSIGNED NOT NULL DEFAULT 0,
  created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3)
) ENGINE=InnoDB;
