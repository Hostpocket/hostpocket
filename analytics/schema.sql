-- Tether analytics schema — paste ONCE into Supabase SQL Editor.
create table if not exists events (
  id bigint generated always as identity primary key,
  ts timestamptz not null default now(),
  aid uuid not null,            -- anonymous install id (never the THR- pairing id)
  event text not null,
  platform text,
  app_version text,
  props jsonb not null default '{}'::jsonb
);
create index if not exists events_ts_idx on events (ts desc);
create index if not exists events_event_ts_idx on events (event, ts desc);
create index if not exists events_aid_idx on events (aid);
-- lock the table down: only the service role (used by our Vercel functions)
alter table events enable row level security;
