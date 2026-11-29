-- Initial scaffold schema for Hisso's D1 (SQLite) backend: just a list of
-- exercises, enough to prove the app/backend/MCP wiring. Sets, weights and
-- progression come in later migrations.
create table exercises (
  id integer primary key autoincrement,
  name text not null check (length(name) between 1 and 100),
  created_at text not null default (datetime('now'))
);
