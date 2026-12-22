CREATE TABLE users_private (
  id bigint primary key,
  password_hash varchar not null,
  bio text,
  settings text
);
