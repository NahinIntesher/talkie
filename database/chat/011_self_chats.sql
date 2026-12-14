CREATE TABLE self_chats (
  user_id BIGINT UNSIGNED NOT NULL PRIMARY KEY,
  conversation_id BIGINT UNSIGNED NOT NULL UNIQUE,
  CONSTRAINT fk_self_chat_conversation FOREIGN KEY (conversation_id) REFERENCES conversations (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
