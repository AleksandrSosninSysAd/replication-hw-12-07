CREATE TABLE books (
  id bigint not null,
  category_id int not null,
  CONSTRAINT category_id_check CHECK (category_id > 3 AND category_id <= 6),
  author varchar not null,
  title varchar not null,
  year int not null
);
CREATE INDEX books_category_id_idx ON books USING btree (category_id);
