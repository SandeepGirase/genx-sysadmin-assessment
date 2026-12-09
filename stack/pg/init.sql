CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE IF NOT EXISTS genx_restore_check (
    id integer PRIMARY KEY,
    message text NOT NULL
);

INSERT INTO genx_restore_check (id, message)
VALUES (1, 'genx restore seed verified')
ON CONFLICT (id) DO UPDATE SET message = EXCLUDED.message;
