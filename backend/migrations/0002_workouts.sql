-- The real Hisso model, replacing the scaffold's flat exercise list
-- (0001). See CLAUDE.md for how these fit together.
drop table exercises;

-- What the user owns. kind decides which columns matter:
--   barbell    -> bar_weight + plates (JSON [{weight, pairs}])
--   weights    -> weights (JSON [number], one implement, e.g. one dumbbell)
--   bodyweight -> nothing
create table equipment (
  id integer primary key autoincrement,
  name text not null unique check (length(name) between 1 and 100),
  kind text not null check (kind in ('barbell', 'weights', 'bodyweight')),
  bar_weight real,
  plates text not null default '[]' check (json_valid(plates)),
  weights text not null default '[]' check (json_valid(weights))
);

-- Mirror of the Garmin Connect workouts (Garmin stays the source of
-- truth). position = order in the rotation.
create table workouts (
  id integer primary key autoincrement,
  name text not null unique check (length(name) between 1 and 100),
  position integer not null default 0,
  notes text not null default ''
);

-- One step of a workout. History is keyed by exercise *name* (see
-- set_logs), so replacing a workout's exercises never loses history.
create table workout_exercises (
  id integer primary key autoincrement,
  workout_id integer not null references workouts (id) on delete cascade,
  position integer not null,
  name text not null check (length(name) between 1 and 100),
  sets integer not null default 3 check (sets between 1 and 20),
  target_reps text not null default '',
  notes text not null default '',
  rest text not null default '',
  equipment_id integer references equipment (id) on delete set null,
  -- How many implements count on the Garmin (dumbbells: 1 or both = 2).
  garmin_count integer not null default 1 check (garmin_count in (1, 2)),
  -- Suggested load before there is any history.
  start_weight real
);

create index workout_exercises_workout_idx on workout_exercises (workout_id, position);

-- One time doing a workout. workout_name survives the workout's deletion.
create table sessions (
  id integer primary key autoincrement,
  workout_id integer references workouts (id) on delete set null,
  workout_name text not null,
  started_at text not null default (datetime('now'))
);

create index sessions_started_idx on sessions (started_at);

-- One logged set: the load used and how it went.
create table set_logs (
  id integer primary key autoincrement,
  session_id integer not null references sessions (id) on delete cascade,
  exercise_name text not null,
  set_number integer not null check (set_number >= 1),
  load real not null check (load >= 0),
  status text not null check (status in ('up', 'keep', 'down')),
  logged_at text not null default (datetime('now')),
  unique (session_id, exercise_name, set_number)
);

create index set_logs_exercise_idx on set_logs (exercise_name);
